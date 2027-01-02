# 081-BusinessToFrontline.ps1 - E1 / Business Basic web+mobile-only users -> F3/F1 frontline
# Fills the gap between 080-FrontlinePipeline (premium suites only -- E1/Business Basic are NOT
# in Get-PremiumSuiteSet even with -IncludeBusinessFamily) and 190-Arbitrage's E1->Basic leg
# (capped at 250 combined-arbitrage seats, unavailable on large tenants). Business STANDARD
# (O365_BUSINESS_PREMIUM) is deliberately NOT a source here: 080's -IncludeBusinessFamily set
# already claims it, so a Standard source would double-claim 080's seat.
@{
    Tag        = 'FRONTLINE_DOWNGRADE'
    Category   = 'Frontline Downgrade'
    Tier       = 2
    Confidence = 'Medium'
    Priority   = 81
    DependsOn  = @('ActivityData')
    Evaluate   = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        # -- Base gates --
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment -or $ctx.IsPhoneResource) { return $null }
        if ($ctx.IsAdmin -and -not $ctx.IsLowPrivAdmin) { return $null }
        # Audit finding 07: a high-privilege role whose holders are not all known could apply to this account (a low-privilege admin included), so
        # nothing shows the account may take this change. An unread low-privilege role alone does not stop it.
        if (Test-LoaAdminStatusUnresolved -Ctx $ctx -HighPrivilegeOnly) { return $null }
        # -- run-review item A (2026-07-24): a mobile-only frontline worker's INTERACTIVE
        #    sign-in naturally goes stale (their phone rides token refreshes), which is exactly
        #    the persona F3 targets -- a blanket IsDormant return excluded 5 of the reference
        #    run's 7 funnel finalists. A dormant-flagged user stays eligible when live-use
        #    evidence exists (a human Teams signal, or a recent non-interactive sign-in); with
        #    no such evidence the dormancy-family scenarios own the seat (and the deference
        #    chain below still yields to every claimed reclaim). --
        if ($ctx.IsDormant) {
            $liveUseEvidence = (Test-HasHumanTeamsSignal -TeamsCalls $ctx.TeamsCalls -TeamsPrivateMsg $ctx.TeamsPrivateMsg -TeamsMeetingsOrganized $ctx.TeamsMeetingsOrganized) -or $ctx.HasRecentNonInteractive
            if (-not $liveUseEvidence) { return $null }
        }

        # -- Source-SKU gate: E1 / Business Basic (with-Teams + no-Teams spellings), each carrying
        #    its cheapest justified F3/F1 target. SPE_F1 (9.09) is deliberately NOT an F3 target here
        #    -- it is priced ABOVE E1 (8.70) and Business Basic (6.37), so it would book negative
        #    savings; DESKLESSPACK (3.68) / M365_F1 (2.73) are the correct with-Teams targets. No-Teams
        #    sources map to no-Teams F3/F1 spellings and are price-guarded per candidate (E1-no-Teams
        #    -> F3-no-Teams is a price increase -> caught by the price guard below). Business STANDARD
        #    is excluded (080 owns it via -IncludeBusinessFamily; 145 owns its Basic downgrade). --
        #
        # -- BF-071: the map held only 4 of the 8 partnumbers that PlanCapabilityAliases resolves to
        #    STANDARDPACK or O365_BUSINESS_ESSENTIALS, so four spellings of licences this scenario
        #    already assesses were silently skipped. The map stays EXPLICIT rather than becoming an
        #    alias hop plus a name-based target pick: each entry states the Teams position of its own
        #    target, which is the auditable form, and a source-scan drift guard now derives the
        #    required key set from the catalogue so a future spelling cannot go missing quietly.
        #    No-Teams sources keep no-Teams targets; the two with-Teams Basic spellings price
        #    identically to O365_BUSINESS_ESSENTIALS (6.37) and take the same targets. --
        $sourceMap = @{
            'STANDARDPACK'                                = @{ F3 = 'DESKLESSPACK';                     F1 = 'M365_F1' }
            'Office_365_E1_(no_Teams)'                    = @{ F3 = 'Office_365_F3_EEA_(no_Teams)';     F1 = 'Microsoft_365_F1_EEA_(no_Teams)' }
            'Office_365_w/o_Teams_Bundle_E1'              = @{ F3 = 'Office_365_F3_EEA_(no_Teams)';     F1 = 'Microsoft_365_F1_EEA_(no_Teams)' }
            'O365_BUSINESS_ESSENTIALS'                    = @{ F3 = 'DESKLESSPACK';                     F1 = 'M365_F1' }
            'M365_BUSINESS_BASIC'                         = @{ F3 = 'DESKLESSPACK';                     F1 = 'M365_F1' }
            'SMB_BUSINESS_ESSENTIALS'                     = @{ F3 = 'DESKLESSPACK';                     F1 = 'M365_F1' }
            'Microsoft_365_Business_Basic_EEA_(no_Teams)' = @{ F3 = 'Microsoft_365_F3_EEA_(no_Teams)'; F1 = 'Microsoft_365_F1_EEA_(no_Teams)' }
            'Microsoft_365_Business_Basic_(no Teams)'     = @{ F3 = 'Microsoft_365_F3_EEA_(no_Teams)'; F1 = 'Microsoft_365_F1_EEA_(no_Teams)' }
        }
        $sourceSku = $ctx.SkuList | Where-Object { $sourceMap.ContainsKey($_) } | Select-Object -First 1
        if (-not $sourceSku) { return $null }
        # Register item 74: 080 already moves this person's larger suite to a smaller plan and this one stays beside it; a second frontline plan is not proposed.
        if (Test-SkuKeptWithMovedPlan -PriorResults $priorResults -Sku $sourceSku) { return $null }
        $f3Target = $sourceMap[$sourceSku].F3
        $f1Target = $sourceMap[$sourceSku].F1

        # -- Full-cost-removal deference (081 runs at Priority 81, after every Tier-1 removal
        #    scenario). Savings-aware helper for the dormancy family; blanket ContainsKey for the rest. --
        if (Test-DisabledForRemoval $priorResults) { return $null }
        if (Test-FullCostRemovalClaimed $priorResults) { return $null }
        if ($priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }

        # -- No-desktop gate: neither Office desktop nor Teams desktop in use (mirrors 080:44-46).
        #    A Business/E1 user genuinely on desktop Office or Teams desktop will not fire. --
        if ($ctx.UsesDesktop) { return $null }
        if ($ctx.TeamsUsesDesktop) { return $null }

        # -- Web/mobile-present: proves an active-but-light user. A zero-everything user is a removal
        #    case already claimed above (or by a later dormancy scenario). --
        $hasWebMobile = ($ctx.UsesMobile -or $ctx.UsesWeb -or $ctx.TeamsUsesMobile -or $ctx.TeamsUsesWeb)
        if (-not $hasWebMobile) { return $null }

        $sourceName  = Resolve-SkuFriendlyName $sourceSku
        $sourcePrice = Get-SkuMonthlyPrice $sourceSku
        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }

        # -- Archive / litigation hold: F3/F1 are 2 GB kiosk mailboxes with zero archive or hold
        #    rights. Surface (do NOT silently drop) as a blocked Review/Savings=0 -- the finding stays
        #    visible; the 190-Arbitrage deference is savings-aware, so a Savings=0 block here never
        #    suppresses that scenario's valid E1->Basic downgrade. --
        # BF-062: two-field archive check (255:51 is the canonical spelling; nine other sites
        # already carry it). HasArchiveMailbox comes from the Graph MailboxUsage string,
        # ArchiveStatus from EXO -- independent sources, so either alone can be the only one
        # populated, and the EXO-unverified hedge further down cannot catch the miss (it fires
        # only when ArchiveStatus was never collected in the first place).
        # Audit finding 11: a measured size (0 MB included), a cross-premises archive and an auto-expanding archive are
        # evidence of the same kind, read through the predicate 080 uses. The card keeps the current plan at EUR 0 and
        # names no target: no Frontline plan this file prices includes an archive. Where only that evidence shows the
        # archive, the card waits for the storage gate and the price guard below, which stay silent as they did: a seat
        # over the 2 GB ceiling, or one where the move saves nothing, would not "otherwise suit" a Frontline plan. An archive the flag or the status shows keeps its earlier card there.
        $archive081 = Get-LoaArchiveProvisioning -Ctx $ctx
        # Without the Microsoft 365 Apps usage report desktop use is not measured, so the lead does not claim it.
        $appsRead081 = $tenant -and $tenant.ContainsKey('AvailableData') -and (@($tenant.AvailableData) -contains 'M365AppUsageData')
        $lead081 = if ($appsRead081) { 'uses web/mobile apps only, which would otherwise suit a Frontline (F3/F1) plan' } else { 'shows web/mobile use, which may suit a Frontline (F3/F1) plan (desktop app use was not measured this run)' }
        $archiveCard081 = {
            param([string]$What)
            $card = [Recommendation]::new()
            $card.Text = "Holds $sourceName ($([char]0x20AC)$($sourcePrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) and $lead081 -- but this account has $What, and Frontline plans provide only a 2 GB kiosk mailbox with no archive or hold rights. A Frontline downgrade is not a safe target here; review whether the hold or archive is still required before considering any change."
            $card.Savings = [decimal]0; $card.Confidence = 'Review'; $card.Tier = 2
            # No package may move this seat to a Frontline plan.
            $card.Metadata = @{ FlaggedSkus = [string[]]@($sourceSku); RemediationIneligible = $true; ArchiveBlockedSkus = [string[]]@($sourceSku) }
            return $card
        }
        $archiveFlagged081 = $ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active'
        if ($archiveFlagged081 -and -not $ctx.IsLitigationHold) { return (& $archiveCard081 'an active archive mailbox') }
        if ($ctx.IsLitigationHold) {
            $hold081 = Get-LoaHoldWording -Ctx $ctx
            $blocker = $hold081.AHold
            # The marker wording is longer, so it takes sentences of its own (each stays within a rendered bullet),
            # and it asks about an archive only where the Graph flag or the archive status shows one.
            $block081 = if (-not $hold081.Confirmed) {
                $archiveAsk081 = if ($archiveFlagged081) { ', and whether the archive is still required,' } else { '' }
                ". This account has $blocker. Frontline plans provide only a 2 GB kiosk mailbox with no archive or hold rights. A Frontline downgrade is not a safe target here; confirm which holds apply$archiveAsk081 before considering any change."
            } else {
                " -- but this account has $blocker, and Frontline plans provide only a 2 GB kiosk mailbox with no archive or hold rights. A Frontline downgrade is not a safe target here; review whether the hold or archive is still required before considering any change."
            }
            $rec = [Recommendation]::new()
            $rec.Text = "Holds $sourceName ($([char]0x20AC)$($sourcePrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) and uses web/mobile apps only, which would otherwise suit a Frontline (F3/F1) plan$block081"
            $rec.Savings = [decimal]0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $rec.Metadata = @{ FlaggedSkus = [string[]]@($sourceSku) }
            return $rec
        }

        # Audit finding 11: where Exchange Online data for this account was read but not every source agreed that there is
        # no archive, the move is not booked. Every card below that quotes an amount says so and no package may act on it. An account with no
        # Exchange Online mailbox has no open archive state unless its size is malformed (a cloud archive is provisioned, and the card below the price guard answers it), and an account Exchange
        # Online returned no data for has the hold-and-archive wording further down.
        $holdAnswered081 = Test-HoldQuestionAnswered -Ctx $ctx
        $archiveOpen081 = $archive081.Unresolved -and ($holdAnswered081 -or (Test-ExoDataVerified -Tenant $tenant -Ctx $ctx)) -and
                          ($archive081.Reading.Malformed -or -not $holdAnswered081)
        $archiveNote081 = if ($archiveOpen081) { ' Archive status could not be verified this run -- confirm no active archive applies before considering a downgrade.' } else { '' }

        # -- Storage gate: F3/F1 cap BOTH mailbox and OneDrive at the 2 GB kiosk ceiling. A user over
        #    either ceiling is not a kiosk candidate. SILENT since the 2026-07-27 deliverable review
        #    (Bruno, run 20260727_222321): the Review/0 card this used to emit said only "F3 is not
        #    viable here" -- a non-finding with nothing to act on -- and its "covered by a separate
        #    assessment" claim was false on Enterprise tenants (190's E1_TO_BASIC is seat-gated off,
        #    so no other assessment fires). Deliberately reverses the PR #111 blocked-cases-stay-
        #    visible convention for this branch; the SP-activity hedge and the RC2 size hedge below
        #    keep their cards (both are actionable review cards, not non-findings). --
        if (($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 2048) -or
            ($null -ne $ctx.ODStorageMB -and $ctx.ODStorageMB -gt 2048)) {
            return $null
        }

        # -- F1 vs F3 target selection (mirrors 080:70-76). F1 has NO mailbox rights, so it is only
        #    appropriate for a user with zero mailbox/OneDrive/SharePoint usage, an effectively empty
        #    mailbox, and existing Exchange + OneDrive entitlement. --
        # BF-063: EmailRead joins the zero-email test (twin of 080's). EmailTotal is Send +
        # Receive only (UserContext.psm1:178); EmailRead is a separate field (:177). F1 is
        # calendar-only, so selecting it for a mailbox somebody is opening removes the mailbox
        # from a demonstrable reader -- and both F1 texts below assert "no mailbox, OneDrive or
        # SharePoint activity", which a read falsifies. A read falls back to F3, which has one.
        # Audit-log PR 2 (spec 6.3, owner decision D2, 2026-10-22): a Power Apps launch or a flow authoring event
        # the Purview audit log CONFIRMS is evidence of the same kind as a mail read -- the account is a person
        # using something the F1 target does not carry (F1 has no Power Apps or Power Automate rights) -- so the
        # card falls back to F3 and keeps booking the F3 saving, which that use does not contradict. Every F3
        # edition carries both: Microsoft Learn's licensing service-plan reference (read 2026-10-22) lists
        # POWERAPPS_O365_S1 and FLOW_O365_S1, "Power Apps / Power Automate for Office 365 F3", in Office 365 F3,
        # Office 365 F3 EEA (no Teams), Microsoft 365 F3 and Microsoft 365 F3 EEA (no Teams). The catalogue's
        # suiteIncludes rows hold no Power Apps token for any F-series licence, so this reads no row: the fact lives
        # in this comment. The F3 target comes from $sourceMap, and its price guard, storage gate and hedges below
        # are unchanged (a no-Teams source whose F3 price-inverts therefore stays silent, as it does for a mail
        # read); the F3 arms carry no Power Platform sentence, and the card does not claim that those F3 rights prove
        # the observed apps and flows need no premium entitlement. Of the Power Platform log, only a POSITIVE falls back: an unread log and an
        # observed or a measured zero keep F1, and the F1 sentences below state what the log showed -- unless a confirmed agent AUTHORING event keeps
        # the seat off F1 as well, whatever the Power Platform log says (the block asked below, PR 3 D1). The state is asked once (Helpers'
        # Get-PowerPlatformUseClause, the Power Platform state helper).
        $ppUse081 = Get-PowerPlatformUseClause -Ctx $ctx -Tenant $tenant -Families @('powerapps', 'flow')
        # Audit-log PR 3 (plan decision D1, owner-approved 2026-10-24): a CONFIRMED agent AUTHORING event keeps the seat off F1 while the source's Copilot Studio for Teams plan is live, and the
        # card falls back to the F3 target from $sourceMap exactly as it does for a launch above (its price guard, storage gate and hedges are unchanged, and a no-Teams source whose F3 price-
        # inverts stays silent, as it does for a mail read; the F3 arms carry no new sentence). Copilot Studio for Teams is the service plan Power Virtual Agents for Office 365. Microsoft
        # Learn's licensing service plan reference (read 2026-10-24) lists POWER_VIRTUAL_AGENTS_O365_P1 on the Office 365 E1 row; for Business Basic ONLY the "no Teams" and "EEA (no Teams)"
        # rows list POWER_VIRTUAL_AGENTS_O365_P1, while the classic O365_BUSINESS_ESSENTIALS row lists 14 plans without it, and the block stands there by the reader's own rule (an unknown never
        # lets a saving through; whether Business Basic should release it is for the owner). Learn's enterprise-to-frontline comparison lists no such plan on Microsoft 365 F1. An authoring record
        # cannot show which licence carried the plan, so the F1 saving is withheld, never booked on a guess. Helpers' Test-AuditLogAgentAuthoringBlocksF1 decides it in two steps, each with its
        # own direction of doubt: no eligible, confirmed authoring positive means no block (strict D1), and with one only an EXPLICIT off entry for THIS source licence's own Power Virtual
        # Agents plan releases it -- a statement about today's entitlement, not about the licence a past event used. It is asked ONCE, with the HELD source spelling ($sourceSku). D1b is
        # filed, not decided: whether a co-held Microsoft 365 Copilot or standalone Copilot Studio licence should release the block. Agent and Copilot CHAT never block (owner decision 2026-10-23).
        $authoringBlocks081 = Test-AuditLogAgentAuthoringBlocksF1 -Ctx $ctx -Tenant $tenant -SourceSku $sourceSku
        # Audit finding 10: F1 has no mailbox, and the F3 kiosk mailbox keeps POP access. A full mailbox that stays keeps it too.
        $popUsed081 = (Get-LoaMailProtocolReading -Ctx $ctx -Tenant $tenant -Protocol POP3) -eq 'Used' -and
            -not (Test-LoaFullExchangeRemains -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($sourceSku))
        # Owner decision 2026-12-30 (register item 35): F1 gives no mailbox, so each reason card 265 holds its F1 move on (Get-LoaMailboxNeed)
        # keeps the account on the F3 target, whose kiosk mailbox stays. A full mailbox that stays on the account answers them all.
        $mailboxNeeded081 = -not $tenant -or (@((Get-LoaMailboxNeed -Ctx $ctx -Tenant $tenant).Reasons).Count -gt 0 -and
            -not (Test-LoaFullExchangeRemains -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($sourceSku)))
        $isF1 = (-not $mailboxNeeded081 -and $ctx.EmailTotal -eq 0 -and [int]$ctx.EmailRead -eq 0 -and $ctx.ODTotal -eq 0 -and $ctx.SPTotal -eq 0 -and
                 $null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -lt 5 -and $ctx.Email -and $ctx.OneDrive -and -not $popUsed081 -and $ppUse081.State -ne 'Positive' -and -not $authoringBlocks081)

        # The three F1 arms below (the unmeasured-apps hedge, the booked card, the unverified-hold card) end in a "Note:" callout
        # that asks the reader to confirm the user does not rely on what F1 lacks, and that caution about Power Apps and Power
        # Automate is THREE-state (spec 6.3), read from $ppUse081:
        #   Unread        the log cannot speak: TODAY'S callout, byte for byte, and nothing after it. The Positive state cannot
        #                 reach an F1 arm (it took the F3 target above), so it reads this wording too.
        #   ObservedZero  the log shows no launch and no flow authoring, but its coverage was not established: the callout is
        #                 unchanged and the absence follows as a sentence of its own, with its limit.
        #   MeasuredZero  the same with the coverage established: the absence follows plainly, and only the Power Platform part
        #                 of the callout narrows, to what this collector does not read (flow runs and model-driven app use). The
        #                 mailbox warning stays, and so does the hedge's view-only web apps warning: this collector does not read those either.
        # The callout takes exactly ONE sentence in the dashboard (the bullet splitter closes a callout at its first full stop),
        # so the new sentence FOLLOWS the callout and becomes a bullet of its own; on the booked arm it sits BEFORE the closing
        # money sentence, which must stay last for the euro chip (PR S6).
        $ppAbsence081 = ''
        if ($ppUse081.State -in @('ObservedZero', 'MeasuredZero')) { $ppAbsence081 = $ppUse081.Absence.Substring(0, 1).ToUpperInvariant() + $ppUse081.Absence.Substring(1) }
        $ppFollow081 = switch ($ppUse081.State) {
            'ObservedZero' { " $ppAbsence081, but it may not cover every environment." }
            'MeasuredZero' { " $ppAbsence081." }
            default { '' }
        }
        $ppConfirm081 = 'these'
        $ppConfirmHedge081 = 'these'
        if ($ppUse081.State -eq 'MeasuredZero') {
            $ppConfirm081 = 'the mailbox, and on flow runs or model-driven apps,'
            $ppConfirmHedge081 = 'the mailbox or on editing in the Office web apps, and on flow runs or model-driven apps,'
        }

        $targetSku   = if ($isF1) { $f1Target } else { $f3Target }
        $targetName  = Resolve-SkuFriendlyName $targetSku
        $targetPrice = Get-SkuMonthlyPrice $targetSku
        $delta       = [math]::Round(($sourcePrice - $targetPrice) * 12, 2)

        # -- Price guard (per-candidate): unpriced target or non-positive delta (incl. the no-Teams
        #    price-inversion case). SILENT since the 2026-07-27 deliverable review, same reasoning
        #    as the storage gate above: "the downgrade we didn't propose wouldn't save money" is a
        #    non-finding with nothing to act on. The guard itself still prevents a negative or
        #    zero-saving money figure from ever booking (mirrors 080 $netSave<=0 / 265). --
        if ($targetPrice -le 0 -or $delta -le 0) {
            return $null
        }

        # Audit finding 11: the archive only a measured size, a cross-premises archive or an auto-expanding archive shows.
        if ($archive081.Provisioned) {
            $archiveWhat081 = if ($archive081.Reading.Measured) {
                $archiveMb081 = [decimal]$archive081.Reading.Mb
                $archiveSize081 = if ($archiveMb081 -gt 0 -and $archiveMb081 -lt 0.01d) { 'less than 0.01' } else { $archiveMb081.ToString('0.##', [cultureinfo]::InvariantCulture) }
                "an archive mailbox, measured at $archiveSize081 MB"
            } elseif ($ctx.HasCrossPremisesArchive) {
                'a cloud archive'
            } else {
                'an auto-expanding archive'
            }
            return (& $archiveCard081 $archiveWhat081)
        }

        # Audit finding 10: a Frontline kiosk mailbox has no IMAP access and F1 has no mailbox. Where the email app usage
        # report shows that access in use and no other license keeps an Exchange Online Plan 1 or 2 mailbox, the card
        # stays at Review, books nothing and names no target. An unread report keeps the decision below and says so.
        $imapGate081 = Get-LoaMailProtocolMoveGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($sourceSku) -TargetSkus @($targetSku)
        if ($imapGate081.Blocked) {
            $rec = [Recommendation]::new()
            $rec.Text = "Holds $sourceName ($([char]0x20AC)$($sourcePrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) and $lead081.$($imapGate081.Note) A move to a Frontline plan is not proposed while that access is in use."
            $rec.Savings = [decimal]0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $rec.Metadata = @{ RemediationIneligible = $true; MailProtocolBlockedSkus = [string[]]@($sourceSku) }
            return $rec
        }

        # -- Benign activity context (SPTotal deliberately excluded -- when >0 it is the BLOCKING
        #    signal for the hedge below and must not double-present as benign context; mirrors 265). --
        $activityParts = [System.Collections.Generic.List[string]]::new()
        if ($ctx.EmailTotal -gt 0) { [void]$activityParts.Add("$(Get-LoaCountPhrase -Count $ctx.EmailTotal -Singular 'email' -Plural 'emails')") }
        if ($ctx.TeamsTotal -gt 0) { [void]$activityParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsTotal -Singular 'Teams action')") }
        if ($ctx.ODTotal -gt 0)    { [void]$activityParts.Add("$(Get-LoaCountPhrase -Count $ctx.ODTotal -Singular 'OneDrive action')") }
        $activityNote = if ($activityParts.Count -gt 0) { " Activity in the last $rpDays days: $($activityParts -join ', ')." } else { "" }

        # -- BF-157 (RC2): the "no desktop" half of this scenario's premise reads
        #    ctx.UsesDesktop / UsesWeb / UsesMobile, and UserContext leaves all three $false for
        #    EVERY user when the m365AppDetail report did not download (UserContext.psm1:126-146
        #    sets them only inside `if ($app)`). A failed download therefore made every E1 /
        #    Business Basic holder look desktop-free, and the booked leg below RENDERED
        #    "no desktop Office or Teams desktop usage in the last N days" as a measured fact
        #    while booking the full F3/F1 delta at Medium.
        #
        #    REPORT-level token, never ctx.M365App or the per-user 'M365AppPlatform' token
        #    (BF-109): a light web/mobile user legitimately has a thin or absent m365AppDetail
        #    row on a LOADED report, and that is exactly this scenario's target population, so
        #    per-user absence is a measured zero. Byte-identical read to 255:292 / 256:451.
        #
        #    A HEDGE, not 256's suppression. 190-Arbitrage's E1_TO_BASIC leg is gated off above
        #    250 combined arbitrage seats, which is the reason this scenario exists at all
        #    (:2-3), so a silent return leaves the seat with NO assessment on precisely the
        #    tenants 081 was written for. The card is also genuinely true rather than noise:
        #    reaching this line on an unmeasured run REQUIRES TeamsUsesWeb or TeamsUsesMobile
        #    (once UsesWeb/UsesMobile read false the :79 gate cannot be satisfied any other
        #    way), so the Teams half of the claim IS measured and the only open question is
        #    Office desktop use.
        #
        #    PLACEMENT is load-bearing and mirrors 255:250-254: below the removal deference
        #    (:67-70), below the archive/hold and 2 GB storage returns (:95-115) and below the
        #    price guard (:138), so a seat already claimed by a Tier-1 removal -- or one the
        #    mailbox rules out anyway, or one where the swap saves nothing -- never collects a
        #    noise card. ABOVE the SharePoint and unmeasured-size hedges below, because each of
        #    those restates the same unmeasured "uses web/mobile apps only" premise in its own
        #    lead sentence; their conditions fold into this card instead (255's $hedgeConds255
        #    idiom) so nothing they would have said is lost.
        $m365AppMeasured081 = $tenant -and $tenant.ContainsKey('AvailableData') -and
                              (@($tenant.AvailableData) -contains 'M365AppUsageData')
        if (-not $m365AppMeasured081) {
            $hedgeHoldAnswered081 = Test-HoldQuestionAnswered -Ctx $ctx
            $hedgeExoOk081 = (Test-ExoDataVerified -Tenant $tenant -Ctx $ctx) -or $hedgeHoldAnswered081
            # Same RC2 token form the two hedges below use: null WITH the report's own
            # missing-data token is unmeasured, null WITHOUT it is measured-absent.
            $hedgeMbxUnknown081 = ($null -eq $ctx.MailboxSizeMB) -and (@($ctx.MissingDataSources) -contains 'MailboxUsage') -and (-not $hedgeHoldAnswered081)
            $hedgeOdUnknown081  = ($null -eq $ctx.ODStorageMB) -and (@($ctx.MissingDataSources) -contains 'OneDriveUsage')
            $hedgeSizeParts081 = [System.Collections.Generic.List[string]]::new()
            if ($hedgeMbxUnknown081) { [void]$hedgeSizeParts081.Add('mailbox size') }
            if ($hedgeOdUnknown081)  { [void]$hedgeSizeParts081.Add('OneDrive size') }
            $hedgeSizeList081 = $hedgeSizeParts081 -join ' and '
            $hedgeSizeVerb081 = if ($hedgeSizeParts081.Count -gt 1) { 'are' } else { 'is' }
            $hedgeSpLive081 = (-not $isF1) -and ($ctx.SPTotal -gt 0)

            $hedgeConds081 = [System.Collections.Generic.List[string]]::new()
            if (-not $hedgeExoOk081) { [void]$hedgeConds081.Add('no hold, retention policy or active archive applies') }
            elseif ($archiveOpen081) { [void]$hedgeConds081.Add('no active archive applies') }
            if ($hedgeSizeParts081.Count -gt 0) { [void]$hedgeConds081.Add("the $hedgeSizeList081 $hedgeSizeVerb081 within the 2 GB Frontline kiosk ceiling") }
            if ($hedgeSpLive081) { [void]$hedgeConds081.Add('the SharePoint activity does not depend on capabilities the Frontline plan lacks') }
            $hedgeCondClause081 = if ($hedgeConds081.Count -gt 0) { " and " + ($hedgeConds081 -join ' and ') } else { "" }

            # Stated from the flags themselves rather than from the code path, so the sentence
            # is true even for a hand-built context that could not occur on real data.
            $hedgeTeamsNote081 = if ($ctx.TeamsUsesWeb -or $ctx.TeamsUsesMobile) {
                " The Teams device usage report was collected and records this account on Teams web or mobile clients only."
            } else { "" }
            $hedgeExoNote081 = if (-not $hedgeExoOk081) {
                " Exchange Online mailbox data is not available for this account, so hold and archive state could not be verified -- confirm no hold, retention policy or active archive applies before considering a downgrade."
            } else { "" }
            $hedgeSizeNote081 = if ($hedgeSizeParts081.Count -gt 0) {
                " The $hedgeSizeList081 could not be measured this run either, so the fit against the 2 GB Frontline kiosk ceiling is unverified."
            } else { "" }
            $hedgeSpNote081 = if ($hedgeSpLive081) {
                " Note: this account also shows $(Get-LoaCountPhrase -Count $ctx.SPTotal -Singular 'SharePoint action') in the period, and Frontline plans provide only Kiosk-tier SharePoint and OneDrive (no personal site, no site mailbox, 2 GB OneDrive cap) -- review that activity as well."
            } else { "" }
            # The F1 target strips capabilities the reader cannot infer from a price figure --
            # both measured F1 legs carry this warning, and the hedge names the same target
            # (Fable round-4 PR 2 review).
            $hedgeF1Note081 = if ($isF1) {
                " Note: $targetName has NO mailbox rights, view-only Office web apps, and no Power Apps or Power Automate for Microsoft 365 -- confirm the user does not rely on $ppConfirmHedge081 before any change.$ppFollow081"
            } else { "" }

            $rec = [Recommendation]::new()
            $rec.Text = "Holds $sourceName ($([char]0x20AC)$($sourcePrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo), but the Microsoft 365 Apps usage report was not collected this run, so Office desktop app usage could not be measured.$hedgeTeamsNote081$activityNote A move to $targetName ($([char]0x20AC)$($targetPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) rests on this account using only web and mobile apps -- verify Office desktop app usage before considering it. If desktop apps are confirmed unused$hedgeCondClause081, the change would free up to approximately $([char]0x20AC)$($delta.ToString('N2', [cultureinfo]::InvariantCulture))/yr.$hedgeF1Note081$hedgeExoNote081$archiveNote081$hedgeSizeNote081$hedgeSpNote081"
            $rec.Savings = [decimal]0; $rec.Confidence = 'Review'; $rec.Tier = 2
            # Stamped like the file's other Review/0 arms (:100, :161, :210). A zero stamp is
            # deliberately not a claim under PR #165's Get-PriorClaimedSkus, so no consumer
            # reads this as the seat being spoken for.
            $rec.Metadata = @{ FlaggedSkus = [string[]]@($sourceSku); PlanTargetSku = $targetSku }
            if ($archiveOpen081) { $rec.Metadata['RemediationIneligible'] = $true }
            return $rec
        }

        # -- SharePoint-activity hedge (F3 path only; F1 requires SPTotal=0). F3 web and mobile
        #    apps DO support editing (Microsoft Learn: F3 users have full access to Microsoft 365
        #    for the web and mobile apps; only F1 is read-only), so "view-only" is NOT the correct
        #    rationale here. F3's SharePoint/OneDrive are Kiosk-tier (no personal site, no site
        #    mailbox, 2 GB OneDrive cap), so a user with real SharePoint activity may depend on
        #    capabilities the Frontline plan does not carry -- demote to Review/Savings=0 and keep
        #    the figure as advisory context (mirrors 265:70-72).
        #
        #    PR S4 (assessment-text plan, Task 4): the card's closing sentence was 50 rendered
        #    words -- the run's only over-budget FRONTLINE_DOWNGRADE segment. Now 37. Cut from
        #    the RENDERED TEXT only (this comment's reasoning is unchanged): the "Frontline
        #    (F3)" re-introduction, since $targetName already names the product in the card's
        #    first sentence, and "so the user may rely on capabilities the Frontline plan does
        #    not carry", which restated the inference the listed Kiosk limits plus the review
        #    ask already make. Every LIMIT and the review ask survive verbatim. --
        if (-not $isF1 -and $ctx.SPTotal -gt 0) {
            $rec = [Recommendation]::new()
            $rec.Text = "Holds $sourceName ($([char]0x20AC)$($sourcePrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) and uses web/mobile apps only, which would otherwise suit $targetName ($([char]0x20AC)$($targetPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo).$activityNote$archiveNote081 SharePoint activity in the period ($(Get-LoaCountPhrase -Count $ctx.SPTotal -Singular 'action')) suggests the user is working with content. F3 web and mobile apps do support editing, but F3 provides only Kiosk-tier SharePoint and OneDrive (no personal site, no site mailbox, 2 GB OneDrive cap), so review that activity before treating this as a savings candidate. A confirmed downgrade would reduce spend by $([char]0x20AC)$($delta.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
            $rec.Savings = [decimal]0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $rec.Metadata = @{ FlaggedSkus = [string[]]@($sourceSku); PlanTargetSku = $targetSku }
            if ($archiveOpen081) { $rec.Metadata['RemediationIneligible'] = $true }
            return $rec
        }

        # -- RC2 (run-review item A): the 2 GB storage gate above passes SILENTLY when
        #    MailboxSizeMB is null -- on an unmeasured mailbox (MailboxUsage report row missing)
        #    the kiosk-viability premise is unverifiable, so the savings figure must not be
        #    booked. A null MailboxSizeMB WITHOUT the MailboxUsage token reads as measured-absent
        #    and keeps the normal path (RC2 token contract). F1 is unaffected: its own gate
        #    already requires a MEASURED <5 MB mailbox.
        #    EXCEPTION (post-#131 run 20260727_222321 finding): a determined no-cloud-mailbox
        #    account ALWAYS has this shape -- the Graph MailboxUsage report has no row for a
        #    mailbox EXO does not host, so null size + the token is the NORMAL state of every
        #    genuine on-prem account, not a data gap. The 2 GB kiosk ceiling applies to an EXO
        #    mailbox such an account does not have, so the size question is answered-inapplicable
        #    (same reasoning under which 255 drops its 50 GB ask when determined) and this hedge
        #    must not intercept the determined leg below. Cross-premises-archive holders
        #    never reach this hedge: the archive card above answers them, unless the storage gate or the price guard already stopped (finding 11). --
        #    BF-087: the SAME hole exists on the OneDrive half of that storage gate, and 080
        #    already closed it ($odUnmeasured080, 080:183 -> its combined hedge). Both legs of
        #    081's gate are `$null -ne`-guarded, so a null ODStorageMB passes as "under 2 GB"
        #    exactly as a null mailbox size does. Same RC2 token form: null WITH the
        #    'OneDriveUsage' token is unmeasured, null WITHOUT it is measured-absent.
        #    The two hedges carry DELIBERATELY ASYMMETRIC exemptions, and this is the load-
        #    bearing part of the fix. The mailbox leg exempts $holdAnswered081 because the 2 GB
        #    EXCHANGE kiosk ceiling concerns a mailbox Exchange Online does not host for such an
        #    account -- the question is answered-inapplicable. That reasoning is mailbox-specific:
        #    an account with no cloud mailbox still HAS a OneDrive, and F3/F1 still cap it at
        #    2 GB, so exempting the OneDrive leg would reinstate an unverified-ceiling claim on
        #    precisely the hybrid population PR #132 was written for. No -not $isF1 on the OD leg
        #    either: F1's own gate requires zero OneDrive ACTIVITY, which is not a measured SIZE,
        #    and F1's OneDrive is the same 2 GB kiosk.
        $mailboxMeasured = ($null -ne $ctx.MailboxSizeMB) -or -not (@($ctx.MissingDataSources) -contains 'MailboxUsage')
        $mbxHedge081 = (-not $mailboxMeasured) -and (-not $isF1) -and (-not $holdAnswered081)
        $odHedge081  = ($null -eq $ctx.ODStorageMB) -and (@($ctx.MissingDataSources) -contains 'OneDriveUsage')
        if ($mbxHedge081 -or $odHedge081) {
            # Names only what was actually unmeasured (080:403-406's $unmeasuredParts idiom) --
            # a card claiming the mailbox could not be measured when it was, or vice versa, is
            # its own false statement.
            $unmeasuredParts081 = [System.Collections.Generic.List[string]]::new()
            if ($mbxHedge081) { [void]$unmeasuredParts081.Add('mailbox size') }
            if ($odHedge081)  { [void]$unmeasuredParts081.Add('OneDrive size') }
            $unmeasuredList081 = $unmeasuredParts081 -join ' and '
            $confirmClause081 = if ($unmeasuredParts081.Count -gt 1) { 'confirm both are under 2 GB' } else { "confirm the $unmeasuredList081 is under 2 GB" }
            $rec = [Recommendation]::new()
            $rec.Text = "Holds $sourceName ($([char]0x20AC)$($sourcePrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) and uses web/mobile apps only, which would otherwise suit $targetName ($([char]0x20AC)$($targetPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo).$activityNote$archiveNote081 The $unmeasuredList081 could not be measured this run, so the 2 GB Frontline kiosk ceiling cannot be verified -- $confirmClause081 before considering any change. A confirmed downgrade would reduce spend by $([char]0x20AC)$($delta.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
            $rec.Savings = [decimal]0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $rec.Metadata = @{ FlaggedSkus = [string[]]@($sourceSku); PlanTargetSku = $targetSku }
            if ($archiveOpen081) { $rec.Metadata['RemediationIneligible'] = $true }
            return $rec
        }

        # -- EXO-verified gate on the savings-bearing downgrade (mirrors 190-Arbitrage:140 and
        #    255-E3ToE1Downgrade:133). HasArchiveMailbox / IsLitigationHold are EXO-sourced and
        #    silently read "clear" on a -SkipEXO or failed-EXO run, so the archive/hold blocked
        #    branch above never fires and a possibly hold-bound mailbox would otherwise be booked
        #    a savings-bearing Frontline downgrade. --
        $exoDataVerified = Test-ExoDataVerified -Tenant $tenant -Ctx $ctx

        # Determined-inapplicable is not the same as unmeasured (PR #125 sweep): an account
        # with no Exchange Online mailbox cannot carry an M365 hold at all, so the question is
        # CLOSED rather than merely unanswered for it.
        #
        # Human decision (2026-07-27, Option A, mirrors 120-ExoRightSizing/255-E3ToE1Downgrade/
        # 190-Arbitrage/130-LegacyServiceAccount/050-NoActivity): every gate that could zero
        # Savings for a genuine reason -- archive/hold (:77), storage (:89), price (:115), and
        # the SharePoint-activity hedge (:138) -- is an EARLY RETURN above this point, and the
        # unmeasured-mailbox hedge above exempts the determined state (its size question is
        # answered-inapplicable for a no-cloud account, see its own comment). By the time
        # execution reaches here, EXO-unverified is the only thing left withholding Savings besides an open archive (finding 11),
        # exactly the same gap the five siblings already closed, so a determined account takes
        # the same confident leg an EXO-verified account would, not a text-only treatment.
        # ($holdAnswered081 is computed once, below the hold card.)

        $rec = [Recommendation]::new()
        if (($exoDataVerified -or $holdAnswered081) -and -not $archiveOpen081) {
            # Determined and EXO-verified fold their clause into the same lead sentence (mirrors
            # 255's $holdNote255 idiom) -- $holdNote081 is empty for the plain EXO-verified case,
            # so that shape is byte-identical to before this fix.
            $holdNote081 = if ($holdAnswered081) { Get-NoCloudMailboxHoldNote } else { "" }
            if ($isF1) {
                $rec.Text = "Holds $sourceName ($([char]0x20AC)$($sourcePrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) with no mailbox, OneDrive or SharePoint activity in the last $rpDays days.$holdNote081 $targetName ($([char]0x20AC)$($targetPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) provides calendar-only Exchange access (no mailbox), a 2 GB OneDrive kiosk, and view-only Office web apps -- it may match the actual usage profile at a lower cost. Note: F1 has NO mailbox rights and no Power Apps or Power Automate for Microsoft 365 -- confirm the user does not rely on $ppConfirm081 before considering a downgrade.$ppFollow081 Potential annual savings: $([char]0x20AC)$($delta.ToString('N2', [cultureinfo]::InvariantCulture))."
            } else {
                $rec.Text = "Holds $sourceName ($([char]0x20AC)$($sourcePrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but uses web/mobile apps only (no desktop Office or Teams desktop usage in the last $rpDays days).$activityNote$holdNote081 $targetName ($([char]0x20AC)$($targetPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) provides the same web/mobile access with a 2 GB kiosk mailbox and OneDrive -- it may be worth considering. Note: Frontline plans include no desktop Office apps and no archive; confirm the user does not need these before any change. Potential annual savings: $([char]0x20AC)$($delta.ToString('N2', [cultureinfo]::InvariantCulture))."
            }
            $rec.Savings = $delta; $rec.Confidence = 'Medium'; $rec.Tier = 2
        } else {
            # Two states reach this branch: an open archive (finding 11), which has its own sentence, and
            # an account Exchange Online returned no data for. A determined-inapplicable account reaches it
            # only with a malformed archive size, which is the first state. Only a genuinely unmeasured account
            # keeps this ask, including the "If clear, ..." conditional lead-in (the determined
            # branch above starts its follow-on sentence directly with the target plan, so it
            # never dangles a "clear of what?" off a sentence that already closed the question).
            $holdClause081 = if ($archiveOpen081) { $archiveNote081 } else { " Hold and archive state could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold, retention policy or active archive applies before considering a downgrade." }
            $followOn081 = 'If clear, '
            if ($isF1) {
                $rec.Text = "Holds $sourceName ($([char]0x20AC)$($sourcePrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) with no mailbox, OneDrive or SharePoint activity in the last $rpDays days.$holdClause081 $followOn081$targetName ($([char]0x20AC)$($targetPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) would provide calendar-only Exchange access (no mailbox), a 2 GB OneDrive kiosk, and view-only Office web apps, freeing approximately $([char]0x20AC)$($delta.ToString('N2', [cultureinfo]::InvariantCulture))/yr. Note: F1 has NO mailbox rights and no Power Apps or Power Automate for Microsoft 365 -- confirm the user does not rely on $ppConfirm081 before any change.$ppFollow081"
            } else {
                $rec.Text = "Holds $sourceName ($([char]0x20AC)$($sourcePrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but uses web/mobile apps only (no desktop Office or Teams desktop usage in the last $rpDays days).$activityNote$holdClause081 $followOn081$targetName ($([char]0x20AC)$($targetPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) would provide the same web/mobile access with a 2 GB kiosk mailbox and OneDrive, freeing approximately $([char]0x20AC)$($delta.ToString('N2', [cultureinfo]::InvariantCulture))/yr. Frontline plans include no desktop Office apps and no archive; confirm the user does not need these before any change."
            }
            $rec.Savings = [decimal]0; $rec.Confidence = 'Review'; $rec.Tier = 2
        }
        $rec.Metadata = @{ FlaggedSkus = [string[]]@($sourceSku); PlanTargetSku = $targetSku }
        if ($archiveOpen081) { $rec.Metadata['RemediationIneligible'] = $true }
        if ($imapGate081.Disclosure) {
            # Finding 10: the money sentence stays last (the euro chip reads it there).
            $moneyAt081 = $rec.Text.LastIndexOf(' Potential annual savings:')
            $rec.Text = if ($moneyAt081 -ge 0) { $rec.Text.Insert($moneyAt081, $imapGate081.Disclosure) } else { $rec.Text + $imapGate081.Disclosure }
            $rec.Metadata['MailProtocolUnchecked'] = $imapGate081.Reading
        }
        if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Target=$targetName } }
        return $rec
    }
}
