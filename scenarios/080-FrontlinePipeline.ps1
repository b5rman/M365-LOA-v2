# 080-FrontlinePipeline.ps1 - E3/E5 to F1/F3 frontline right-sizing
# Source: M365-LOA.ps1 lines 5230-5456
# Detects: enterprise-licensed users who only use web/mobile and could use frontline plans.
# Guards: archive mailbox, multi-PC activation, CPC Enterprise, storage limits.
@{
    Tag        = 'FRONTLINE'
    Category   = 'Frontline Right-Sizing'
    Tier       = 2
    Confidence = 'Medium'
    Priority   = 80
    DependsOn  = @('ActivityData')
    Evaluate   = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        # BF-040: this was a blanket `if ($ctx.IsDormant) { return $null }`. 081 was made
        # live-use aware after a real run showed the blanket form excluded 5 of that run's 7
        # funnel finalists -- a dormant-FLAGGED user who nonetheless shows live-use evidence is
        # precisely the frontline persona F3 targets. Same predicate as 081:30 so the two files
        # cannot drift. With no such evidence the dormancy-family scenarios still own the seat.
        #
        # NOTE for BF-045 below: this narrowing is what its comment anticipated. Until now
        # DORMANT / DORMANT_ADMIN / AUTOMATION_ACCOUNT could never appear in $priorResults here,
        # because 040 fires only when ctx.IsDormant and this line returned on exactly that. Those
        # deference legs are LIVE from here on, and are now covered by tests.
        if ($ctx.IsDormant) {
            $liveUseEvidence080 = (Test-HasHumanTeamsSignal -TeamsCalls $ctx.TeamsCalls -TeamsPrivateMsg $ctx.TeamsPrivateMsg -TeamsMeetingsOrganized $ctx.TeamsMeetingsOrganized) -or $ctx.HasRecentNonInteractive
            if (-not $liveUseEvidence080) { return $null }
        }

        # BF-045: this used to be
        #     $tier1Removal = (-not $ctx.HasAnyActivity -and $ctx.ActiveUser)
        # which was dead AND was not the check its own comment described. Dead, because
        # UserContext's HasAnyActivity is an OR that INCLUDES UsesWeb/UsesMobile/TeamsUsesWeb/
        # TeamsUsesMobile -- the same four flags :81-82 below requires -- so anything it caught
        # was already dropped there. And wrong, because it never looked at $priorResults: it
        # INFERRED a removal from activity data rather than OBSERVING one. Now it observes.
        #
        # Savings-aware for the dormancy family (the shared helper's own contract: a hold-blocked
        # or admin Savings=0 card RETAINS the licence, so a Frontline downgrade is still valid),
        # but PRESENCE-based for NO_ACTIVITY/BACKGROUND_SYNC -- the documented BF-051 exception,
        # because OutputWriter's NoActRightsizeSave hatch REPLACES the row total, so a
        # savings-aware defer there would render euros the row goes on to discard.
        #
        # Reachability, so a later reader knows which legs earn their place: :18 above already
        # returns on ctx.IsDormant, and 040 fires ONLY when ctx.IsDormant (040:16), so
        # DORMANT/DORMANT_ADMIN/AUTOMATION_ACCOUNT cannot co-occur with a live 080 today. They
        # are covered anyway via the shared helper rather than hand-picking the one live tag:
        # 030 and 050 both return on ctx.IsDormant (030:16, 050:21), so NEVER_SIGNED_IN and
        # NO_ACTIVITY/BACKGROUND_SYNC are the legs that actually fire -- and if :18 is ever
        # narrowed the way 081's was in PR #113, the dormancy legs become live with no edit
        # needed here. Calling the helper (never re-inlining its loop) is the house rule.
        if (Test-FullCostRemovalClaimed -PriorResults $priorResults) { return $null }
        if ($priorResults -and ($priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC'))) { return $null }

        # Only fire for premium suites. Alias-resolved membership (deep-review DR-020e,
        # decision D1): a real audit run always has $tenant.SkuData populated (Scenario
        # contract), so the old local hardcoded fallback list was effectively dead code
        # in production -- and because M365SkuData.json's premiumSuites is Enterprise-only
        # by design (it feeds Get-TenantFamilyInfo's classification), an SPB/Business
        # Premium/Business Standard frontline shape never matched here at all despite
        # this scenario's own fallback list treating Business Premium/Standard as
        # in-scope. Get-PremiumSuiteSet -IncludeBusinessFamily adds SPB/
        # O365_BUSINESS_PREMIUM to the RETURNED set without ever touching the JSON list
        # itself, and Test-IsPremiumSuite resolves a no-Teams/EEA/HUB alias spelling
        # (e.g. a HUB M3 Microsoft 365 E3 EEA variant) through SkuData.PlanCapabilityAliases
        # before testing membership. Microsoft_365_E3_Extra_Features was DROPPED from the
        # old fallback list: Microsoft Learn shows it is an add-on only (Avatars for
        # Teams, Bing Chat Enterprise, Clipchamp, Loop, Universal Print, Windows
        # Autopatch -- verified 2026-07-19), with no Exchange/mailbox service plan and no
        # price row in M365SkuPricing.csv -- it was never a real premium suite trigger.
        $premiumSet = Get-PremiumSuiteSet -SkuData $tenant.SkuData -IncludeBusinessFamily
        # Register item 70 (2027-01-01): on an account with two suites the move is priced on the first one that 070-DuplicateDetection
        # (Priority 70, runs first) has not put forward. 070 already books the whole price of the other one, and the person keeps the
        # suite that stays, so that is the plan a frontline license would replace. Before, the figure depended on the order of the
        # license list. The same pick as 090 and 255. With every suite put forward there is none to move.
        $userPremiumSku = $ctx.SkuList | Where-Object {
            (Test-IsPremiumSuite -Sku $_ -Set $premiumSet -SkuData $tenant.SkuData) -and
            -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $_)
        } | Select-Object -First 1
        if (-not $userPremiumSku) { return $null }

        # BF-026 (Bruno's call, 2026-08-15): Business STANDARD is on the BUSINESS ladder, and
        # its natural downgrade is Microsoft 365 Business Basic -- 145-BusinessDowngrade's
        # whole job. It only reaches this scenario because Get-PremiumSuiteSet
        # -IncludeBusinessFamily adds O365_BUSINESS_PREMIUM (the historically misnamed String
        # ID for Business STANDARD) to the premium set, after which 145 deferred on the
        # FRONTLINE tag and stayed silent.
        #
        # A Frontline SKU is the worse destination on EVERY axis. M365 F3 is priced off
        # SPE_F1, which costs MORE than Business Basic, so it books a SMALLER saving off
        # Business Standard; and it drops the mailbox from 100 GB to a 2 GB Kiosk mailbox and
        # OneDrive from 1 TB to 2 GB. Business Basic keeps both (same mailboxQuotaOverrideGB
        # 100 GB entry, same Exchange Plan 1 tier) and gives up only the desktop Office apps
        # this user is already not using -- which is the entire finding.
        #
        # THREE things about this guard are load-bearing:
        # 1. It must run BEFORE GUARD 0. 145 defers on FRONTLINE_BLOCKED and FRONTLINE_RESCUE
        #    as well as FRONTLINE (145:24-25), so emitting ANY of them hands the seat back to
        #    a scenario that will refuse it -- leaving no assessment at all. Hold/archive are
        #    not blockers for the Business Basic target anyway (same Exchange tier, same
        #    quota), unlike the Frontline target this scenario would otherwise propose.
        # 2. It keys on SkuData.BusinessStandardSkus with a RAW `-in`, byte-identical to the
        #    predicate 145 ACCEPTS on (145:43-45). Alias-resolving here while 145 does not
        #    would hand off a spelling 145 rejects and silently delete the finding -- the
        #    hand-off predicate must never be wider than the receiver's.
        # 3. Business PREMIUM (SPB) is deliberately NOT handed off: 145 triggers only on
        #    BusinessStandardSkus, so SPB has nowhere to land and stays this scenario's.
        #
        # The F1 leg goes with it (a zero-mailbox Standard holder would have scored a larger
        # delta against M365 F1). Deliberate: F1 is equally off the Business ladder and
        # equally strips the mailbox, so keeping it would contradict the principle this guard
        # establishes.
        $bizStandardSkus = $tenant.SkuData.BusinessStandardSkus
        if ($bizStandardSkus -and ($userPremiumSku -in $bizStandardSkus)) { return $null }

        # Core check: no desktop app usage (web/mobile only) - must have SOME activity
        if ($ctx.UsesDesktop) { return $null }
        if ($ctx.TeamsUsesDesktop) { return $null }  # Teams desktop also disqualifies
        $hasWebMobile = ($ctx.UsesMobile -or $ctx.UsesWeb -or $ctx.TeamsUsesMobile -or $ctx.TeamsUsesWeb)
        if (-not $hasWebMobile) { return $null }

        # Skip admins (need full suite capabilities)
        if ($ctx.IsAdmin -and -not $ctx.IsLowPrivAdmin) { return $null }
        # Audit finding 07: a high-privilege role whose holders are not all known could apply to this account (a low-privilege admin included), so
        # nothing shows the account may take this change. An unread low-privilege role alone does not stop it.
        if (Test-LoaAdminStatusUnresolved -Ctx $ctx -HighPrivilegeOnly) { return $null }

        # Skip if the M365 Apps usage REPORT is missing (not actionable without data).
        # FU-14: this was `if (-not $ctx.M365App)`, a PER-USER row test standing in for a
        # REPORT-level question, and the two states it conflated are the BF-109 pair:
        #   report not downloaded -> nothing was measured, stay silent (unchanged outcome,
        #     now for the right reason -- and correctly silent even for a user who HAS a row
        #     from some earlier state, since the run as a whole measured nothing);
        #   report downloaded, no row for this user -> a MEASURED zero: this account opened no
        #     Office app on any platform in the window, which is precisely the population this
        #     scenario exists for. A Teams-web-only holder generates no m365AppDetail row at
        #     all, and $hasWebMobile above still has the Teams device report to prove web use,
        #     so such a seat is a genuine Frontline candidate that used to be dropped in silence.
        # Byte-identical token read to 255:292 / 256:451 / 280:110 / 050:123.
        $m365AppMeasured080 = ($tenant -and $tenant.ContainsKey('AvailableData') -and
                               @($tenant.AvailableData) -contains 'M365AppUsageData')
        if (-not $m365AppMeasured080) { return $null }

        $currentSuiteName = Resolve-SkuFriendlyName $userPremiumSku
        # Audit finding 37: a move off this suite to a license without the Exchange DLP right is held back. The card
        # keeps the suite, books nothing, claims no license and names no target.
        $newDlpHeld080 = {
            param($Gate)
            $heldRec = [Recommendation]::new()
            $heldRec.Tag = 'FRONTLINE_BLOCKED'; $heldRec.Category = 'Frontline Right-Sizing'
            $heldRec.Text = "Has $currentSuiteName and only uses web/mobile apps. A move to a license without Exchange data loss prevention is not proposed while this is open.$($Gate.Note)"
            $heldRec.Savings = 0; $heldRec.Confidence = 'Review'; $heldRec.Tier = 2
            $heldRec.Metadata['RemediationIneligible'] = $true
            $heldRec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($userPremiumSku)
            return $heldRec
        }
        $currentPrice = Get-SkuMonthlyPrice $userPremiumSku

        # BF-108 / BF-091: every downgrade target in this file was a hardcoded WITH-Teams
        # literal (SPE_F1, M365_F1, SPE_E3, STANDARDPACK, O365_BUSINESS_ESSENTIALS), while the
        # SOURCE price is read from the held spelling. A customer who deliberately unbundled
        # Teams was therefore quoted a delta against a product that re-bundles it -- the RC4
        # defect class -- and, because every no-Teams edition is cheaper than its with-Teams
        # twin, the quoted figure also UNDERSTATED the real saving.
        #
        # NAME-BASED, via the shared Helpers export, and NOT the suiteIncludes TEAMS1 read the
        # closed-list scenarios (085/145/180/250/255/265) use. This scenario's source set is
        # Get-PremiumSuiteSet -- an OPEN set -- and it admits DEVELOPERPACK_E5, which is priced
        # (55.20), is a premiumSuites member, and carries a catalogue entry missing TEAMS1 even
        # though Microsoft Learn lists TEAMS1/TEAMS/MCOSTANDARD/MCOEV for that product. A TEAMS1
        # read here would aim a genuine with-Teams holder at the EEA no-Teams F3 and OVERSTATE
        # by EUR 11.64/yr with the wrong product -- strictly worse than the bug being fixed.
        # See Test-SkuIsNoTeams's own docstring for the full evidence.
        $srcNoTeams080 = Test-SkuIsNoTeams -Sku $userPremiumSku -SkuData $tenant.SkuData

        # Final whole-branch review FIX 3: this scenario's F-series downgrade target is
        # SPE_F1 (see :201 below), NOT the Office 365 F3 (DESKLESSPACK) spelling -- the two
        # products carry different entitlements (SPE_F1's suiteIncludes carries AAD_PREMIUM
        # + INTUNE_A; DESKLESSPACK carries neither). A bare "F3" earlier in this file left
        # that ambiguous, in particular on GUARD3's licensing-prerequisites claim, which is
        # true only for SPE_F1. Resolved once here (never hand-written) and reused wherever
        # "F3" needs a full-name antecedent before any bare abbreviation.
        #
        # BF-108: the antecedent must name the target this run will actually propose, so it
        # follows $srcNoTeams080 rather than the SPE_F1 literal. Price-guarded at the point of
        # use (the standard branch below); the guards that only NAME it are unaffected by a
        # missing price row.
        $f3TargetSku = if ($srcNoTeams080) { 'Microsoft_365_F3_EEA_(no_Teams)' } else { 'SPE_F1' }
        $f1TargetSku = if ($srcNoTeams080) { 'Microsoft_365_F1_EEA_(no_Teams)' } else { 'M365_F1' }
        $f3FriendlyName = Resolve-SkuFriendlyName $f3TargetSku

        # Audit finding 32. Every target of this card keeps the Teams position of the source and none includes Phone System, so F3
        # answers for all of them (pinned in tests/TeamsPhoneDependency.Tests.ps1). Every card from here on leaves through this block.
        $phone080 = Get-LoaTeamsPhoneGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userPremiumSku) -TargetSkus @($f3TargetSku)
        # Register item 74: 070 put a license forward only because the suite this card moves covers it (Enterprise Mobility + Security E3 beside Microsoft 365 E3). Where the
        # plan the card moves to does not cover it, it stays with the new plan and 070's removal is not counted: the rule of 255 and 256 (item 36). A second suite of the
        # card's own class ($suiteClass080: what this card itself could move) is not such a license; a smaller plan such as Business Basic is. Asked per target, because Microsoft 365 F3 covers what Office 365 E1 does not.
        $suiteClass080 = [string[]]@($ctx.SkuList | Where-Object { Test-IsPremiumSuite -Sku $_ -Set $premiumSet -SkuData $tenant.SkuData })
        # Owner decision 87: an add-on sold for frontline workers that 070 put forward does not stay when the card moves to a plan that is not a frontline plan: 070's claim
        # stands. One that 070 did not put forward (beside Microsoft 365 E3) is a held license no card claims, and is read as before.
        # Microsoft's Modern Work Plan Comparison (Enterprise), footnote 2: the Defender, Purview and Defender + Purview Suites for frontline workers require Microsoft 365
        # F1/F3, or Office 365 F3 with Enterprise Mobility + Security E3; under Office 365 E1 they are not applicable. The other frontline add-ons are read the same way, by
        # part number: it ends in _FLW or starts with SPE_F5_. One catalogue name does not, Microsoft_Defender_for_Endpoint_F2; 070 does not put it forward, so nothing is asked about it here.
        # The frontline plans this card moves to are the two named here.
        $frontlineAddOns080 = [string[]]@($ctx.SkuList | Where-Object { $_ -match '_FLW$|^SPE_F5_' })
        $keptFor080 = {
            param([string]$Target, [hashtable]$Reattributed)
            $notWithTarget080 = [string[]]@(if ($Target -notin $f3TargetSku, $f1TargetSku) { $frontlineAddOns080 })
            Get-LoaDuplicateClaimsOnMovedSuite -PriorResults $priorResults -MovedSku $userPremiumSku -TargetSku $Target -SkuData $tenant.SkuData -SuiteClass $suiteClass080 -Ctx $ctx -Tenant $tenant -Reattributed $Reattributed -NotWithTarget $notWithTarget080
        }
        $finish080 = {
            param($Card)
            # Settled by Invoke-Scenarios after its hold steps, and only while the card still books (Helpers' Complete-LoaMoveClaim).
            if (-not $phone080.Blocked -and $Card.Savings -gt 0 -and $Card.Metadata['PlanTargetSku']) {
                $handedOn080 = @{}
                $kept080 = & $keptFor080 ([string]$Card.Metadata['PlanTargetSku']) $handedOn080
                # The frontline add-ons of decision 87: 070's claim stands, and its text says that they cannot stay with this plan either.
                $notWithPlan080 = [string[]]@(if ([string]$Card.Metadata['PlanTargetSku'] -notin $f3TargetSku, $f1TargetSku) { $frontlineAddOns080 })
                # Owner decision 103: with a frontline plan that stays on the account (the plans of footnote 2 above) the add-on can still be used, so the text keeps its old words.
                # Only the words: the claim stands (register item 84). A license that 070 put forward and this move keeps stays too (EMS E3 beside Office 365 F3).
                if ($notWithPlan080.Count -gt 0) {
                    $claimedBefore080 = Get-PriorClaimedSkus -PriorResults $priorResults
                    $stays080 = @($ctx.SkuList | Where-Object { $_ -ne $userPremiumSku -and ($_ -notin $claimedBefore080 -or $_ -in $kept080) } | ForEach-Object { Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData })
                    if ($stays080 -contains 'SPE_F1' -or $stays080 -contains 'M365_F1' -or ($stays080 -contains 'DESKLESSPACK' -and $stays080 -contains 'EMS')) { $notWithPlan080 = [string[]]@() }
                }
                if (@($kept080).Count -gt 0 -or $handedOn080.Count -gt 0 -or $notWithPlan080.Count -gt 0) {
                    $Card.Metadata['PendingKeptDuplicates'] = @{ Skus = [string[]]@($kept080); MovedSku = [string]$userPremiumSku; TargetSku = [string]$Card.Metadata['PlanTargetSku']; Reattributed = $handedOn080; NotWithTarget = $notWithPlan080 }
                }
            }
            if (-not $phone080.Blocked) { return $Card }
            if ($Card.Tag -eq 'FRONTLINE_BLOCKED') {
                $Card.Text = $Card.Text.TrimEnd() + $phone080.Note
            } else {
                $Card.Tag = 'FRONTLINE_BLOCKED'
                $Card.Text = "Has $currentSuiteName and only uses web/mobile apps. A move to a smaller license is not proposed while this is open.$($phone080.Note)"
            }
            foreach ($key in 'ArchiveCapacityBasis', 'RequiredArchiveSkus', 'PlanTargetSku') { [void]$Card.Metadata.Remove($key) }   # they describe the target
            Set-LoaTeamsPhoneHold -Rec $Card -RemovedSkus @($userPremiumSku)
            return $Card
        }

        # A co-held standalone Apps SKU independently entitles desktop Office regardless of
        # what happens to $userPremiumSku -- the "F3 deactivates Office" warnings below must
        # not assert that unconditionally when this account also holds one (issue #45).
        $standaloneAppSkus = Get-StandaloneAppsSkus
        $coHeldAppsSku = $ctx.SkuList | Where-Object { $_ -in $standaloneAppSkus } | Select-Object -First 1

        # -- Hold / EXO-verification signals (BF-004): computed once, consumed by every
        # branch below that books positive Savings for FRONTLINE or FRONTLINE_RESCUE.
        # Test-HoldQuestionAnswered / Test-ExoDataVerified are the same shared helpers
        # 081-BusinessToFrontline already uses for the identical F-series-target problem --
        # this scenario never picked them up.
        $holdAnswered080 = Test-HoldQuestionAnswered -Ctx $ctx
        $exoDataVerified080 = Test-ExoDataVerified -Tenant $tenant -Ctx $ctx
        $sizeUnmeasured080 = ($null -eq $ctx.MailboxSizeMB) -and (@($ctx.MissingDataSources) -contains 'MailboxUsage') -and -not $holdAnswered080
        # Code-review follow-up (cubic): GUARD 4's storage gate below checks BOTH
        # MailboxSizeMB and ODStorageMB against the 2 GB kiosk ceiling, but the hedge
        # that follows it only ever checked mailbox size -- an unmeasured OneDrive size
        # (ODStorageMB null, 'OneDriveUsage' in MissingDataSources) silently passed
        # GUARD4 as "not over 2 GB" and could reach the standard branch's confident
        # savings with the OneDrive half of the ceiling never actually verified. Kept
        # SEPARATE from $sizeUnmeasured080 (not folded into GUARD 1's archive-eligibility
        # check, which is mailbox-size-only by design -- archive capacity has nothing to
        # do with OneDrive) and combined only at GUARD 4's own hedge below.
        $odUnmeasured080 = ($null -eq $ctx.ODStorageMB) -and (@($ctx.MissingDataSources) -contains 'OneDriveUsage')

        # -- GUARD 0: Litigation hold -> Frontline plans (F1/F3) provide no hold rights at
        # all. Block unconditionally (independent of the archive check below) rather than
        # silently proceeding into a confident RESCUE/standard recommendation.
        if ($ctx.IsLitigationHold) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'FRONTLINE_BLOCKED'; $rec.Category = 'Frontline Right-Sizing'
            if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ BlockReason='Hold' } }
            # The marker wording is longer, so it takes sentences of its own (each stays within a rendered bullet).
            $hold080 = Get-LoaHoldWording -Ctx $ctx
            $holdBlock080 = if ($hold080.Confirmed) {
                " -- but this account has $($hold080.AHold), and Frontline plans (F1/F3) provide no hold rights. A Frontline downgrade is not a safe target here; review whether the hold is still required before considering any change."
            } else {
                ". This account has $($hold080.AHold). Frontline plans (F1/F3) provide no hold rights, so a Frontline downgrade is not a safe target here; confirm which holds apply before considering any change."
            }
            $rec.Text = "Has $currentSuiteName ($([char]0x20AC)$($currentPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) and only uses web/mobile apps, which would otherwise suit a Frontline plan$holdBlock080"
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            return (& $finish080 $rec)
        }

        # Held Cloud-PC-prerequisite licences, resolved ONCE for GUARD 1's dependency check
        # below and GUARD 3 further down (cubic PR #190 P1 hoisted this from GUARD 3 -- the
        # rationale for the predicate choice lives with GUARD 3's own comment block).
        $cpcPrereqSkus080 = @($ctx.SkuList | Where-Object { Test-CpcRequiresSuitePrereq -Sku $_ })

        # The archive branch runs before the ordinary Frontline activation/storage guards,
        # but its F3+EOA candidate must meet those same target-specific facts. Resolve the
        # shared activation evidence once so the early and ordinary paths cannot drift.
        $activationsVerifiable = ($tenant.ContainsKey('AvailableData') -and @($tenant.AvailableData) -contains 'ActivationsData')
        $winActTotal = Get-DesktopActivationCount -Lookups $tenant.Lookups -Upn $ctx.UPN

        $archiveState080 = Get-LoaArchiveProvisioning -Ctx $ctx
        $archiveReading080 = $archiveState080.Reading
        $archiveProvisioned080 = $archiveState080.Provisioned
        $archiveStateUnresolved080 = $archiveState080.Unresolved
        $archivePresent080 = ($archiveProvisioned080 -or $archiveStateUnresolved080)
        $archiveSizeSentence080 = if ($archiveReading080.Measured) {
            [decimal]$archiveMb080 = $archiveReading080.Mb
            $archiveMbDisplay080 = if ($archiveMb080 -gt 0 -and $archiveMb080 -lt 0.01d) {
                '<0.01'
            } elseif ($archiveMb080 -lt [decimal]51200 -and [math]::Round($archiveMb080, 2) -ge [decimal]51200) {
                '<51200'
            } else {
                $archiveMb080.ToString('0.##', [System.Globalization.CultureInfo]::InvariantCulture)
            }
            "The active archive is measured at $archiveMbDisplay080 MB"
        } elseif ($archiveStateUnresolved080 -and -not $archiveProvisioned080) {
            'Archive presence and size could not be measured this run'
        } else {
            'The active archive size could not be measured this run'
        }
        $archiveSizeText080 = $archiveSizeSentence080.Substring(0,1).ToLowerInvariant() + $archiveSizeSentence080.Substring(1)

        # -- GUARD 1: Archive mailbox -> F3 includes no archive natively (EOA add-on exists) --
        # BF-062: the two-field house check (canonical spelling at 255:51, live at nine other
        # sites incl. 030/040/050/130/170/190/205/256). HasArchiveMailbox is derived from the
        # Graph MailboxUsage string while ArchiveStatus is the independent EXO-sourced field --
        # they populate independently, and this file has no downstream catch: its EXO hedges
        # fire only when EXO was NOT verified, which is exactly when ArchiveStatus is empty.
        if ($archivePresent080) {
            $mbDisp = if ($null -ne $ctx.MailboxSizeMB) { "$($ctx.MailboxSizeMB) MB primary" } else { "unknown primary size" }
            # Check for rescue target (E1/Business Basic -- both support a 50 GB archive;
            # the PRIMARY mailbox differs since Microsoft's summer 2026 packaging update:
            # E1 keeps 50 GB, Business Basic is now 100 GB -- sized per target below via
            # SkuData.MailboxQuotaOverrideGB. The <45000 MB gate deliberately stays at the
            # conservative 50 GB-derived value for both targets; relaxing the Business
            # path to <92160 MB is a tracked follow-up (the archive-size caveat would
            # need re-examination first).
            if ($sizeUnmeasured080) {
                $rec = [Recommendation]::new()
                $rec.Tag = 'FRONTLINE_BLOCKED'; $rec.Category = 'Frontline Right-Sizing'
                if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ BlockReason='Size' } }
                $rec.Text = "Has $currentSuiteName ($([char]0x20AC)$($currentPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) and only uses web/mobile apps. $archiveSizeSentence080, but the primary mailbox size could not be measured this run -- whether a rescue target (E1/Business Basic) fits under its quota cannot be verified. Confirm the mailbox size before considering any change."
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                return (& $finish080 $rec)
            }
            if ($null -eq $ctx.MailboxSizeMB -or $ctx.MailboxSizeMB -lt 45000) {
                # A licence a prior card already books for REMOVAL cannot be a survivor
                # (round-4 PR 3 verify-agent HIGH): on an SPE_E3+EMS seat 070 books the EMS as
                # redundant-with-suite -- counting it as the survivor would release a netting on
                # top of 070's claim (the OutputWriter row sums both). ASSIGN then filter --
                # piping Get-PriorClaimedSkus nests the leading-comma array (PR #165 contract).
                # PRECISION NOTE: the claimed set is savings-aware but STAMP-wide -- a downgrade
                # producer's stamp (whose target may retain the token) also lands here. That can
                # only flip survives true->false, i.e. keep a block/netting (understate) --
                # money-safe, never a release on unowed grounds. This pool answers the Cloud PC
                # dependency check below. The compliance netting further down starts from the same
                # claimed set and adds back what stays with the plan it prices ($staysWith080, register
                # item 74), asked for the rescue plan and for Microsoft 365 F3 apart. 070's claim is
                # withdrawn for the plan the card books (PlanTargetSku), so price and claim agree.
                $claimedSkus080 = Get-PriorClaimedSkus -PriorResults $priorResults
                $survivorPool080 = @($ctx.SkuList | Where-Object { $_ -notin $claimedSkus080 })

                # cubic PR #190 P1: GUARD 1 runs BEFORE GUARD 3, so a Cloud PC holder with a
                # small-archive mailbox was booked an E1/Business Basic rescue -- and neither
                # rescue target carries Windows 10/11 Enterprise, Intune or Entra ID P1, nor
                # sits on Learn's Flex qualifying-licence list, so acting on that card breaks
                # the Cloud PC assignment (Enterprise AND Frontline/Shared Use alike; Windows
                # 365 BUSINESS never enters via the shared predicate). Same three-variable
                # discipline as 255:275-291: the dependency is LIVE only when a CPC-prereq
                # licence is held AND the source suite supplies the prerequisites
                # (Test-SkuBundlesCpcPrereq, fail-CLOSED -- an ENTERPRISEPACK source bundles
                # none, so O365-family archive seats keep the pre-existing rescue untouched)
                # AND not all three legs survive the removal via other held SKUs
                # (Get-CpcPrereqSurvivors over the prior-claim-filtered pool).
                $cpcSurvG1 = $null
                $cpcRescueDependency080 = $false
                if (($ctx.HasCpcEnterprise -or $cpcPrereqSkus080.Count -gt 0) -and
                    (Test-SkuBundlesCpcPrereq -Sku $userPremiumSku -SkuData $tenant.SkuData)) {
                    $cpcSurvG1 = Get-CpcPrereqSurvivors -SkuList $survivorPool080 -RemovedSku $userPremiumSku -SkuData $tenant.SkuData
                    $cpcRescueDependency080 = -not ($cpcSurvG1.Intune -and $cpcSurvG1.Entra -and $cpcSurvG1.Windows)
                }
                if ($cpcRescueDependency080) {
                    # The archive-capable target that also keeps the prerequisites is E3 --
                    # GUARD 3's own variant-aware pick (KEEP IN SYNC with GUARD 3's
                    # $e3TargetSku): its Exchange Plan 2 tier carries the archive natively, so
                    # the <45 GB primary gate above is already enough. E5->E3 keeps Entra ID P1
                    # and MDO P1, so no compliance netting is owed on this move (GUARD 3's own
                    # card nets nothing for the same reason).
                    $cpcE3Sku080 = if ($srcNoTeams080) { 'Microsoft_365_E3_(no_Teams)' } else { 'SPE_E3' }
                    $cpcE3Name080 = Resolve-SkuFriendlyName $cpcE3Sku080
                    $cpcE3Price080 = Get-SkuMonthlyPrice $cpcE3Sku080
                    $cpcE3Save080 = if ($cpcE3Price080 -gt 0) { [math]::Round(($currentPrice - $cpcE3Price080) * 12, 2) } else { [decimal]0 }
                    $cpcG1Label080 = if ($ctx.HasCpcEnterprise) { 'Cloud PC Enterprise' } else { 'Windows 365 Frontline / Shared Use Cloud PC' }
                    # RC2 rule (cubic PR #190 round 3, mirroring 255's $cpcCapKnown machinery
                    # and this file's own $rescueBundleKnown gate below):
                    # Test-SkuBundlesCpcPrereq fails CLOSED to $true when neither the held
                    # spelling nor its canonical has a suiteIncludes row -- right for the
                    # GATE, but a fail-closed default must never be RENDERED as a
                    # determination or book money on it. Known = a row exists for the held
                    # spelling or its canonical. Structurally empty on today's catalogue
                    # (every premium suite has its own row post-BF-135) -- pinned by a
                    # synthetic-catalogue test because the real one cannot reach it.
                    $cpcG1SuiteMap = if ($tenant.SkuData -and $tenant.SkuData.SuiteIncludes) { $tenant.SkuData.SuiteIncludes } else { $null }
                    $cpcG1CapKnown = $false
                    if ($cpcG1SuiteMap) {
                        if ($cpcG1SuiteMap.ContainsKey($userPremiumSku)) {
                            $cpcG1CapKnown = $true
                        } else {
                            $cpcG1Canonical = Resolve-SkuCanonicalBase -Sku $userPremiumSku -SkuData $tenant.SkuData
                            $cpcG1CapKnown = ($cpcG1Canonical -ne $userPremiumSku) -and $cpcG1SuiteMap.ContainsKey($cpcG1Canonical)
                        }
                    }
                    $rec = [Recommendation]::new()
                    if (-not $cpcG1CapKnown) {
                        # Unknown bundle: the dependency stays ASSUMED (the gate's fail-closed
                        # posture is correct -- an unknown must never release the larger,
                        # potentially Cloud-PC-breaking E1/Business Basic delta), but the card
                        # says so honestly and books nothing. Cause-neutral wording copied
                        # from the rescue's own no-bundle-detail arm below (256:743's idiom);
                        # the E3 figure stays as a conditional when it is priced.
                        $cpcG1CondFigure080 = if ($cpcE3Save080 -gt 0) {
                            " If the dependency is confirmed, a move to $cpcE3Name080 ($([char]0x20AC)$($cpcE3Price080.ToString('N2', [cultureinfo]::InvariantCulture))/mo) would free up to approximately $([char]0x20AC)$($cpcE3Save080.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
                        } else { "" }
                        $rec.Tag = 'FRONTLINE_BLOCKED'; $rec.Category = 'Frontline Right-Sizing'
                        if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ BlockReason='Cloud' } }
                        $rec.Text = "Has $currentSuiteName and only uses web/mobile apps. This account has archive coverage requirements ($mbDisp; $archiveSizeText080), so $f3FriendlyName is not suitable, and it also holds a $cpcG1Label080 license. The licensing data available to this audit holds no bundle detail for this license edition, so whether the current suite supplies the Cloud PC's licensing prerequisites could not be confirmed and is assumed as a precaution -- an E1/Business Basic rescue is not proposed, and no savings figure is booked here.$cpcG1CondFigure080"
                        $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                        return (& $finish080 $rec)
                    }
                    if ($cpcE3Save080 -gt 0) {
                        $rec.Tag = 'FRONTLINE_RESCUE'; $rec.Category = 'Frontline Right-Sizing'
                        $rec.Metadata['PlanTargetSku'] = $cpcE3Sku080   # keeps the desktop apps: what Set-LoaCopilotPlanHold asks
                        if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Target=$cpcE3Name080; CloudPcTarget=$true } }
                        $rec.Text = "Has $currentSuiteName ($([char]0x20AC)$($currentPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but only uses web/mobile apps. This account has archive coverage requirements ($mbDisp; $archiveSizeText080), so $f3FriendlyName is not suitable, and it also holds a $cpcG1Label080 license -- $currentSuiteName supplies Cloud PC licensing prerequisites (Windows 10/11 Enterprise, Microsoft Intune and Entra ID P1) that an E1/Business Basic rescue would remove, breaking the Cloud PC assignment. $cpcE3Name080 ($([char]0x20AC)$($cpcE3Price080.ToString('N2', [cultureinfo]::InvariantCulture))/mo) keeps both the archive rights and the Cloud PC prerequisites. A downgrade may be worth considering. Potential savings: $([char]0x20AC)$([math]::Round($currentPrice - $cpcE3Price080, 2).ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($cpcE3Save080.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
                        $rec.Savings = $cpcE3Save080; $rec.Confidence = 'Medium'; $rec.Tier = 2
                        if (-not ($exoDataVerified080 -or $holdAnswered080)) {
                            $rec.Text += " Hold status could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold or retention policy applies before downgrading."
                            $rec.Savings = [decimal]0; $rec.Confidence = 'Review'
                        } else {
                            $rec.Metadata.FlaggedSkus = [string[]]@($userPremiumSku)
                        }
                        return (& $finish080 $rec)
                    }
                    $rec.Tag = 'FRONTLINE_BLOCKED'; $rec.Category = 'Frontline Right-Sizing'
                    if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ BlockReason='CloudArchive' } }
                    if ($cpcE3Price080 -le 0) {
                        # Price guard (R9): a card, never a silent drop -- name the product.
                        $rec.Text = "Has $currentSuiteName and only uses web/mobile apps. This account has archive coverage requirements ($mbDisp; $archiveSizeText080), so $f3FriendlyName is not suitable, and it also holds a $cpcG1Label080 license whose prerequisites rule out an E1/Business Basic rescue -- the target satisfying both constraints is $cpcE3Name080, which has no price in the current catalogue, so the saving could not be quantified. Review once current pricing for that edition is confirmed."
                    } else {
                        $rec.Text = "Has $currentSuiteName ($([char]0x20AC)$($currentPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) and only uses web/mobile apps. This account has archive coverage requirements ($mbDisp; $archiveSizeText080), so $f3FriendlyName is not suitable, and it also holds a $cpcG1Label080 license -- $currentSuiteName supplies Cloud PC licensing prerequisites that an E1/Business Basic rescue would remove. No lower-cost target satisfies both the archive and the Cloud PC prerequisites at current pricing, so the current suite appears to be the fitting tier for this combination -- review whether the archive and the Cloud PC are both still required."
                    }
                    $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                    return (& $finish080 $rec)
                }

                $tenantFamily = if ($tenant.ContainsKey('TenantFamily')) { $tenant.TenantFamily } else { 'Enterprise' }
                # 250-seat safety buffer (300-seat hard limit minus headroom) -- mirrors
                # 190-Arbitrage's cross-family eligibility gate. A Mixed tenant that genuinely
                # holds a handful of Business-family seats amid thousands of Enterprise seats
                # must not be steered onto Business Basic once that migration would push the
                # combined Business-family footprint past the 300-seat cap; fall back to the
                # always-available Enterprise-family E1 target instead (seat-cap protection
                # sweep, 2026-07-12).
                $combinedArbitrageSeats = Get-CombinedArbitrageSeats -Tenant $tenant
                # Run 20260903_100239 (B1): the seat gate exists to keep an ENTERPRISE-family
                # seat (E3/E5 -> Business Basic) from ADDING a Business-family seat. A source
                # that is itself Business-family -- Business Premium and its no-Teams
                # spellings, the only Business sources left in this branch since BF-026 handed
                # Business Standard to 145 -- already occupies the Business quota, so Basic is
                # a WITHIN-family swap and the gate protects nothing there. On the run that
                # surfaced this (family Mixed, 263 combined seats) four Business Premium
                # holders were steered to Office 365 E1 at EUR 27.12/yr: the wrong family, a
                # 50 GB mailbox instead of 100 GB, and an under-commit against the Basic route
                # (EUR 55.08/yr on the same netting). Membership is held-OR-canonical against
                # SkuData.BusinessFamilySkus (100-CopilotAdoption:157-162's idiom) so the EEA
                # / no-Teams spellings resolve through the alias map. The family reading
                # itself (Mixed) is correct and untouched; Enterprise-family sources keep the
                # gate exactly as before, and the money path below is the SAME code either
                # way -- only the target selection moves.
                $bizFamilySkus080 = if ($tenant.SkuData -and $tenant.SkuData.ContainsKey('BusinessFamilySkus')) { @($tenant.SkuData.BusinessFamilySkus) } else { @() }
                $srcIsBusinessFamily080 = [bool]($bizFamilySkus080.Count -gt 0 -and (
                    ($userPremiumSku -in $bizFamilySkus080) -or
                    ((Resolve-SkuCanonicalBase -Sku $userPremiumSku -SkuData $tenant.SkuData) -in $bizFamilySkus080)))
                # BF-091: the rescue target follows the source's Teams position (see
                # $srcNoTeams080 above). Both no-Teams spellings are priced -- Business Basic
                # EEA (no Teams) 4.90 vs 6.37, Office 365 E1 (no Teams) 5.88 vs 8.70 -- so the
                # old literals understated the rescue delta by EUR 17.64/yr and EUR 33.84/yr
                # respectively while naming a product that re-bundles Teams.
                if ($srcIsBusinessFamily080 -or ($tenantFamily -ne 'Enterprise' -and $combinedArbitrageSeats -le 250)) {
                    $rescueSku = if ($srcNoTeams080) { "Microsoft_365_Business_Basic_EEA_(no_Teams)" } else { "O365_BUSINESS_ESSENTIALS" }
                } else {
                    $rescueSku = if ($srcNoTeams080) { "Office_365_E1_(no_Teams)" } else { "STANDARDPACK" }
                }
                # Friendly name resolved from M365SkuData.json (single source of truth).
                # RC4: neither E1 nor Business Basic includes Entra P1 or MDO P1, so a downgrade
                # strips only whichever the SUITE BEING DOWNGRADED itself bundles. Gate each leg on
                # that suite's own SuiteIncludes -- NOT on EffectiveSkuSet, which is the union of ALL
                # held SKUs: an ENTERPRISEPACK+EMS user in CA scope draws Entra P1 from EMS, which
                # survives the E3->E1 downgrade and must NOT be netted (EffectiveSkuSet would still
                # contain AAD_PREMIUM via EMS and over-net it). ENTERPRISEPACK's SuiteIncludes carries
                # no AAD_PREMIUM, so this gate correctly skips the CA leg for the O365 family, while
                # M365 E3/E5 and SPB (which do bundle it) still net. Priced via the shared
                # Get-ComplianceNettingAddon helper (self-review 2026-07-10).
                # BF-102 / BF-119: HELD-SPELLING FIRST, CANONICAL FAMILY AS FALLBACK. The read
                # above was held-spelling-only, while the gate that admits a SKU to this scenario
                # (Test-IsPremiumSuite, :75) alias-resolves -- so a spelling with no suiteIncludes
                # row of its own reached here, produced an EMPTY list, and BOTH netting legs read
                # false on a suite that genuinely bundles Entra P1 and MDO P1. Measured against the
                # pre-BF-135 catalogue: nine premium-suite spellings HAD no row, and one of them,
                # Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing, is PRICED (53.25) --
                # so it reached the money. (BF-135/PR 2 has since given each its own row except
                # the deliberately allowlisted M365_E5_SUITE_COMPONENTS component SKU, which
                # this fallback still serves alongside any future rowless spelling.) For an
                # archive-bearing holder under 45 GB in CA + MDO
                # scope that was EUR 534.60/yr booked instead of EUR 436.92/yr: EUR 97.68/yr/user
                # of overstatement. This is PR #153's rule (d) on the money path -- unknown
                # capabilities must never read as "bundles nothing", which skips netting and
                # overstates, the worse direction. Held-first (never canonicalise first) keeps the
                # per-spelling truth where a row exists: M365EDU_A3_* alias to SPE_E3 while
                # carrying AAD_PREMIUM WITHOUT ATP_ENTERPRISE. Idiom copied back from
                # 255-E3ToE1Downgrade:270-276, which cites THIS branch as its own precedent.
                $rescueSuiteMap = if ($tenant.SkuData -and $tenant.SkuData.SuiteIncludes) { $tenant.SkuData.SuiteIncludes } else { $null }
                $rescueFamily = if ($rescueSuiteMap) { Resolve-SkuCanonicalBase -Sku $userPremiumSku -SkuData $tenant.SkuData } else { $userPremiumSku }
                $rescueSuiteIncludes = @(
                    if ($rescueSuiteMap -and $rescueSuiteMap.ContainsKey($userPremiumSku)) {
                        $rescueSuiteMap[$userPremiumSku]
                    } elseif ($rescueSuiteMap) {
                        if ($rescueFamily -ne $userPremiumSku -and $rescueSuiteMap.ContainsKey($rescueFamily)) { $rescueSuiteMap[$rescueFamily] }
                    }
                )
                # BF-102 / BF-119 (cubic r1, P1): the held-then-canonical read above still has a
                # residual -- when NEITHER spelling has a row, it produces an empty list, and an
                # empty list is indistinguishable from a suite that genuinely bundles nothing.
                # Both netting legs then read false and the GROSS delta is booked, which is the
                # overstating direction and precisely the failure mode the fallback was added to
                # close. Carrying the unknown explicitly is 256-ExoOnlyDowngrade's $suiteBundleKnown
                # idiom (256:292/:723/:743, PR #164): a priced suite whose bundle detail cannot be
                # established routes to the Review / Savings 0 arm and says why, rather than
                # quoting a figure that silently assumes no add-on has to be replaced.
                #
                # No live blast radius, stated as a measurement rather than a hope: at the time of
                # this fix all nine rowless premium-suite spellings resolved through the canonical
                # fallback, and BF-135/PR 2 has since filled their own rows, so nothing in the real
                # catalogue reaches this state. It is a structural guard for the spelling that has
                # not shipped yet, and it is pinned by a synthetic-catalogue test because the real
                # one cannot reach it.
                #
                # BF-167 SCOPE PIN: this stays ROW-ONLY and must NOT be intersected with
                # EffectiveSkuSet like the two netting legs below. It answers "is the bundle
                # detail KNOWABLE from the catalogue", not "does this user hold it" -- an
                # admin-disabled plan is a perfectly known bundle. Intersecting it would route
                # an ordinary seat into the no-bundle-detail BLOCKED arm (:360/:382) and delete
                # a real savings figure. Pinned by test.
                $rescueBundleKnown = [bool]($rescueSuiteMap -and
                                            ($rescueSuiteMap.ContainsKey($userPremiumSku) -or $rescueSuiteMap.ContainsKey($rescueFamily)))
                # BF-102 (a), MDO half: ctx.MdoCoverageNonBuiltIn is EXO-sourced and reads false
                # for EVERY user when the MDO POLICY collection failed -- a DIFFERENT signal from
                # Test-ExoDataVerified, which only answers whether mailbox data loaded. EXO can
                # connect, the mailbox sweep can populate (so the unverified-EXO zeroing below
                # never fires), and the policy fetch still fail, leaving the MDO leg silently
                # un-netted: EUR 20.76/yr/user overstated. Owner decision (Bruno, 2026-08-17,
                # 256:501-543 is the reference): net it as a PRECAUTION and state the basis --
                # do not route the card to Savings 0. Default $true keeps every existing run and
                # fixture byte-identical (020:195's back-compat gate).
                $mdoChecked080 = if ($tenant -and $tenant.ContainsKey('MdoCoverageChecked')) { [bool]$tenant.MdoCoverageChecked } else { $true }
                # BF-167: both legs used to stop at the RAW catalogue row, while the standard
                # F3/F1 path further down this same file (:612-618) had already moved onto the
                # disabled-aware EffectiveSkuSet. Two independent facts are needed, and both
                # legs now read the same three variables so they cannot disagree:
                #   $addX = $inXScope -and $rescueSrcBundlesX -and -not $rescueSurvivesX
                # (A) the SOURCE grants it TODAY -- the row AND, where the held spelling has
                #     its OWN suiteIncludes row, the disabled-aware EffectiveSkuSet (the Entra ID P1 leg its copy without Teams Rooms licences, $personalSet080 below): an
                #     admin-disabled service plan grants this user nothing and its replacement
                #     is not owed (050's BF-120 rule). The EffectiveSkuSet conjunct applies
                #     ONLY when the held row exists (Fable round-4 PR 3 review HIGH): for a
                #     ROWLESS spelling $rescueSuiteIncludes resolves via the canonical family
                #     but EffectiveSkuSet holds just the partnumber, so a bare intersection
                #     would read "grants nothing" and skip a netting that is genuinely owed --
                #     the BF-102/BF-119 EUR 97.68/yr overstatement this branch's canonical
                #     fallback exists to close. RC4 stays safe either way: ENTERPRISEPACK's
                #     row carries no AAD_PREMIUM, so the row conjunct is already false and the
                #     EMS-supplied token in the union can never pull it back in.
                # (B) nothing ELSE the user holds still supplies it after the downgrade --
                #     Helpers' Test-ComplianceTokenSurvives, which fails CLOSED to "no
                #     survivor" (keep netting, understate) so an unknown co-held SKU can never
                #     invent a saving. This is RC4's own concern generalised: RC4 closed the
                #     ENTERPRISEPACK+EMS case through the row, but an SPE_E3+EMS seat -- whose
                #     row DOES carry AAD_PREMIUM -- kept its Entra ID P1 through EMS and was
                #     netted anyway.
                $disabledPlans080 = if ($tenant -and $tenant.ContainsKey('UserDisabledPlansMap') -and $tenant.UserDisabledPlansMap -and
                                        $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) { $tenant.UserDisabledPlansMap[$ctx.UPN] } else { $null }
                $rescueHeldRow080 = [bool]($rescueSuiteMap -and $rescueSuiteMap.ContainsKey($userPremiumSku))
                # THE CONDITIONAL ACCESS LEG'S ENTRA ID P1 READ IS THE PERSON'S (2026-11-22, the follow-up to PR #419; owner ruling 2026-11-21). Teams Rooms Pro and Premium name Entra ID P1 in their rows and a Teams
                # Rooms licence is a DEVICE licence, so with the suite's own Entra ID P1 plan switched off the account's own set still held AAD_PREMIUM, from the Rooms licence: the term below that reads the set was true,
                # conjunct (B) (Test-ComplianceTokenSurvives skips a Rooms licence for a person) found no survivor, and the rescue target was priced with an Entra ID P1 the downgrade does not take away.
                # Helpers' Get-LoaPersonalEffectiveSkuSet is the account's own set for a room device and for an account holding no Rooms licence. The Defender leg keeps the account's own set: no Teams Rooms row
                # names ATP_ENTERPRISE (tests/RoomsWholeAccountReads.Tests.ps1 reads every Teams Rooms row in the catalogue). The standard path further down reads the Defender token alone, so it has no Entra ID P1 read to change.
                $personalSet080 = Get-LoaPersonalEffectiveSkuSet -Ctx $ctx -Tenant $tenant
                $rescueSrcBundlesMdo = [bool](($rescueSuiteIncludes -contains 'ATP_ENTERPRISE') -and
                                              ((-not $rescueHeldRow080) -or
                                               ($ctx.EffectiveSkuSet -and $ctx.EffectiveSkuSet.Contains('ATP_ENTERPRISE'))))
                $rescueSrcBundlesCa  = [bool](($rescueSuiteIncludes -contains 'AAD_PREMIUM') -and
                                              ((-not $rescueHeldRow080) -or
                                               $personalSet080.Contains('AAD_PREMIUM')))
                # $claimedSkus080 is computed once at the top of this branch (cubic PR #190 P1
                # reuses it for the Cloud PC dependency check); the survivor rationale and
                # PRECISION NOTE live there, and $staysWith080 below is the exception they name.
                # 2026-10-03: per licence where the inventory says which licence has a plan off --
                # EffectiveSkuSet is built per licence, so the suite's own plan switched off beside
                # a live copy elsewhere leaves the token in conjunct (A); that copy survives here
                # unless a prior card claims its licence and it does not stay with the plan priced.
                $licenseOff080 = Get-LoaUserLicenseOffEntry -Ctx $ctx -Tenant $tenant
                # Only a real positive duplicate/removal claim retires a held EOA before this
                # priority. Other earlier assessments are not evidence that the add-on leaves.
                # Register item 74: one that 070 put forward only because of the suite that moves stays too, so no second add-on is bought.
                $duplicatePrior080 = @{}
                foreach ($tag080 in @('DUPLICATE','DUPLICATE_REVIEW')) {
                    if ($priorResults.ContainsKey($tag080)) { $duplicatePrior080[$tag080] = $priorResults[$tag080] }
                }
                $duplicateClaimed080 = Get-PriorClaimedSkus -PriorResults $duplicatePrior080
                # Register item 74: a license that stays with the plan priced keeps supplying what it includes, so no replacement is bought for it. Asked per plan: a
                # frontline add-on that 070 put forward stays with Microsoft 365 F3 and not with the rescue plan (decision 87). F3 includes Entra ID P1 itself and asks for the other two only.
                $staysWith080 = {
                    param([string]$Target)
                    $keptHere080 = & $keptFor080 $Target @{}
                    $poolHere080 = @($ctx.SkuList | Where-Object { $_ -notin $claimedSkus080 -or $_ -in $keptHere080 })
                    # A frontline compliance add-on that 070 put forward and that stays keeps the archive as the archiving add-on does (205's rule).
                    $eoaHere080 = @($ctx.SkuList | Where-Object {
                        ($_ -eq 'EXCHANGEARCHIVE_ADDON' -and $_ -notin $duplicateClaimed080) -or
                        ($_ -in $keptHere080 -and (Test-SkuIsArchiveAddOn -Sku $_ -SkuData $tenant.SkuData))
                    })
                    $archiveHere080 = Get-RetainedArchiveEntitlement -Ctx $ctx -Tenant $tenant -RetainedSkus $eoaHere080 -SkuData $tenant.SkuData
                    [decimal]$withdrawn080 = 0
                    foreach ($sku080 in $keptHere080) { $withdrawn080 += Get-SkuMonthlyPrice $sku080 }
                    @{
                        Mdo = Test-ComplianceTokenSurvives -SkuList $poolHere080 -RemovedSku $userPremiumSku -Token 'ATP_ENTERPRISE' -SkuData $tenant.SkuData -DisabledPlans $disabledPlans080 -LicenseOffTokens $licenseOff080
                        Ca = Test-ComplianceTokenSurvives -SkuList $poolHere080 -RemovedSku $userPremiumSku -Token 'AAD_PREMIUM' -SkuData $tenant.SkuData -DisabledPlans $disabledPlans080 -LicenseOffTokens $licenseOff080
                        ModernEoa = [bool]$archiveHere080.HasModernEoa
                        # The license that keeps the archive; empty when none does.
                        ArchiveSku = [string]@($archiveHere080.ProviderSkus)[0]
                        # What 070 no longer books a year once this plan is the target.
                        Withdrawn = [decimal][math]::Round($withdrawn080 * 12, 2)
                    }
                }
                # The engine holds a booked card whose plan lacks what recent Copilot use needs, or that ends Azure Virtual Desktop access rights (Set-LoaCopilotPlanHold,
                # Set-LoaAvdRightsHold). A held move books nothing and 070 keeps its claims, so the account totals below are compared only where both plans are let through.
                $heldLater080 = {
                    param([string]$Target)
                    $endsAvdRight080 = (Test-LoaSkuCarriesAvdRight -Sku $userPremiumSku -SkuData $tenant.SkuData) -and
                        -not (Test-LoaSkuCarriesAvdRight -Sku $Target -SkuData $tenant.SkuData) -and
                        (Get-LoaAvdTenantState -Tenant $tenant).State -notin 'NotSetUp', 'NoUse'
                    (Get-LoaCopilotPlanGateForUser -Ctx $ctx -Tenant $tenant -TargetSku $Target).Blocked -or
                        ($endsAvdRight080 -and -not (Get-LoaAvdSurvivor -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSku $userPremiumSku))
                }
                $compareTotals080 = -not ((& $heldLater080 ([string]$rescueSku)) -or (& $heldLater080 $f3TargetSku))
                $rescueStays080 = & $staysWith080 ([string]$rescueSku)
                $f3Stays080 = & $staysWith080 ([string]$f3TargetSku)
                $rescueSurvivesCa = $rescueStays080.Ca
                $rescueBundlesMdo = [bool]($rescueSrcBundlesMdo -and -not $rescueStays080.Mdo)
                $rescueCaInScope  = [bool]($ctx.CaPolicies -and $ctx.CaPolicies -ne '' -and $rescueSrcBundlesCa -and -not $rescueSurvivesCa)
                # Audit finding 07: a Conditional Access policy names a role whose holders are not all known, and this account is confirmed for no policy.
                # Whether it needs the Entra ID P1 the rescue target lacks is unknown, so the move is not proposed.
                if ((Test-LoaCaScopeUnresolved -Ctx $ctx) -and [string]::IsNullOrWhiteSpace([string]$ctx.CaPolicies) -and $rescueSrcBundlesCa -and -not $rescueSurvivesCa) { return $null }
                $rescueMdoInScope = [bool]($rescueBundlesMdo -and ($ctx.MdoCoverageNonBuiltIn -or -not $mdoChecked080))
                $f3MdoInScope080 = [bool]($rescueSrcBundlesMdo -and -not $f3Stays080.Mdo -and ($ctx.MdoCoverageNonBuiltIn -or -not $mdoChecked080))
                # Derived from the amount ACTUALLY netted, never from the branch alone (256's
                # rule): an unpriced ATP_ENTERPRISE row would add nothing, and narrating a
                # precaution that moved no money is the same class of false statement.
                $mdoPrecaution080 = $rescueMdoInScope -and (-not $ctx.MdoCoverageNonBuiltIn) -and
                                    ((Get-SkuMonthlyPrice 'ATP_ENTERPRISE') -gt 0)
                # BF-102 (a), CA half: a failed Entra CA fetch empties ctx.CaPolicies for EVERY
                # user, so the CA leg skips and the note it would have produced never renders --
                # the $compAddon -gt 0 guard is exactly what makes the failure invisible. This
                # follows the ENTRA-FETCH convention and NOT the EXO one: HEDGE IN TEXT, KEEP THE
                # MONEY (200-EntraP2Downgrade states it, 260's BF-038 is the reference
                # implementation, 255:345 and 256:509 carry this verbatim sentence). A failed CA
                # fetch is a one-run hiccup on a signal re-checked every run, not a structurally
                # unverifiable premise -- routing to Savings 0 here would contradict 255/256/260.
                # Deliberately OUTSIDE the $compAddon guard: the whole point is that the netting
                # did not happen. Capitalised, like every sibling: both dashboards split prose
                # into bullets on (?<=[.!?])\s+(?=[A-Z0-9]).
                # BF-167 SCOPE PIN: the row read below stays ROW-ONLY for the same reason
                # $rescueBundleKnown does -- this is a HEDGE, not money. A disabled service plan
                # (or a co-held survivor) does not make the CA question un-askable; gating the
                # note on the entitlement would hide the fetch failure on exactly the seats
                # whose CA dependency could not be checked. Pinned by test.
                $caLoaded080 = if ($tenant -and $tenant.ContainsKey('CaDataLoaded')) { [bool]$tenant.CaDataLoaded } else { $true }
                # Audit finding 07: a scope that is unknown for this account has its own sentence (Get-LoaCaUncheckedSentence).
                $caUnknownNote080 = if ($rescueSuiteIncludes -contains 'AAD_PREMIUM') { Get-LoaCaUncheckedSentence -Ctx $ctx -CaLoaded $caLoaded080 } else { "" }
                $mdoBasisNote080 = if ($mdoPrecaution080) {
                    " Defender for Office 365 policy coverage could not be evaluated this run, so the target price includes MDO P1 as a precaution rather than on confirmed coverage."
                } else { "" }
                $mdoReviewNote080 = if ($mdoPrecaution080) {
                    " Defender for Office 365 policy coverage could not be evaluated this run, so an archive-safe target must allow for possible MDO P1 replacement until coverage is verified."
                } else { "" }
                # Unknown source bundle details cannot prove which identity/security legs
                # the replacement must preserve. Keep the existing fail-closed Review path
                # ahead of every candidate so neither E1 nor F3 can inherit a free omission.
                if (-not $rescueBundleKnown) {
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'FRONTLINE_BLOCKED'; $rec.Category = 'Frontline Right-Sizing'
                    if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ BlockReason='Bundle' } }
                    $rec.Text = "Has $currentSuiteName and only uses web/mobile apps. $archiveSizeSentence080. The licensing data available to this audit holds no bundle detail for this license edition, so any identity or security add-ons it includes could not be netted out and no savings figure is stated here."
                    $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                    return (& $finish080 $rec)
                }
                # Build each archive-safe target from explicit purchasable components. A
                # catalogue row authored at zero is known; an absent row is not a free SKU.
                $priceMap080 = if ($tenant.SkuData -and $tenant.SkuData.MonthlyPrices) { $tenant.SkuData.MonthlyPrices } else { @{} }
                $sourcePriceKnown080 = [bool]($priceMap080.ContainsKey($userPremiumSku) -and [decimal]$priceMap080[$userPremiumSku] -ge 0)
                $archiveFitsNative080 = [bool]($archiveReading080.Measured -and [decimal]$archiveReading080.Mb -lt 51200 -and
                    -not $ctx.AutoExpandingArchive)
                $eoaSku080 = 'EXCHANGEARCHIVE_ADDON'

                function Get-FrontlineCandidate080 {
                    param(
                        [string]$BaseSku,
                        [string[]]$RequiredSkus,
                        [string]$CapacityBasis,
                        [string]$Preference,
                        [hashtable]$Stays
                    )
                    $purchase = [System.Collections.Generic.List[string]]::new()
                    foreach ($sku080 in @($BaseSku) + @($RequiredSkus)) {
                        if ($sku080 -and -not $purchase.Contains($sku080)) { [void]$purchase.Add($sku080) }
                    }
                    [decimal]$monthly080 = 0
                    $known080 = $true
                    foreach ($sku080 in $purchase) {
                        if (-not $priceMap080.ContainsKey($sku080) -or [decimal]$priceMap080[$sku080] -lt 0) {
                            $known080 = $false
                        } else {
                            $monthly080 += [decimal]$priceMap080[$sku080]
                        }
                    }
                    $archiveSku080 = if ($CapacityBasis -eq 'RetainedModernEoa') { $Stays.ArchiveSku } else { $eoaSku080 }
                    $annualSaving080 = if ($known080 -and $sourcePriceKnown080) {
                        [decimal][math]::Round(($currentPrice - $monthly080) * 12, 2)
                    } else { [decimal]0 }
                    [PSCustomObject]@{
                        BaseSku = $BaseSku
                        PurchaseSkus = [string[]]$purchase.ToArray()
                        CapacityBasis = $CapacityBasis
                        Preference = $Preference
                        PriceKnown = [bool]$known080
                        Monthly = [decimal]$monthly080
                        ArchiveSku = $archiveSku080
                        AnnualSaving = $annualSaving080
                        RankSaving = if ($compareTotals080) { $annualSaving080 - $Stays.Withdrawn }
                            elseif ($archiveSku080 -ne $eoaSku080) { $annualSaving080 - [math]::Round((Get-SkuMonthlyPrice $eoaSku080) * 12, 2) }   # as if the archiving add-on were still bought
                            else { $annualSaving080 }
                    }
                }

                $rescueComplianceSkus080 = [System.Collections.Generic.List[string]]::new()
                if ($rescueCaInScope) { [void]$rescueComplianceSkus080.Add('AAD_PREMIUM') }
                if ($rescueMdoInScope) { [void]$rescueComplianceSkus080.Add('ATP_ENTERPRISE') }
                $f3ComplianceSkus080 = [System.Collections.Generic.List[string]]::new()
                if ($f3MdoInScope080) { [void]$f3ComplianceSkus080.Add('ATP_ENTERPRISE') }

                $nativeCandidate080 = $null
                if ($archiveFitsNative080) {
                    $nativeCandidate080 = Get-FrontlineCandidate080 -BaseSku $rescueSku `
                        -RequiredSkus ([string[]]$rescueComplianceSkus080.ToArray()) `
                        -CapacityBasis 'MeasuredNative50' -Preference 'Rescue' -Stays $rescueStays080
                }

                $rescueExpandedRequired080 = [System.Collections.Generic.List[string]]::new()
                if (-not $rescueStays080.ModernEoa) { [void]$rescueExpandedRequired080.Add($eoaSku080) }
                foreach ($sku080 in $rescueComplianceSkus080) { [void]$rescueExpandedRequired080.Add($sku080) }
                $expandedCandidates080 = [System.Collections.Generic.List[object]]::new()
                [void]$expandedCandidates080.Add((Get-FrontlineCandidate080 -BaseSku $rescueSku `
                    -RequiredSkus ([string[]]$rescueExpandedRequired080.ToArray()) `
                    -CapacityBasis $(if ($rescueStays080.ModernEoa) { 'RetainedModernEoa' } else { 'PurchasedModernEoa' }) `
                    -Preference 'Rescue' -Stays $rescueStays080))

                # F3 is considered separately because it already preserves Entra ID P1. It
                # therefore needs only the MDO replacement leg, but must meet its own 2 GB,
                # activation and catalogue-entitlement gates before its price can compete.
                $f3SuiteKnown080 = [bool]($rescueSuiteMap -and $rescueSuiteMap.ContainsKey($f3TargetSku) -and
                    @($rescueSuiteMap[$f3TargetSku]) -contains 'EXCHANGEDESKLESS')
                $f3Fits080 = [bool]($null -ne $ctx.MailboxSizeMB -and $null -ne $ctx.ODStorageMB -and
                    [decimal]$ctx.MailboxSizeMB -le 2048 -and [decimal]$ctx.ODStorageMB -le 2048 -and
                    $activationsVerifiable -and $winActTotal -eq 0 -and $f3SuiteKnown080)
                # Audit finding 10: F3 has no IMAP access. Where the report shows IMAP use and no other license keeps a Plan 1
                # or Plan 2 mailbox, F3 does not compete; the other candidate keeps Exchange Online Plan 1.
                $f3ImapGate080 = Get-LoaMailProtocolMoveGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userPremiumSku) -TargetSkus @($f3TargetSku)
                if ($f3Fits080 -and -not $f3ImapGate080.Blocked) {
                    $f3Required080 = [System.Collections.Generic.List[string]]::new()
                    if (-not $f3Stays080.ModernEoa) { [void]$f3Required080.Add($eoaSku080) }
                    foreach ($sku080 in $f3ComplianceSkus080) { [void]$f3Required080.Add($sku080) }
                    [void]$expandedCandidates080.Add((Get-FrontlineCandidate080 -BaseSku $f3TargetSku `
                        -RequiredSkus ([string[]]$f3Required080.ToArray()) `
                        -CapacityBasis $(if ($f3Stays080.ModernEoa) { 'RetainedModernEoa' } else { 'PurchasedModernEoa' }) `
                        -Preference 'F3' -Stays $f3Stays080))
                }

                # Preserve the native target whenever it is both fully priced and beneficial.
                # When that safe native route is unavailable or uneconomic, compare complete
                # expanded-capacity combinations. Owner decision 97: of the plans that save, the one wins that leaves the whole account the larger saving -- the
                # card's own saving less what 070 no longer books beside that plan; at an equal total the larger card saving wins, and then the rescue plan, as before.
                # Where the engine will hold one of the two moves, RankSaving keeps the order the plans had before (see $compareTotals080).
                $selected080 = $null
                if ($nativeCandidate080 -and $nativeCandidate080.PriceKnown -and $nativeCandidate080.AnnualSaving -gt 0) {
                    $selected080 = $nativeCandidate080
                } else {
                    $selected080 = @($expandedCandidates080 | Where-Object {
                        $_.PriceKnown -and $_.AnnualSaving -gt 0
                    } | Sort-Object @{ Expression = 'RankSaving'; Descending = $true }, @{ Expression = 'AnnualSaving'; Descending = $true },
                        @{ Expression = { if ($_.Preference -eq 'Rescue') { 0 } else { 1 } }; Descending = $false })[0]
                }

                if ($selected080) {
                    # Audit finding 37: asked against what the rescue buys. Held, the card claims no license.
                    $dlpGate080 = Get-LoaExchangeDlpMoveGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userPremiumSku) -TargetSkus ([string[]]@($selected080.PurchaseSkus))
                    if ($dlpGate080.Blocked) { return (& $finish080 (& $newDlpHeld080 $dlpGate080)) }
                    $targetName080 = Resolve-SkuFriendlyName $selected080.BaseSku
                    $targetPrice080 = [decimal]$selected080.Monthly
                    $targetQuota080 = if ($selected080.BaseSku -eq $f3TargetSku) {
                        Get-MailboxQuotaGB -SkuData $tenant.SkuData -Skus @($selected080.BaseSku) -DefaultGB 2
                    } else {
                        Get-MailboxQuotaGB -SkuData $tenant.SkuData -Skus @($selected080.BaseSku)
                    }
                    $monthlySaving080 = [math]::Round($currentPrice - $targetPrice080, 2)
                    $capacityText080 = if ($selected080.CapacityBasis -eq 'MeasuredNative50') {
                        "$targetName080 supports ${targetQuota080} GB mailbox + 50 GB archive, and $archiveSizeText080, which is within the under-50-GB gate"
                    } elseif ($selected080.CapacityBasis -eq 'RetainedModernEoa') {
                        "$targetName080 supports ${targetQuota080} GB mailbox and keeps archive capacity through the verified retained $(if ($selected080.ArchiveSku -eq $eoaSku080) { 'Exchange Online Archiving add-on' } else { Resolve-SkuFriendlyName $selected080.ArchiveSku }); $archiveSizeText080"
                    } else {
                        "$targetName080 supports ${targetQuota080} GB mailbox and is paired with Exchange Online Archiving for expanded archive capacity; $archiveSizeText080"
                    }
                    $compliancePurchased080 = @($selected080.PurchaseSkus | Where-Object { $_ -in @('AAD_PREMIUM','ATP_ENTERPRISE') })
                    $complianceText080 = if ($compliancePurchased080.Count -gt 0) {
                        " Required identity/security add-ons are included in the target price."
                    } else { '' }
                    if ($selected080.PurchaseSkus -contains 'ATP_ENTERPRISE') { $complianceText080 += $mdoBasisNote080 }
                    # CA collection failure remains a row-level disclosure even when the
                    # selected target includes Entra P1 or a survivor avoids a purchase.
                    $complianceText080 += $caUnknownNote080
                    $retainedEoaCostDisclosure080 = if ($selected080.CapacityBasis -eq 'RetainedModernEoa') {
                        if ($selected080.ArchiveSku -ne $eoaSku080) {
                            " The retained $(Resolve-SkuFriendlyName $selected080.ArchiveSku) includes Exchange Online Archiving, so no separate archiving add-on is needed."
                        } elseif ($priceMap080.ContainsKey($eoaSku080) -and [decimal]$priceMap080[$eoaSku080] -ge 0) {
                            " The retained Exchange Online Archiving add-on remains separately licensed at $([char]0x20AC)$(([decimal]$priceMap080[$eoaSku080]).ToString('N2', [cultureinfo]::InvariantCulture))/mo."
                        } else {
                            ' The retained Exchange Online Archiving add-on remains separately licensed; its price is unavailable.'
                        }
                    } else { '' }
                    $targetCostSentence080 = if ($selected080.CapacityBasis -eq 'RetainedModernEoa') {
                        "The replacement license purchases cost $([char]0x20AC)$($targetPrice080.ToString('N2', [cultureinfo]::InvariantCulture))/mo."
                    } else {
                        "The complete target costs $([char]0x20AC)$($targetPrice080.ToString('N2', [cultureinfo]::InvariantCulture))/mo."
                    }
                    $f3ImapNote080 = if ($selected080.BaseSku -eq $f3TargetSku) { $f3ImapGate080.Disclosure } else { '' }
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'FRONTLINE_RESCUE'; $rec.Category = 'Frontline Right-Sizing'
                    if ($f3ImapNote080) { $rec.Metadata['MailProtocolUnchecked'] = $f3ImapGate080.Reading }
                    $rec.Metadata['PlanTargetSku'] = [string]$selected080.BaseSku   # the plan itself: F3 can win over E1 or Business Basic
                    if ($ctx.CaScopeEvidence -and $rescueSrcBundlesCa -and -not $rescueSurvivesCa -and $selected080.BaseSku -ne $f3TargetSku) {
                        $rec.Metadata.CaScopeNote = (Get-LoaCaEvidenceView $ctx).General.Note
                        $rec.Metadata.CaReplacement = $selected080.PurchaseSkus -contains 'AAD_PREMIUM' -and (Get-SkuMonthlyPrice 'AAD_PREMIUM') -gt 0
                    }
                    $rec.Text = "Has $currentSuiteName ($([char]0x20AC)$($currentPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but only uses web/mobile apps. $capacityText080. $targetCostSentence080$retainedEoaCostDisclosure080$complianceText080$($dlpGate080.Note)$f3ImapNote080 A downgrade may be worth considering."
                    if ($winActTotal -gt 1) {
                        $rec.Text += " Office is activated on $winActTotal Windows/Mac devices; confirm this account's desktop Office needs before changing licences."
                    }
                    $rec.Savings = [decimal]$selected080.AnnualSaving; $rec.Confidence = 'Medium'; $rec.Tier = 2
                    if ($tenant -and $tenant['IncludeAssessmentText']) {
                        $rec.Metadata.Presentation = @{ Target=$targetName080; Monthly=$targetPrice080; Basis=$selected080.CapacityBasis }
                        if ($selected080.ArchiveSku -ne $eoaSku080) { $rec.Metadata.Presentation.ArchiveKeeper = Resolve-SkuFriendlyName $selected080.ArchiveSku }   # a compliance add-on keeps the archive
                        # Only describe coverage already confirmed by the Cloud PC gate. Drop the same one
                        # source seat, then omit redundant providers from the explanation, never from the audit.
                        if ($cpcSurvG1) {
                            $providers080 = [Collections.Generic.List[string]]::new([string[]]$survivorPool080)
                            [void]$providers080.Remove($userPremiumSku)
                            foreach ($sku080 in ($providers080 | Sort-Object)) {
                                $left080 = Get-CpcPrereqSurvivors -SkuList $providers080 -RemovedSku $sku080 -SkuData $tenant.SkuData
                                if ($left080.Intune -and $left080.Entra -and $left080.Windows) { [void]$providers080.Remove($sku080) }
                            }
                            $rec.Metadata.Presentation.CloudPcProviders = @($providers080 | Sort-Object -Unique | ForEach-Object { Resolve-SkuFriendlyName $_ })
                        }
                    }
                    if (-not ($exoDataVerified080 -or $holdAnswered080)) {
                        $rec.Text += " If no hold or retention policy applies, the price difference would be $([char]0x20AC)$($monthlySaving080.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($selected080.AnnualSaving.ToString('N2', [cultureinfo]::InvariantCulture))/yr). Hold status could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold or retention policy applies before downgrading."
                        $rec.Savings = [decimal]0; $rec.Confidence = 'Review'
                    } else {
                        $rec.Text += " Potential savings: $([char]0x20AC)$($monthlySaving080.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($selected080.AnnualSaving.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
                        $rec.Metadata.FlaggedSkus = [string[]]@($userPremiumSku)
                        $rec.Metadata.ExchangeTargetSkus = [string[]]$selected080.PurchaseSkus
                        $rec.Metadata.ArchiveCapacityBasis = [string]$selected080.CapacityBasis
                        if ($selected080.CapacityBasis -in @('PurchasedModernEoa','RetainedModernEoa')) {
                            $rec.Metadata.RequiredArchiveSkus = [string[]]@($selected080.ArchiveSku)
                        }
                    }
                    return (& $finish080 $rec)
                }

                $pricedEligible080 = @($expandedCandidates080 | Where-Object PriceKnown)
                $unpricedNames080 = @($expandedCandidates080 | Where-Object { -not $_.PriceKnown } | ForEach-Object {
                    Resolve-SkuFriendlyName $_.BaseSku
                } | Select-Object -Unique)
                $unpricedComponents080 = @($expandedCandidates080 | Where-Object { -not $_.PriceKnown } | ForEach-Object {
                    $_.PurchaseSkus | Where-Object {
                        -not $priceMap080.ContainsKey($_) -or [decimal]$priceMap080[$_] -lt 0
                    } | ForEach-Object { Resolve-SkuFriendlyName $_ }
                } | Select-Object -Unique)
                $rec = [Recommendation]::new()
                $rec.Tag = 'FRONTLINE_BLOCKED'; $rec.Category = 'Frontline Right-Sizing'
                if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ BlockReason='ArchivePrice' } }
                if (-not $sourcePriceKnown080) {
                    $rec.Text = "Has $currentSuiteName and only uses web/mobile apps. $archiveSizeSentence080, but the source license has no price in the current catalogue, so an archive-safe Frontline saving cannot be quantified. Review current pricing before acting."
                } elseif ($unpricedNames080.Count -gt 0 -and $pricedEligible080.Count -eq 0) {
                    $rec.Text = "Has $currentSuiteName and only uses web/mobile apps. $archiveSizeSentence080, but every eligible archive-safe target has an incomplete price in the current catalogue ($($unpricedNames080 -join ', ')); missing components: $($unpricedComponents080 -join ', '). No savings figure is stated; review those component prices before acting."
                } elseif (-not $f3Fits080 -and -not $archiveFitsNative080 -and $expandedCandidates080.Count -eq 1) {
                    $onlyRescueName080 = Resolve-SkuFriendlyName $rescueSku
                    $rec.Text = "Has $currentSuiteName and only uses web/mobile apps. $archiveSizeSentence080 requires an expanded archive target, while the available primary storage, activation, or catalogue evidence does not establish an eligible F3 route. An archive-safe move to $onlyRescueName080 would require Exchange Online Archiving and any required identity/security add-ons. That complete combination shows no positive saving at current pricing, so no change is proposed."
                } else {
                    $rec.Text = "Has $currentSuiteName and only uses web/mobile apps. $archiveSizeSentence080 requires an archive-safe target, but no fully priced eligible combination produces a positive saving at current catalogue prices. Review the current assignment before acting."
                }
                $rec.Text += "$mdoReviewNote080$caUnknownNote080"
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                return (& $finish080 $rec)
            }
            # No rescue path (mailbox too large) - emit BLOCKED
            $rec = [Recommendation]::new()
            $rec.Tag = 'FRONTLINE_BLOCKED'; $rec.Category = 'Frontline Right-Sizing'
            if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ BlockReason='ArchiveSize' } }
            $rec.Text = "Has $currentSuiteName and only uses web/mobile apps, with archive coverage requirements and a $mbDisp mailbox. $archiveSizeSentence080. $f3FriendlyName Exchange Kiosk caps the primary mailbox at 2 GB and includes no archive natively -- at this mailbox size, F3 is not a viable target on storage grounds alone, independent of the archive. Migrating or removing the archive would not by itself resolve the primary mailbox size gap; this account does not appear to be an F-series candidate on storage grounds."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            return (& $finish080 $rec)
        }

        # -- GUARD 2: Multi-PC gate - Office activated on 2+ Windows/Mac devices --
        # When the activations report failed to download (ActivationsData token absent)
        # the multi-PC count is unknown -- the guard cannot block, so the final rec is
        # demoted to Review/savings=0 with an explicit verify note instead. The token and
        # count were resolved above because the earlier archive branch also evaluates F3.
        # FU-12: the count itself comes from Helpers' Get-DesktopActivationCount -- the same
        # product filter and Windows + Mac sum this loop always did, now shared with 190/255
        # rather than copied a fourth time (the BF-008 drift class). The token stays a SEPARATE
        # local read: this guard hedges rather than blocks when the report is missing, and the
        # helper deliberately answers only "how many rows say activated".
        if ($winActTotal -gt 1) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'FRONTLINE_BLOCKED'; $rec.Category = 'Frontline Right-Sizing'
            if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ BlockReason='Desktop'; Activations=$winActTotal } }
            if ($coHeldAppsSku) {
                $coHeldName = Resolve-SkuFriendlyName $coHeldAppsSku
                $rec.Text = "Has $currentSuiteName and only uses web/mobile apps, but Office is activated on $winActTotal Windows/Mac devices. This account also separately holds $coHeldName, which independently entitles desktop Office regardless of a $currentSuiteName downgrade -- verify whether that entitlement still covers this account's desktop Office needs before assuming a $f3FriendlyName downgrade would deactivate Office on these devices."
            } else {
                $rec.Text = "Has $currentSuiteName and only uses web/mobile apps, but Office is activated on $winActTotal Windows/Mac devices. $f3FriendlyName does not include desktop Office apps in any form -- a downgrade would deactivate Office on all of these devices. Confirming the user no longer needs desktop Office (and retiring those activations) would open the path to F3, rather than simply reducing the device count."
            }
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $dlpGate080 = Get-LoaExchangeDlpMoveGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userPremiumSku) -TargetSkus @($f3TargetSku)
            if ($dlpGate080.Blocked) {
                $rec.Text += $dlpGate080.Note
                $rec.Metadata['RemediationIneligible'] = $true
                $rec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($userPremiumSku)
            }
            return (& $finish080 $rec)
        }

        # -- GUARD 3: a Cloud PC whose licensing prerequisites come from a suite -> recommend
        # E3 instead of F3 --
        # FU-18: the trigger was ctx.HasCpcEnterprise alone (UserContext.psm1:489, the EDITION
        # predicate Test-CpcEnterpriseSku). Windows 365 Frontline / Shared Use -- renamed
        # Windows 365 Flex in May 2026, licensing unchanged -- carries the SAME three
        # prerequisites per Learn's Flex licensing page (Windows 10/11 Enterprise, Intune,
        # Entra ID P1), so the reasoning this guard encodes applies to it identically: F3
        # technically satisfies them, but a Cloud PC user runs into F3's 2 GB caps and
        # frontline-eligibility terms, and E3 is the target that keeps both the prerequisites
        # and the headroom. ADDITIVE `-or` (the PR #189 rule): an Enterprise holder's route,
        # wording and figure are untouched, and Windows 365 BUSINESS stays out because Learn
        # states it has no licensing prerequisites at all -- routing it here would swap a
        # larger, correct saving for a smaller one. The shared Helpers predicate, never a local
        # -match: the four PR #189 consumers plus this site are lockstep-guarded.
        # $cpcPrereqSkus080 itself is computed ONCE above GUARD 1 (cubic PR #190 P1).
        if ($ctx.HasCpcEnterprise -or $cpcPrereqSkus080.Count -gt 0) {
            # BF-091: variant-aware E3 target (see $srcNoTeams080). Microsoft_365_E3_(no_Teams)
            # carries INTUNE_A + AAD_PREMIUM + ATP_ENTERPRISE, byte-identical to SPE_E3, and
            # resolves to the same canonical -- so the Cloud PC prerequisite claim below holds
            # for both, and only the price (36.43 vs 39.67) and the printed name change.
            $e3TargetSku = if ($srcNoTeams080) { 'Microsoft_365_E3_(no_Teams)' } else { 'SPE_E3' }
            $e3TargetName = Resolve-SkuFriendlyName $e3TargetSku
            $e3Price = Get-SkuMonthlyPrice $e3TargetSku
            # Price guard (R9): an unpriced target makes $e3Save the whole current suite cost.
            $e3Save = if ($e3Price -gt 0) { [math]::Round(($currentPrice - $e3Price) * 12, 2) } else { [decimal]0 }
            # FU-18: the card names the EDITION it actually found (the PR #189 naming rule) --
            # calling a Frontline/Shared Use seat "Cloud PC Enterprise" would be a licensing
            # claim the customer's own portal contradicts. An Enterprise holder (including one
            # who also holds a Frontline seat) keeps the pre-existing sentence byte for byte.
            $cpcEditionLabel080 = if ($ctx.HasCpcEnterprise) { 'Cloud PC Enterprise' } else { 'Windows 365 Frontline / Shared Use Cloud PC' }
            if ($e3Save -gt 0) {
                $cpcNamedSkus080 = if ($ctx.HasCpcEnterprise) { @($ctx.SkuList | Where-Object { Test-CpcEnterpriseSku $_ }) } else { $cpcPrereqSkus080 }
                $cpcSkuName = ($cpcNamedSkus080 | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
                $rec = [Recommendation]::new()
                $rec.Tag = 'FRONTLINE'; $rec.Category = 'Frontline Right-Sizing'
                $rec.Metadata['PlanTargetSku'] = $e3TargetSku   # this arm moves to E3, not to a Frontline plan
                if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Target=$e3TargetName; CloudPcTarget=$true } }
                # Code-review follow-up (cubic, PR #142): see FRONTLINE_RESCUE's identical note above.
                $rec.Metadata.FlaggedSkus = [string[]]@($userPremiumSku)
                # Task C9 fix wave 1 (FIX 1 re-sweep): "but E3 avoids..." was a bare
                # abbreviation with no full-name antecedent -- $currentSuiteName above names
                # the CURRENT suite (which this scenario also pipelines as E5/SPB, not
                # necessarily E3), so it does not introduce the upgrade TARGET. "M365 E3"
                # one clause later was the first real identification. Minimal fix: reuse the
                # same "M365 E3" wording already established at its next mention.
                # Final whole-branch review FIX 3: "F3 technically meets ... prerequisites"
                # was also a bare abbreviation -- and materially ambiguous, since the claim
                # (Windows Enterprise + Intune + Entra ID P1 included) is true only for
                # Microsoft 365 F3 (SPE_F1, $f3FriendlyName above), not Office 365 F3
                # (DESKLESSPACK, which bundles none of the three). The second "F3" mention
                # (in "avoids F3's 2 GB storage caps") stays bare -- the full name is now
                # established earlier in this same card.
                # PR S4 (assessment-text plan, Task 4): the middle sentence was 56 rendered
                # words -- the Cloud PC licence, the F3 prerequisite claim and the E3
                # comparison all in one bullet. Split at the licence, and the parenthetical
                # re-listing "Windows Enterprise, Intune, and Entra ID P1" dropped: the same
                # sentence already says F3 "technically meets Windows 365's licensing
                # prerequisites", and naming them a second time adds nothing the reader acts
                # on. The prerequisite CLAIM, the Cloud PC licence name, the F3-vs-E3 trade
                # and the money sentence are all unchanged.
                $rec.Text = "Has $currentSuiteName ($([char]0x20AC)$($currentPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but only uses web/mobile apps. User also has a $cpcEditionLabel080 license ($cpcSkuName). $f3FriendlyName technically meets Windows 365's licensing prerequisites, but $e3TargetName avoids F3's 2 GB storage caps and frontline-eligibility terms that a Cloud PC user would likely exceed. $e3TargetName ($([char]0x20AC)$($e3Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) may be a better fit. Potential savings: $([char]0x20AC)$([math]::Round($currentPrice - $e3Price, 2).ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($e3Save.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
                $rec.Savings = $e3Save; $rec.Confidence = 'Medium'; $rec.Tier = 2
                if (-not ($exoDataVerified080 -or $holdAnswered080)) {
                    $rec.Text += " Hold status could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold or retention policy applies before downgrading."
                    $rec.Savings = [decimal]0; $rec.Confidence = 'Review'
                }
                return (& $finish080 $rec)
            }
            # Post-review fix (batch C independent review, MEDIUM): an UNPRICED variant
            # target must not silently drop the finding -- every sibling price guard in
            # this batch emits a Review/0 card naming the product instead (R9, and the
            # standard branch's own comment below: "never a silent drop"). A PRICED but
            # non-positive delta still returns null, matching 081's inversion convention.
            if ($e3Price -le 0) {
                $rec = [Recommendation]::new()
                $rec.Tag = 'FRONTLINE_BLOCKED'; $rec.Category = 'Frontline Right-Sizing'
                if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ BlockReason='CloudPrice' } }
                $rec.Metadata.FlaggedSkus = [string[]]@($userPremiumSku)
                $rec.Text = "Has $currentSuiteName ($([char]0x20AC)$($currentPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but only uses web/mobile apps, and also holds a $cpcEditionLabel080 license -- the right-sized alternative for a Cloud PC user is $e3TargetName, which has no price in the current catalogue, so the saving from a move could not be quantified. Review once current pricing for that edition is confirmed."
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                return (& $finish080 $rec)
            }
            # A priced, non-positive delta means the held suite IS the E3 target (or cheaper).
            # For an ENTERPRISE Cloud PC holder the pre-existing silence stands: the standard
            # path's F-series targets are absent from Windows 365 Enterprise's qualifying
            # terms, so falling through would offer a swap that breaks the Cloud PC. For a
            # prereq-only (Frontline / Shared Use) holder the same fall-through is SAFE and
            # owed (Fable residuals review MEDIUM): Microsoft 365 F3 is ON Learn's Flex
            # qualifying list, so the standard F3 finding this guard previously deleted for
            # that seat is a real, licensing-clean saving. The F1 selection below is guarded
            # separately -- F1 is NOT on the Flex list.
            if ($ctx.HasCpcEnterprise) { return $null }
        }

        # -- GUARD 4: Storage gate - F3 has 2 GB mailbox/OneDrive limits --
        if (($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 2048) -or
            ($null -ne $ctx.ODStorageMB -and $ctx.ODStorageMB -gt 2048)) {
            return $null  # Storage too large for F3 Kiosk limits
        }

        # -- Storage-unmeasured hedge (BF-004; OneDrive half added per cubic review): GUARD 4
        # above only blocks when a size IS known and over the 2 GB kiosk ceiling -- a
        # genuinely unmeasured mailbox OR OneDrive size silently passes it and would
        # otherwise book a confident standard-branch recommendation without the 2 GB
        # ceiling ever having been fully checked.
        if ($sizeUnmeasured080 -or $odUnmeasured080) {
            $unmeasuredParts = [System.Collections.Generic.List[string]]::new()
            if ($sizeUnmeasured080) { [void]$unmeasuredParts.Add('primary mailbox size') }
            if ($odUnmeasured080) { [void]$unmeasuredParts.Add('OneDrive size') }
            $rec = [Recommendation]::new()
            $rec.Tag = 'FRONTLINE_BLOCKED'; $rec.Category = 'Frontline Right-Sizing'
            if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ BlockReason='Storage' } }
            $rec.Text = "Has $currentSuiteName ($([char]0x20AC)$($currentPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) and only uses web/mobile apps, but $($unmeasuredParts -join ' and ') could not be measured this run -- the 2 GB Frontline kiosk ceiling cannot be verified. Confirm before considering any change."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $rec.Metadata.FlaggedSkus = [string[]]@($userPremiumSku)
            return (& $finish080 $rec)
        }

        # -- Standard F3/F1 recommendation --
        # BF-108: both target SKUs follow the source's Teams position ($f3TargetSku /
        # $f1TargetSku, resolved once above), and the customer-facing name comes from
        # Resolve-SkuFriendlyName rather than a bare literal (R10). That also retires the
        # "M365 F3" / "M365 F1" short forms this branch alone used, which disagreed with
        # $f3FriendlyName ("Microsoft 365 F3") in the sibling guards of the same file.
        $targetSku = $f3TargetSku
        $targetPrice = Get-SkuMonthlyPrice $targetSku
        # Check if F1 suffices (no mailbox, no OneDrive needed)
        $isF1Target = $false
        # BF-063: EmailRead joins the zero-email test. EmailTotal is Send + Receive only
        # (UserContext.psm1:178) and EmailRead is a separate field (:177), so a mailbox somebody
        # is demonstrably OPENING passed this gate as "no mailbox needed" -- and the F1 target is
        # calendar-only, i.e. acting on the card takes the mailbox away from a person reading it.
        # Unlike 265 (whose only target is F1, so it returns null outright), a read here simply
        # falls back to F3, which does carry a mailbox.
        # FU-18 (Fable residuals review): a Frontline / Shared Use Cloud PC holder reaching
        # this path (the GUARD-3 same-suite fall-through) must never be offered F1 --
        # Microsoft 365 F1 is ABSENT from Learn's Flex qualifying-licence list, so the swap
        # would break the Cloud PC; F3 IS on the list, so the F3 fallback is the safe target.
        # Audit-log PR 2 (spec 6.3, owner decision D2, 2026-10-22): a Power Apps launch or a flow authoring event
        # the Purview audit log CONFIRMS is evidence of the same kind as a mail read -- the account is a person
        # using something the F1 target does not carry (F1 has no Power Apps or Power Automate rights) -- so the
        # card falls back to F3 and keeps booking the F3 saving, which that use does not contradict. Every F3
        # edition carries both: Microsoft Learn's licensing service-plan reference (read 2026-10-22) lists
        # POWERAPPS_O365_S1 and FLOW_O365_S1, "Power Apps / Power Automate for Office 365 F3", in Office 365 F3,
        # Office 365 F3 EEA (no Teams), Microsoft 365 F3 and Microsoft 365 F3 EEA (no Teams). The catalogue's
        # suiteIncludes rows hold no Power Apps token for any F-series licence, so this reads no row: the fact lives
        # in this comment. The F3 target, its no-Teams variant, its price and every safeguard below are the ones
        # this branch already resolves ($f3TargetSku above) and nothing in them changes; those F3 rights are not
        # proof that every observed app or flow needs no premium entitlement, and the card says nothing of the kind.
        # Of the Power Platform log, only a POSITIVE falls back: an unread log and an observed or a measured zero keep F1, and the F1 note
        # below states what the log showed -- unless a confirmed agent AUTHORING event keeps the seat off F1 as well, whatever the Power Platform
        # log says (the block asked below, PR 3 D1). The state is asked once (Helpers' Get-PowerPlatformUseClause, the Power Platform state helper)
        # and serves both the gate and that note; the gate also reads the authoring block.
        $ppUse080 = Get-PowerPlatformUseClause -Ctx $ctx -Tenant $tenant -Families @('powerapps', 'flow')
        # Audit-log PR 3 (plan decision D1, owner-approved 2026-10-24): a CONFIRMED agent AUTHORING event keeps the seat off F1 while the source's Copilot Studio for Teams plan is live, and
        # the card falls back to the F3 target exactly as it does for a launch above (the same $f3TargetSku, price guard and safeguards; the F3 arms carry no new sentence). Copilot Studio
        # for Teams is the service plan Power Virtual Agents for Office 365. What Microsoft Learn publishes (read 2026-10-24): the licensing service plan reference lists it on the Office 365 E3,
        # Microsoft 365 E3 and Microsoft 365 E3 (no Teams) rows (POWER_VIRTUAL_AGENTS_O365_P2) and on the Office 365 F3, Microsoft 365 F3 and Microsoft 365 F3 EEA (no Teams) rows (POWER_VIRTUAL_AGENTS_O365_F1);
        # the enterprise-to-frontline comparison marks Copilot Studio for Teams Yes on F3 with Teams, No on F3 (no Teams) -- where the reference row and the comparison differ -- No on both F1 columns, and available
        # only by adding Teams Enterprise or Teams EEA on E3 and E5 (no Teams). The F3 arms therefore carry no sentence about it, and for every no-Teams spelling, as for every other source suite, the block stands by the
        # reader's own rule whichever page is right: it keeps the block wherever the off map does not say the plan is off for the account (an unknown never lets a saving through). An authoring record cannot show which
        # licence carried the plan, so the F1 saving is withheld, never booked on a guess. Helpers' Test-AuditLogAgentAuthoringBlocksF1 decides it in two steps, each with its own direction of doubt: no eligible, confirmed
        # authoring positive means no block (strict D1), and with one only an EXPLICIT off entry for THIS source licence's own Power Virtual Agents plan releases it -- a statement about
        # today's entitlement, not about the licence a past event used. It is asked ONCE, with the HELD source spelling ($userPremiumSku). D1b is filed, not decided: whether a co-held
        # Microsoft 365 Copilot or standalone Copilot Studio licence should release the block. Agent and Copilot CHAT never block (owner decision 2026-10-23).
        $authoringBlocks080 = Test-AuditLogAgentAuthoringBlocksF1 -Ctx $ctx -Tenant $tenant -SourceSku $userPremiumSku
        # Audit finding 10: F1 has no mailbox, and the F3 kiosk mailbox keeps POP access. A full mailbox that stays keeps it too.
        $popUsed080 = (Get-LoaMailProtocolReading -Ctx $ctx -Tenant $tenant -Protocol POP3) -eq 'Used' -and
            -not (Test-LoaFullExchangeRemains -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userPremiumSku))
        # Owner decision 2026-12-30 (register item 35): F1 gives no mailbox, so each reason card 265 holds its F1 move on (Get-LoaMailboxNeed)
        # keeps the account on the F3 target, whose kiosk mailbox stays. A full mailbox that stays on the account answers them all.
        $mailboxNeeded080 = -not $tenant -or (@((Get-LoaMailboxNeed -Ctx $ctx -Tenant $tenant).Reasons).Count -gt 0 -and
            -not (Test-LoaFullExchangeRemains -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userPremiumSku)))
        if (-not $mailboxNeeded080 -and $ctx.EmailTotal -eq 0 -and [int]$ctx.EmailRead -eq 0 -and $ctx.ODTotal -eq 0 -and $ctx.SPTotal -eq 0 -and $null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -lt 5 -and $ctx.Email -and $ctx.OneDrive -and $cpcPrereqSkus080.Count -eq 0 -and -not $popUsed080 -and $ppUse080.State -ne 'Positive' -and -not $authoringBlocks080) {
            $targetSku = $f1TargetSku
            $targetPrice = Get-SkuMonthlyPrice $targetSku
            $isF1Target = $true
        }
        $targetName = Resolve-SkuFriendlyName $targetSku
        # Price guard (R9). Without it an unpriced target computes the delta against 0 and
        # books the ENTIRE current suite cost as a saving -- the `$savings -le 0` test below
        # cannot catch that, because the figure is large and positive. A Review card naming
        # the real (unpriced) target, never a silent drop and never the with-Teams fallback:
        # pointing a Teams-unbundled customer at a Teams-bundling product is the defect this
        # whole change exists to remove. Both variant targets are priced today (8.12 / 2.27),
        # so this is defensive.
        if ($targetPrice -le 0) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'FRONTLINE_BLOCKED'; $rec.Category = 'Frontline Right-Sizing'
            if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ BlockReason='Price' } }
            $rec.Metadata.FlaggedSkus = [string[]]@($userPremiumSku)
            $rec.Text = "Has $currentSuiteName ($([char]0x20AC)$($currentPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but only uses web/mobile apps. The matching Frontline edition for this license, $targetName, has no price in the current catalogue, so the saving from a downgrade could not be quantified. Review once current pricing for that edition is confirmed."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            return (& $finish080 $rec)
        }

        # F3/F1 lack Microsoft Defender for Office 365 (Plan 1); every E3/E5-family suite and
        # Microsoft 365 Business Premium (SPB) bundles it (ATP_ENTERPRISE). If this account
        # holds that entitlement AND is in non-built-in MDO policy scope, downgrading removes
        # coverage -- net a standalone MDO P1 add-on out of the delta (mirrors the
        # FRONTLINE_RESCUE branch and 255's ENTERPRISEPACK leg, priced via the shared
        # Get-ComplianceNettingAddon helper). F3/F1 retain Entra ID P1, so no CA/P1 netting
        # here.
        #
        # cubic PR #190 P2: the gate reads the SOURCE suite's own supply, never the bare
        # EffectiveSkuSet union -- the union is true whenever ANY co-held SKU carries the
        # token, so a source that does NOT bundle MDO could be netted for a capability the
        # downgrade never removes (reachable when the co-held supplier is prior-claimed and
        # therefore excluded from the survivor pool). $stdSrcBundlesMdo080 is the rescue
        # branch's exact conjunct-(A) shape: the held row (canonical only when rowless --
        # unknown must not read as bundles-nothing, the BF-120 other half) AND, where the
        # row exists, the disabled-aware EffectiveSkuSet (an admin-disabled ATP_ENTERPRISE
        # plan grants this user nothing -- 050's BF-120 rule; the co-held-supplier
        # re-admission the intersect cannot see is resolved by the survivor conjunct below).
        $stdSuiteMap080 = if ($tenant.SkuData -and $tenant.SkuData.SuiteIncludes) { $tenant.SkuData.SuiteIncludes } else { $null }
        $stdFamily080 = if ($stdSuiteMap080) { Resolve-SkuCanonicalBase -Sku $userPremiumSku -SkuData $tenant.SkuData } else { $userPremiumSku }
        $stdHeldRow080 = [bool]($stdSuiteMap080 -and $stdSuiteMap080.ContainsKey($userPremiumSku))
        $stdSuiteIncludes080 = if ($stdHeldRow080) { @($stdSuiteMap080[$userPremiumSku]) }
                               elseif ($stdSuiteMap080 -and $stdFamily080 -ne $userPremiumSku -and $stdSuiteMap080.ContainsKey($stdFamily080)) { @($stdSuiteMap080[$stdFamily080]) }
                               else { @() }
        $stdSrcBundlesMdo080 = [bool](($stdSuiteIncludes080 -contains 'ATP_ENTERPRISE') -and
                                      ((-not $stdHeldRow080) -or ($ctx.EffectiveSkuSet -and $ctx.EffectiveSkuSet.Contains('ATP_ENTERPRISE'))))
        $mdoScopedStd080 = [bool]($ctx.MdoCoverageNonBuiltIn -and $stdSrcBundlesMdo080)
        # BF-135 (BF-102's missing twin on THIS path). ctx.MdoCoverageNonBuiltIn is
        # EXO-POLICY-sourced: when the MDO policy collection fails it reads FALSE for EVERY user
        # in the tenant, so the measured gate above silently skips the netting and this delta is
        # overstated by the whole MDO P1 replacement cost on every affected seat. That is a
        # DIFFERENT signal from Test-ExoDataVerified, which answers only whether MAILBOX data
        # loaded -- EXO can connect and the mailbox sweep populate (so the unverified-EXO zeroing
        # at the end of this branch never fires) while the policy fetch failed. The GUARD1
        # RESCUE branch above (:308-327) and 050's E1 arm (:474-536) already carry this
        # precaution; the standard F3/F1 path never got it.
        #
        # Owner decision (Bruno, 2026-08-17; 256:501-543 is the reference): net it as a
        # PRECAUTION and STATE THE BASIS -- do not route the card to Savings 0 on this signal
        # alone. Default $true keeps every existing run and fixture byte-identical (020:195's
        # back-compat gate).
        $stdMdoChecked080 = if ($tenant -and $tenant.ContainsKey('MdoCoverageChecked')) { [bool]$tenant.MdoCoverageChecked } else { $true }
        # The precaution needs the entitlement gate the measured leg gets for free from
        # EffectiveSkuSet (cubic PR #167 r1 P2 on 050's identical leg): netting the MDO P1
        # replacement answers "what does this user LOSE by moving to F3/F1", so it is owed only
        # by a SOURCE SUITE that actually bundles ATP_ENTERPRISE. EffectiveSkuSet cannot answer
        # it here: it is expanded only where the HELD spelling has its own suiteIncludes row
        # (UserContext.psm1:588-596), which is BF-135's other half, and it is a union across ALL
        # held SKUs, so a co-held standalone MDO would credit a source suite that never bundled
        # one. The held leg therefore reads EffectiveSkuSet (which the held row feeds, minus
        # per-user disabled plans), with the canonical family's RAW row as fallback only when
        # the held spelling has no row -- recomputed here because the RESCUE branch always
        # returns before this point and its variables never reach this code. Held-before-
        # canonical is load-bearing per PR #153 rule (d): spellings sharing a canonical base do
        # NOT share its capabilities (M365EDU_A3_* alias to SPE_E3 while carrying AAD_PREMIUM
        # WITHOUT ATP_ENTERPRISE).
        #
        # An UNKNOWN bundle (neither spelling has a row) yields an empty list and therefore
        # "does not bundle", which nets NOTHING -- 050's BF-102 precautionary-MDO convention
        # (its "only owed by a user who HAS MDO today" rule) verbatim, and the
        # safe direction here for the opposite reason to the $rescueBundleKnown residual above:
        # netting SHRINKS the figure, so a suite whose components cannot be established has no
        # established MDO to replace, and subtracting a replacement cost for an entitlement the
        # account may never have held would UNDERSTATE the saving for every such holder on every
        # run where the policy fetch fails.
        # FU-13: conjunct (B), the survivor -- the third variable the GUARD-1 rescue branch and
        # 260 already read, which this path was left without. Netting the MDO P1 replacement
        # answers "what does this seat LOSE by moving to F3/F1", and a seat that draws Defender
        # for Office 365 from a co-held licence loses nothing: the replacement was never owed and
        # subtracting it UNDERSTATES the saving by the whole MDO P1 price. Helpers'
        # Test-ComplianceTokenSurvives fails CLOSED to "no survivor" (keep netting, understate),
        # so an unknown co-held SKU can never invent a saving, and it treats an admin-disabled
        # plan as supplied by nobody.
        #
        # A licence a prior card already books for REMOVAL cannot be a survivor (the PR #188
        # DO-NOT-SHIP class): 070-DuplicateDetection runs first and books a standalone
        # ATP_ENTERPRISE at full cost as redundant-with-suite, and releasing this netting on the
        # strength of that same licence would leave the seat on F3 with no Defender for Office
        # 365 at all while the policy scope still applies -- with OutputWriter summing both
        # Tier-2 recs on the one row. ASSIGN then filter -- piping Get-PriorClaimedSkus nests the
        # leading-comma array (PR #165 contract).
        # THE EXCEPTION (register item 74): a licence 070 put forward only because of the suite that
        # moves, and that stays with the new plan, IS a survivor ($keptStd080). 070's claim on it is
        # withdrawn when this card books, so its removal and this release are never both counted.
        # PRECISION NOTE: the claimed set is savings-aware but STAMP-wide -- a downgrade
        # producer's stamp (whose target may retain the token) also lands here. The stamp alone can
        # only flip survives true->false, i.e. keep a netting (understate). Only $keptStd080 turns it
        # back.
        $stdDisabledPlans080 = if ($tenant -and $tenant.ContainsKey('UserDisabledPlansMap') -and $tenant.UserDisabledPlansMap -and
                                   $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) { $tenant.UserDisabledPlansMap[$ctx.UPN] } else { $null }
        $stdClaimedSkus080 = Get-PriorClaimedSkus -PriorResults $priorResults
        $keptStd080 = & $keptFor080 ([string]$targetSku) @{}   # register item 74: what stays with the Frontline plan
        $stdSurvivorPool080 = @($ctx.SkuList | Where-Object { $_ -notin $stdClaimedSkus080 -or $_ -in $keptStd080 })
        # 2026-10-03: per licence where the inventory says which licence has a plan off, as the
        # rescue branch reads it.
        $stdLicenseOff080 = Get-LoaUserLicenseOffEntry -Ctx $ctx -Tenant $tenant
        $stdSurvivesMdo080 = Test-ComplianceTokenSurvives -SkuList $stdSurvivorPool080 -RemovedSku $userPremiumSku -Token 'ATP_ENTERPRISE' -SkuData $tenant.SkuData -DisabledPlans $stdDisabledPlans080 -LicenseOffTokens $stdLicenseOff080
        # Both legs now read the same three variables so they cannot disagree with each other:
        #   $addX = $inXScope -and $srcBundlesX -and -not $survivesX
        $mdoInScope = [bool]($mdoScopedStd080 -and -not $stdSurvivesMdo080)
        $stdMdoPrecaution080 = ((-not $stdMdoChecked080) -and $stdSrcBundlesMdo080 -and -not $stdSurvivesMdo080)
        # When a co-held licence is what released the netting, SAY SO (260's BF-162 rule): the
        # card would otherwise simply fall silent about Defender for Office 365 while quoting the
        # full delta, and a reader who knows F3 carries no MDO P1 cannot tell a considered
        # release from a forgotten one. Gated on the survivor actually being the deciding term --
        # scope (or the unmeasured basis that stands in for it), source grants it, and something
        # else supplies it afterwards. Capitalised: both dashboards split prose into bullets on
        # (?<=[.!?])\s+(?=[A-Z0-9]).
        $stdSurvivorNote080 = if (($mdoScopedStd080 -or -not $stdMdoChecked080) -and $stdSrcBundlesMdo080 -and $stdSurvivesMdo080) {
            " Another license on this account already provides Defender for Office 365 (MDO P1), so that protection is not lost by this downgrade."
        } else { "" }
        # Both figures are kept: the MEASURED one decides the prose that claims observed policy
        # scope, and the difference between them is the amount the precaution actually moved.
        $mdoAddonMeasured080 = (Get-ComplianceNettingAddon -AddCaLeg $false -AddMdoLeg $mdoInScope).MonthlyAddon
        $mdoAddon = (Get-ComplianceNettingAddon -AddCaLeg $false -AddMdoLeg ($mdoInScope -or $stdMdoPrecaution080)).MonthlyAddon
        # Derived from the amount ACTUALLY netted, never from the branch alone (256's rule, and
        # 050's BF-102 narration rule -- "Derived from the amount ACTUALLY netted" -- verbatim):
        # an unpriced ATP_ENTERPRISE row moves no money, and narrating a
        # precaution that changed no figure is the same class of false statement. Capitalised --
        # both dashboards split prose into bullets on (?<=[.!?])\s+(?=[A-Z0-9]).
        $mdoPrecautionAmount080 = $mdoAddon - $mdoAddonMeasured080
        $mdoPrecautionNote080 = if ($mdoPrecautionAmount080 -gt 0) {
            " Defender for Office 365 policy coverage could not be evaluated this run, so the MDO P1 replacement cost ($([char]0x20AC)$($mdoPrecautionAmount080.ToString('N2', [cultureinfo]::InvariantCulture))/mo) has been netted out as a precaution rather than on confirmed coverage."
        } else { "" }

        $savings = [math]::Round(($currentPrice - $targetPrice - $mdoAddon) * 12, 2)
        if ($savings -le 0) {
            # A bare `return $null` here would DELETE the finding on unmeasured data whenever the
            # PRECAUTION is what pushed the delta non-positive -- the exact outcome the precaution
            # exists to avoid, and the worse of the two failure modes (the reader never learns a
            # downgrade was in range). A measured card would still be a real finding, so state it
            # as a review instead, matching the price-guard BLOCKED card's idiom above.
            # STRUCTURALLY UNREACHABLE on today's price list: the cheapest MDO-bundling priced
            # premium suite this scenario can select (the no-Teams Business Premium spellings,
            # 16.28) clears the F3 target (SPE_F1, 9.09) by far more than MDO
            # P1 (1.73), so nothing lands in the (target, target + MDO P1] band. It is a guard for
            # a price list that has not shipped yet, pinned by a synthetic-catalogue test for the
            # same reason $rescueBundleKnown is (:300-305).
            # A delta that was already non-positive WITHOUT the precaution keeps the pre-existing
            # silence: nothing was taken away, there was never a saving to report.
            $savingsWithoutPrecaution080 = [math]::Round(($currentPrice - $targetPrice - $mdoAddonMeasured080) * 12, 2)
            if ($mdoPrecautionAmount080 -gt 0 -and $savingsWithoutPrecaution080 -gt 0) {
                $rec = [Recommendation]::new()
                $rec.Tag = 'FRONTLINE_BLOCKED'; $rec.Category = 'Frontline Right-Sizing'
                if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ BlockReason='Protection' } }
                # Same producer-stamp contract as every other exit from this scenario (cubic,
                # PR #142): downstream same-seat defers need to know WHICH suite this is about.
                $rec.Metadata.FlaggedSkus = [string[]]@($userPremiumSku)
                $rec.Text = "Has $currentSuiteName ($([char]0x20AC)$($currentPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but only uses web/mobile apps. A downgrade to $targetName ($([char]0x20AC)$($targetPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) would leave no saving once the Defender for Office 365 (MDO P1) replacement cost ($([char]0x20AC)$($mdoPrecautionAmount080.ToString('N2', [cultureinfo]::InvariantCulture))/mo) is allowed for. Defender for Office 365 policy coverage could not be evaluated this run, so that cost has been assumed as a precaution rather than confirmed. Review whether this account is genuinely in Defender for Office 365 policy scope -- if it is not, the downgrade would be worth about $([char]0x20AC)$($savingsWithoutPrecaution080.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                return (& $finish080 $rec)
            }
            return $null
        }

        # Build notes.
        #
        # PR S6 (assessment-text plan, Task 7, filed item (g) from PR S4's review). These were
        # ALL joined with '; ' into ONE " Note: ...." string -- the largest single sentence in
        # the family (88 rendered words on the shape S4 measured), and invisible to the word
        # budget because callouts are exempt by design. Two changes, both text-only:
        #
        #  (a) SPLIT. Every note is now its own sentence. The warnings keep callout styling by
        #      carrying their OWN token (the S1 join rule: formatRecBody classifies each split
        #      sentence individually, so a shared leading "Note:" only ever styles the first).
        #  (b) DEMOTE the non-warnings. A mailbox/OneDrive measurement and a statement of what
        #      the TARGET plan includes are evidence, not caveats -- the plan's card anatomy
        #      puts them in the body, and its own must-survive list treats "F-series rights the
        #      target strips" as body content. They render as plain bullets ($bodyNotes080).
        #
        # Note CONTENT is unchanged apart from sentence-casing the fragments that used to sit
        # mid-list; the pinned substrings ('Software Assurance benefits', 'has been netted out
        # of the savings figure', the F1 rights wording) are all byte-identical.
        $bodyNotes080 = [System.Collections.Generic.List[string]]::new()
        $notes = [System.Collections.Generic.List[string]]::new()
        if ($isF1Target) {
            # Audit-log PR 2 (spec 6.3): the second sentence is the Power Platform caution, and it is THREE-state, read from the
            # same clause that chose the target above ($ppUse080).
            #   Unread        the log cannot speak (no loaded collection, a family not confirmed or never observed, an unreadable
            #                 count): TODAY'S sentence, byte for byte. The Positive state cannot get here (it took the F3 target).
            #   ObservedZero  the log shows no launch and no flow authoring, but its coverage was not established (no coverage
            #                 statement, or an incomplete read): the F1 rights fact stands alone and the absence is a sentence of its
            #                 own, with its limit and the manual check kept.
            #   MeasuredZero  the same with the coverage established: the absence is stated plainly and the verification is NARROWED
            #                 to what this collector does not read (flow runs and model-driven app use), never dropped. Scoped to the
            #                 Power Platform: the mailbox, OneDrive, SharePoint and web-app sentences before it stand, because this
            #                 collector does not read those workloads.
            # Two sentences, not one: the evidence spike (E1) measured one reaching 45 words on a partial window, over the 40-word bar.
            $ppAbsence080 = ''
            if ($ppUse080.State -in @('ObservedZero', 'MeasuredZero')) { $ppAbsence080 = $ppUse080.Absence.Substring(0, 1).ToUpperInvariant() + $ppUse080.Absence.Substring(1) }
            $ppF1Rights080 = switch ($ppUse080.State) {
                'ObservedZero' { "F1 also has NO Power Apps/Automate rights. $ppAbsence080, but it may not cover every environment, so verify Power Platform use manually" }
                'MeasuredZero' { "F1 also has NO Power Apps/Automate rights. $ppAbsence080, so of the Power Platform checks only flow runs and model-driven app use remain to verify manually" }
                default { 'F1 also has NO Power Apps/Automate rights (Power Platform usage is invisible to activity reports -- verify manually)' }
            }
            $bodyNotes080.Add("F1 has NO mailbox rights (Exchange Kiosk only for calendar in Teams), OneDrive limited to 2 GB (Kiosk), SharePoint is READ-ONLY (no content creation or editing), and Office web apps are VIEW-ONLY (no document editing). $ppF1Rights080")
        } else {
            if ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 0) {
                $bodyNotes080.Add("Mailbox $($ctx.MailboxSizeMB) MB (F3 Kiosk 2 GB limit: $(if ($ctx.MailboxSizeMB -le 2048) {'OK'} else {'OVER'}))")
            }
            if ($null -ne $ctx.ODStorageMB -and $ctx.ODStorageMB -gt 0) {
                $bodyNotes080.Add("OneDrive $($ctx.ODStorageMB) MB (F3 2 GB limit: $(if ($ctx.ODStorageMB -le 2048) {'OK'} else {'OVER'}))")
            }
        }
        # Desktop activation note
        if ($winActTotal -gt 0 -and -not $isF1Target) {
            if ($coHeldAppsSku) {
                # Activation count is already stated in the main rec.Text sentence below --
                # do not restate it here, just add the co-held-entitlement caveat.
                $notes.Add("NOTE: this account also separately holds $(Resolve-SkuFriendlyName $coHeldAppsSku), which independently entitles desktop Office regardless of this downgrade -- verify before assuming F3 removes it.")
            } else {
                # RENDERED-CORRECT FORM -- ONE sentence, joined by a subordinator (fix round 2).
                # Two independent clauses cannot be joined here in ANY of the obvious ways:
                #   ' -- '  -> cleanBody rewrites it to ', ' = a comma splice;
                #   '. '    -> formatRecBody splits on the boundary and then PARTITIONS, so the
                #             CAUTION half becomes a callout (rendered LAST) while the
                #             consequence is stranded as a plain bullet ABOVE its own premise
                #             -- the documented "an internal boundary strands the rest as a
                #             plain bullet" class (CLAUDE.md), verified under the real renderer.
                # A subordinator makes it one sentence, so the comma cleanBody produces is
                # CORRECT, the whole thing stays inside the callout, and the house separator is
                # preserved in the raw text. Do not split this sentence.
                $notes.Add("CAUTION: $(Get-LoaCountPhrase -Count $winActTotal -Singular 'desktop Office activation') found -- so F3 will deactivate Office on all PCs/Macs.")
            }
        }
        # Windows Enterprise caveat: F3's Windows Enterprise E3 license has the same OS
        # features and most of the same use rights as the regular E3/E5 one (it is a
        # full license for dedicated devices, not a VDI-only entitlement) -- it just
        # excludes a handful of Software Assurance benefits (verified via Microsoft
        # Learn "Windows Commercial Licensing overview": MDOP, Windows LTSC Enterprise,
        # Windows Autopatch).
        # CAND-1 (adopted with BF-108): the membership test was applied to the RAW held
        # partnumber, so this caveat was silently omitted for every no-Teams / HUB M365 E3/E5
        # spelling -- the exact population this change now retargets. Held-OR-canonical so the
        # test can only ever ADD holders (PR #153's R1), while the O365 family (ENTERPRISEPACK
        # canonical) and Business Premium (SPB) stay correctly excluded: neither bundles
        # Windows Enterprise, so the caveat's comparison would be meaningless for them.
        # DEVELOPERPACK_E5 is excluded explicitly even though it aliases to SPE_E5 -- its own
        # product name is "Microsoft 365 E5 Developer (without Windows and Audio
        # Conferencing)", so claiming a Windows Enterprise comparison for it would be false.
        $srcCanon080 = Resolve-SkuCanonicalBase -Sku $userPremiumSku -SkuData $tenant.SkuData
        $srcIsM365E3E5 = ($userPremiumSku -notmatch '(?i)developerpack') -and
                         (($userPremiumSku -match '^(SPE_E[35]|MICROSOFT365_E[35])') -or
                          ($srcCanon080 -match '^(SPE_E[35]|MICROSOFT365_E[35])'))
        if (-not $isF1Target -and $srcIsM365E3E5) {
            $bodyNotes080.Add("Windows: F3 includes a full Windows Enterprise E3 license for dedicated devices (same OS features and most use rights as E3/E5), but excludes a few Software Assurance benefits -- Microsoft Desktop Optimization Pack (MDOP), Windows LTSC Enterprise, and Windows Autopatch")
        }
        # Viva Insights limitation
        if (-not $isF1Target) {
            $bodyNotes080.Add("F3 Viva Insights limited to personal insights only (no manager/leader analytics available in E3/E5).")
        }
        # Per Microsoft Learn (NotebookLM Q11): F-series eligibility is a LEGAL prerequisite --
        # the user's primary device must either have a screen <10.9 inches (mobile/tablet) OR
        # be shared across shifts. We have no telemetry for screen size or device sharing, so
        # we surface this as a verify-before-acting note rather than a programmatic block.
        $notes.Add("CAUTION: F-series eligibility requires the user's primary device to have a screen under 10.9 inches OR be shared across shifts (Microsoft licensing terms) -- verify before downgrading.")
        # DLP compliance warning: E5-exclusive workloads (Teams Chat, Endpoint DLP) need E5
        if ($tenant.ContainsKey('ComplianceData') -and $tenant.ComplianceData.Loaded -and $tenant.ComplianceData.DlpHasE5Any) {
            $e5Wl = if ($tenant.ComplianceData.DlpE5ScopedWorkloads) { $tenant.ComplianceData.DlpE5ScopedWorkloads } else { "Teams Chat/Endpoint DLP" }
            $notes.Add("NOTE: tenant has DLP policies targeting E5-exclusive workloads ($e5Wl) -- if this user is in scope, downgrading below E5 would remove DLP coverage for these workloads.")
        }
        if (-not $activationsVerifiable) {
            $notes.Add("NOTE: the Office activations report was unavailable for this run -- the multi-device activation check could not be performed; verify the user's activation count before any change.")
        }
        # BF-135: gated on the MEASURED figure, not the combined one. "This user appears to be in
        # MDO scope" is a claim about OBSERVED policy coverage, and a precautionary netting has
        # none behind it -- asserting one from unmeasured data is the false-confirmation class
        # Get-MdoDependencyFinding bans. Since the round-4 residuals PR the gate is also
        # NETTING-keyed by design: $mdoAddonMeasured080 derives from $mdoInScope, which now
        # carries `-and -not $stdSurvivesMdo080` -- when a surviving provider kills the netting,
        # this note correctly disappears and $stdSurvivorNote080 renders instead (scope facts
        # on scope, money claims on the netting variables). The precautionary netting discloses
        # itself in $mdoPrecautionNote080, so the amount is still stated exactly once either way.
        if ($mdoAddonMeasured080 -gt 0) {
            # PR S6: 42 rendered words as one sentence -- split into the SCOPE fact and the
            # MONEY fact. 'has been netted out of the savings figure' is pinned at six sites
            # and is byte-identical here.
            $bodyNotes080.Add("$targetName does not include Defender for Office 365 (MDO P1) and this user appears to be in MDO scope.")
            $bodyNotes080.Add("A standalone MDO P1 add-on ($([char]0x20AC)$($mdoAddonMeasured080.ToString('N2', [cultureinfo]::InvariantCulture))/mo) has been netted out of the savings figure -- review whether the coverage is still required.")
        }
        # Each entry is already a complete, period-terminated sentence (see the block note
        # above), so they are joined with a SPACE -- never '; ', which cleanBody rewrites to a
        # comma and which is exactly what merged all of them into one bullet before.
        $bodyNoteStr080 = if ($bodyNotes080.Count -gt 0) { ' ' + (($bodyNotes080 | ForEach-Object { if ($_.EndsWith('.')) { $_ } else { "$_." } }) -join ' ') } else { "" }
        $noteStr = if ($notes.Count -gt 0) { ' ' + ($notes -join ' ') } else { "" }

        # Confidence tiering based on desktop activations; unknown activation data is
        # at least as uncertain as a known single activation, so it also demotes to Review
        $confidence = 'Medium'
        if ($winActTotal -gt 0 -or -not $activationsVerifiable) {
            $confidence = 'Review'
        }

        # Audit finding 37: Frontline plans carry no Exchange DLP right (asked before either text branch is written).
        $dlpGate080 = Get-LoaExchangeDlpMoveGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userPremiumSku) -TargetSkus @($targetSku)
        if ($dlpGate080.Blocked) { return (& $finish080 (& $newDlpHeld080 $dlpGate080)) }

        # Audit finding 10: a Frontline kiosk mailbox has no IMAP access and F1 has no mailbox. Where the email app usage
        # report shows that access in use and no other license keeps an Exchange Online Plan 1 or 2 mailbox, the card keeps
        # the suite, books nothing and names no target. The archive rescue above asks the same gate before F3 may compete.
        $imapGate080 = Get-LoaMailProtocolMoveGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userPremiumSku) -TargetSkus @($targetSku)
        if ($imapGate080.Blocked) {
            $imapRec080 = [Recommendation]::new()
            $imapRec080.Tag = 'FRONTLINE_BLOCKED'; $imapRec080.Category = 'Frontline Right-Sizing'
            $imapRec080.Text = "Has $currentSuiteName and only uses web/mobile apps, which would otherwise suit a Frontline plan.$($imapGate080.Note) A move to a Frontline plan is not proposed while that access is in use."
            $imapRec080.Savings = 0; $imapRec080.Confidence = 'Review'; $imapRec080.Tier = 2
            $imapRec080.Metadata['RemediationIneligible'] = $true
            $imapRec080.Metadata['MailProtocolBlockedSkus'] = [string[]]@($userPremiumSku)
            return (& $finish080 $imapRec080)
        }

        $rec = [Recommendation]::new()
        $rec.Tag = 'FRONTLINE'; $rec.Category = 'Frontline Right-Sizing'
        # Code-review follow-up (cubic, PR #142): see FRONTLINE_RESCUE's identical note above.
        $rec.Metadata.FlaggedSkus = [string[]]@($userPremiumSku)
        $rec.Metadata['PlanTargetSku'] = $targetSku   # F3 or F1
        if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Target=$targetName } }
        if ($winActTotal -gt 0) {
            # A co-held standalone Apps SKU (issue #45) means this downgrade would NOT
            # deactivate Office -- drop the unconditional claim in that case; the notes
            # list already carries the nuanced, co-held-aware caveat.
            # LOW 3 (fix round 2): same rendered comma-splice class as the CAUTION note above
            # -- cleanBody turns ' -- ' into ', ', so "warrants investigation, F3 would
            # deactivate Office..." spliced two independent clauses one bullet away from the
            # instance just repaired. 'since' is the right subordinator here (the deactivation
            # is the REASON the downgrade warrants investigation), where the note above takes
            # 'so' (the activation is the CAUSE of the deactivation).
            $deactivationClause = if ($coHeldAppsSku) { '' } else { ' -- since F3 would deactivate Office on all PCs/Macs' }
            $rec.Text = "Has $currentSuiteName ($([char]0x20AC)$($currentPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) with no desktop Office app usage in report period, but $(Get-LoaCountPhrase -Count $winActTotal -Singular 'desktop activation') found. A downgrade to $targetName ($([char]0x20AC)$($targetPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) warrants investigation$deactivationClause.$bodyNoteStr080$noteStr"
            $rec.Savings = 0  # Don't count review items as confirmed savings
        } else {
            $rec.Text = "Has $currentSuiteName ($([char]0x20AC)$($currentPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but only uses web/mobile apps (no desktop). A downgrade to $targetName ($([char]0x20AC)$($targetPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) may be worth considering.$bodyNoteStr080$noteStr"
            # Review items (incl. unverifiable activation data) never count as confirmed savings
            $rec.Savings = if ($confidence -eq 'Review') { 0 } else { $savings }
        }
        # BF-135: appended once, after either text branch, so the stated basis travels with the
        # figure it changed. Empty string when the precaution moved no money.
        $rec.Text += "$mdoPrecautionNote080$stdSurvivorNote080$($dlpGate080.Note)$($imapGate080.Disclosure)"
        if ($imapGate080.Disclosure) { $rec.Metadata['MailProtocolUnchecked'] = $imapGate080.Reading }
        $rec.Confidence = $confidence; $rec.Tier = 2
        if ($rec.Savings -gt 0 -and -not ($exoDataVerified080 -or $holdAnswered080)) {
            $rec.Text += " Hold status could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold or retention policy applies before downgrading."
            $rec.Savings = [decimal]0; $rec.Confidence = 'Review'
        }
        # PR S6 -- the money sentence is appended LAST (extractAmount only lifts a trailing
        # money sentence; $noteStr and the hedges used to land after it, killing the chip on
        # exactly the cards with the most caveats) -- and its LABEL is decided HERE, after
        # every path that can zero Savings has run (S6 verify round, HIGH): a card that books
        # EUR 0 (activation-review, unverifiable activations, or the unverified-hold hedge
        # above) must NOT render a euro badge, so the zeroed paths use the CONDITIONAL label
        # ("Potential savings if confirmed:") whose extra words between the keyword and the
        # colon keep it out of every extractAmount pattern -- the figure stays visible in
        # prose, unbadged, exactly the plan's conditional-money exception. A booked card
        # chips via pattern 1.
        $moneyLine080 = if ($rec.Savings -gt 0) {
            " Potential savings: $([char]0x20AC)$([math]::Round($currentPrice - $targetPrice - $mdoAddon, 2).ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
        } else {
            " Potential savings if confirmed: $([char]0x20AC)$([math]::Round($currentPrice - $targetPrice - $mdoAddon, 2).ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
        }
        $rec.Text += $moneyLine080
        return (& $finish080 $rec)
    }
}
