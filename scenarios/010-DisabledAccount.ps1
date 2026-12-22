# 010-DisabledAccount.ps1 - Disabled/blocked account still licensed
# Source: M365-LOA.ps1 lines 4355-4392 (#10b)
# Detects: disabled accounts with active licenses, litigation hold scenarios,
#          disabled shared mailboxes with MDO coverage.

@{
    Tag        = 'DISABLED_ACCOUNT'
    Category   = 'Disabled Account'
    Tier       = 1
    Confidence = 'High'
    Priority   = 10
    DependsOn  = @()
    Evaluate   = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if ($ctx.IsAccountEnabled) { return $null }
        if (-not $ctx.IsLicensed) { return $null }
        # Room/Equipment mailboxes are sign-in-disabled BY DESIGN and legitimately hold
        # Teams Rooms licensing -- they are not removable dead-user spend. Defer to the
        # resource-account owner (160-RoomEquipment), mirroring the 040/050/110/155 pattern.
        if ($ctx.IsRoomOrEquipment) { return $null }

        # License friendly names are shown in the user's License column on every
        # customer-facing surface (modal, XLSX, CSV) -- don't repeat them in rec text.
        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $userAnnualCost     = $ctx.AnnualCost
        $userMonthlyCost    = $ctx.MonthlyCost

        # A valid reading belongs to this mailbox even when a later statistics request left
        # the collection stage incomplete. Zero confirms a provisioned archive.
        $archiveReading010 = Get-ArchiveSizeReading -Ctx $ctx
        $archiveProvisioned010 = ($archiveReading010.Measured -or $ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active' -or $ctx.HasCrossPremisesArchive)
        $archiveDisplay010 = ''
        if ($archiveReading010.Measured) {
            if ($archiveReading010.Mb -eq 0) { $archiveDisplay010 = '0 MB (provisioned)' }
            elseif ($archiveReading010.Mb -ge 1024) { $archiveDisplay010 = "$([math]::Round($archiveReading010.Mb / 1024, 1)) GB" }
            else { $archiveDisplay010 = "$([math]::Round($archiveReading010.Mb, 1)) MB" }
        }
        $archiveRetentionFact010 = if ($archiveReading010.Measured) { " Archive: $archiveDisplay010." } elseif ($archiveProvisioned010) { ' A provisioned archive was detected, but its used size was not measured.' } else { '' }

        # Bruno ask (2026-07-21): removal advice on a disabled account must warn when the
        # account still holds OneDrive or mailbox data. Gating idiom reused verbatim from
        # 050-NoActivity.ps1:89-97 (null-guarded, >100 MB threshold on either store, GB
        # display via [math]::Round(x/1024, 1)); OneDrive retention fact reused from
        # 155-UnlicensedData.ps1:83 (unlicensed OneDrive read-only at 60 days, archived at
        # 93 days). "IMPORTANT:" is the lead-in (not "Note:") so this text can never
        # collide with Get-HoldDisclosure's own NOTE/CAUTION keywords used elsewhere in
        # this codebase.
        $hasMbBackupData = ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 100)
        $hasOdBackupData = ($null -ne $ctx.ODStorageMB -and $ctx.ODStorageMB -gt 100)
        $dataBackupNote = ""
        $archiveHasContent010 = ($archiveReading010.Measured -and $archiveReading010.Mb -gt 0)
        if ($hasMbBackupData -or $hasOdBackupData -or $archiveHasContent010) {
            $backupParts = @()
            if ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 0) { $backupParts += "mailbox: $([math]::Round($ctx.MailboxSizeMB / 1024, 1)) GB" }
            if ($null -ne $ctx.ODStorageMB -and $ctx.ODStorageMB -gt 0) { $backupParts += "OneDrive: $([math]::Round($ctx.ODStorageMB / 1024, 1)) GB" }
            if ($archiveHasContent010) { $backupParts += "archive: $archiveDisplay010" }
            if ($backupParts.Count -gt 0) {
                $odSuffix = if ($hasOdBackupData) { "; $(Get-UnlicensedOneDriveRetentionFact)." } else { "." }
                $dataBackupNote = " IMPORTANT: this account has data ($($backupParts -join ', ')) -- back up or migrate this content before removing the license$odSuffix"
                if ($archiveReading010.Measured -and -not $archiveHasContent010) {
                    $dataBackupNote += $archiveRetentionFact010
                }
            }
        } elseif ($archiveReading010.Measured) {
            $dataBackupNote = " IMPORTANT: this account has a provisioned archive measured at $archiveDisplay010. Verify its archive entitlement before removing the license."
        }
        if ($archiveProvisioned010 -and -not $archiveReading010.Measured) {
            $dataBackupNote += ' IMPORTANT: a provisioned archive was detected, but its used size was not measured. Verify the archive contents before removing the license.'
        }
        # BF-003 review follow-up: a licence-REPLACEMENT branch (swap the current suite for a
        # standalone MDO P1 add-on) still strips the OneDrive entitlement, which starts
        # Microsoft's unlicensed-OneDrive clock -- but it does NOT endanger a sub-50 GB shared
        # mailbox, which keeps working with no licence at all. So that branch takes this
        # OneDrive-only variant rather than $dataBackupNote: warning about a mailbox that is
        # not at risk would be noise, and this file's "retain-only variants never get the
        # note" tests deliberately pin its absence there.
        $odOnlyBackupNote = if ($hasOdBackupData) {
            " IMPORTANT: this account has OneDrive data ($([math]::Round($ctx.ODStorageMB / 1024, 1)) GB) -- back up or migrate this content before removing the license; $(Get-UnlicensedOneDriveRetentionFact)."
        } else { "" }
        # INACTIVE_HOLD below deletes the account while a litigation hold is active --
        # the hold (155-UnlicensedData.ps1:83) protects the mailbox but NOT OneDrive, so
        # that branch gets this OneDrive-only variant instead of $dataBackupNote (which
        # would wrongly imply the mailbox is also at risk).
        # WHAT THE HOLD IS (audit finding 01): '' unless the evidence shows something is preserved. $holdOn010 is the
        # words the inactive-mailbox card puts after "on" / "due to": a hold other than litigation hold can cover only
        # part of the mailbox (a query-scoped case hold, item-specific retention), and the card says so.
        $holdKind010 = Get-LoaHoldKindPhrase -Ctx $ctx
        $literalHold010 = ($holdKind010 -eq 'litigation hold')
        $holdOn010 = if ($literalHold010) { $holdKind010 } else { "$holdKind010 that may preserve only part of the mailbox" }
        $odHoldBackupNote = ""
        if ($hasOdBackupData) {
            $odGB = [math]::Round($ctx.ODStorageMB / 1024, 1)
            # Only a litigation hold is the mailbox's alone. An eDiscovery or retention policy hold can name a OneDrive as a
            # location too, and only the mailbox's markers were read, so the card states neither.
            $odHoldScope010 = if ($literalHold010) { 'Litigation Hold protects the mailbox but not OneDrive' } else { 'The hold read on the mailbox does not establish whether OneDrive is covered' }
            $odHoldBackupNote = " IMPORTANT: $odHoldScope010 -- this account's OneDrive has data ($odGB GB) -- back up or migrate this content; $(Get-UnlicensedOneDriveRetentionFact)."
        }

        # Is the licence cost real? ONE reading for every card below that books the account's cost
        # (the hold, unverified-Exchange, Defender-scoped, plain shared-mailbox and standard cards)
        # and for the gate of the free card at the foot. A held licence is unpriced-PAID when the
        # price list gives it no price above zero and it is not recognised free
        # (Test-SkuRecognisedFree: an explicit 0.00 row, a trial / free sign-up part number, or a
        # product name that says Trial / Free / Viral) -- the repo's settled reading, an unpriced
        # SKU is paid, not free, bar an unpriced trial (owner ruling 2026-10-09: it counts as
        # $0 / free and cannot justify a paid claim). SummaryEngine's disabled-account split, 030's
        # and 125's zero-cost cards (Get-LoaUnpricedPaidSkus) and Get-PaidSkuStack, which builds the
        # FlaggedSkus stamp, read it the same way.
        # HasUnknownSku stood in for this and answers a different question: whether the catalogue
        # holds DATA about a licence (a price row, a suite row or a profile). A named but unpriced
        # licence (a Dynamics 365 app, the 500-seat Microsoft 365 E3 spelling) once read as free:
        # the card said "free SKU only, no financial waste". Savings, tier and confidence of the
        # paid cards are unchanged; the FlaggedSkus stamp names the paid stack, so it leaves out a
        # recognised-free trial; an unpriced-only account books 0.
        # BUILT BEFORE THE FIRST RETURN. The hold card (INACTIVE_HOLD), the unverified-Exchange card
        # (DISABLED_ACCOUNT_REVIEW) and the Defender-scoped shared-mailbox card each return before
        # the foot of the file, where the clause used to be built, so each booked the account's
        # cost with a licence that has no list price left out of it and unnamed.
        $unpricedPaid010 = @(Get-LoaUnpricedPaidSkus -SkuList $ctx.SkuList -SkuData $tenant.SkuData)
        # The clause naming them, spliced right after the card's removal or money sentence (before
        # the IMPORTANT data-backup callout, which stays last).
        #
        # A Dynamics 365 app licence that carries a price is not in $userAnnualCost either (Build-UserContext counts it aside, in
        # UnassessedAnnualCost), so the same cards say so with the same words: Get-UnassessedLicenceClause rides wherever the unpriced
        # clause does. An account that holds one is a PAID account for the two gates below -- it must never reach the free card at the
        # foot, whose "free SKU only. No financial waste" would be false of a Dynamics-only account (class rule of 2026-10-12).
        #
        # THREE CARDS OF THIS FILE CLAIM THE LICENCE INSTEAD (owner decision 2026-10-12, the second one): the standard DISABLED_ACCOUNT, the
        # DISABLED_ACCOUNT_REVIEW and the INACTIVE_HOLD rest on the account being disabled -- dead on every channel -- so a Dynamics 365
        # licence it holds is as removable as the Microsoft 365 one, and each adds its price to the figure through
        # Add-UnassessedLicenceClaim and splices the claimed sentence where it spliced the one below. The unpriced half is kept on its own
        # for them. The disabled shared-mailbox cards, the retain cards and the free-SKU card do not claim it.
        # The route's own evidence, said once for the three claiming cards: the claimed sentence ends "included in this figure because <this>".
        # A disabled account may have signed in yesterday, so it is the state of the account that is the reason, never a missing sign-in.
        $claimReason010 = 'the account is disabled'
        # -PriorResults: a card of this file that does not claim, beside an earlier assessment that books the claim, says the licence is
        # already included there (010 runs first today, so the set is empty here; passing it keeps the rule one rule).
        $unassessedClause010 = Get-UnassessedLicenceClause -Ctx $ctx -PriorResults $priorResults
        $unpricedOnlyClause010 = Get-UnpricedLicenseClause -Skus $unpricedPaid010 -NothingPriced ($userAnnualCost -le 0)
        $unpricedClause010 = $unpricedOnlyClause010 + $unassessedClause010
        # INACTIVE_HOLD says the same thing INSIDE its money sentence instead: on a qualifying
        # non-Enterprise leg that card already renders seven bullets (the lead, the grace-period
        # warning, a two-sentence source clause, how the conversion works, the advice, the money
        # line), so a sentence of its own would be an eighth against the repo's 7-sentence budget.
        # The words are the helper's own, as a parenthetical after the figure it qualifies.
        $unpricedOnlyFold010 = Get-UnpricedLicenseClause -Skus $unpricedPaid010 -NothingPriced ($userAnnualCost -le 0) -Inline
        $unassessedInline010 = Get-UnassessedLicenceClause -Ctx $ctx -Inline -PriorResults $priorResults

        # Litigation hold scenarios
        #
        # DESIGN NOTE (deliberate, not an inconsistency -- canonical explanation; 020/040/050/135
        # reference this comment rather than repeating it): whether a hold branch shows Savings=0
        # or the full annual cost depends on whether a reclaim path exists at all, not on whether
        # the account happens to be disabled or enabled.
        #   - No reclaim path, ever, while the resource persists on hold (shared mailboxes: this
        #     file's SHARED_MAILBOX_HOLD branch below, and all of 020-SharedMailbox.ps1) -- the
        #     mailbox must keep its license for as long as both the mailbox and the hold exist, and
        #     no user/account action changes that. Savings=0: no forward-looking number is even
        #     meaningful here.
        #   - A concrete reclaim path exists TODAY (this file's INACTIVE_HOLD branch below: delete
        #     the disabled account, Microsoft converts the mailbox to a no-license Inactive
        #     Mailbox) -- Savings=full annual cost, Confidence=High. This is the most confident of
        #     the three treatments, since the mechanism is documented and immediate.
        #   - No clean reclaim mechanism exists today, only once the hold lifts or the account
        #     later becomes a genuine offboarding candidate (active/enabled accounts that are
        #     merely dormant/no-activity/forwarding-only and also happen to be on hold: see
        #     040-Dormant.ps1, 050-NoActivity.ps1, 135-ForwardingMailbox.ps1) -- Savings=full
        #     annual cost (informative, forward-looking), Confidence=Review (demoted: genuinely
        #     less certain/actionable right now than the INACTIVE_HOLD case above, since deleting
        #     an active account is not on the table the way it is for a disabled one).
        # Audit finding 37: asked once for every arm below that removes the licenses. A mailbox that keeps operating,
        # or whose outcome is not established, keeps the Exchange DLP right (Get-LoaExchangeDlpRemovalGate).
        $dlpGate010 = Get-LoaRemovalGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($ctx.SkuList)
        # Plan 1 carries no Exchange DLP right, so it is not offered while the mailbox may need one.
        $holdLicence010 = if ($dlpGate010.DlpBlocked) { 'a license that supports the hold, such as Exchange Online Plan 2,' } else { 'an active Exchange Online Plan 2 (or Plan 1 + Archive add-on) license' }
        $keepArchive010 = if ($dlpGate010.DlpBlocked) { 'a license that keeps the archive, such as Exchange Online Plan 2,' } else { 'an Exchange Online Plan 2 or Plan 1 + Archiving add-on' }
        
        if ($ctx.IsLitigationHold) {
            if ($ctx.IsSharedMailbox) {
                # Shared mailboxes on hold REQUIRE a license (cannot be unlicensed or deleted)
                $rec = [Recommendation]::new()
                $rec.Tag        = 'SHARED_MAILBOX_HOLD'
                $rec.Text       = if ($holdKind010) {
                    "Shared mailbox is on $holdKind010 and requires $holdLicence010 to maintain the hold. Shared mailboxes on hold cannot be unlicensed or deleted -- doing so may result in data loss."
                } else {
                    "Shared mailbox has hold information from Exchange Online that does not establish what is preserved. Review with the records owner which holds apply, and keep the license until that is established."
                }
                $rec.Confidence = if ($holdKind010) { 'High' } else { 'Review' }
                $rec.Tier       = 3
                $rec.Savings    = 0
                if ($dlpGate010.DlpBlocked) { $rec.Text = $rec.Text.TrimEnd() + $dlpGate010.DlpNote; $rec.Metadata['RemediationIneligible'] = $true }
                $results.Add($rec)
            } elseif (-not $holdKind010) {
                # A marker was read, but nothing shows the mailbox would be preserved if the account went: an
                # exclusion from a policy, a delete-only or unrecognised entry, or no evidence at all. No deletion
                # advice and no figure. The card shares its tag with the unverified-Exchange card below, which keeps
                # its own priced basis, so it is marked: no remediation package may act on it (OutputWriter's
                # 'Remediation Ineligible Tags'). Nothing is claimed -- not the licence stack, not a Dynamics licence.
                $holdWhy010 = if ("$($ctx.HoldEvidenceState)" -eq 'Exclusion') {
                    'It records only an exclusion from an organization-wide retention policy, which is not a hold, and other organization-wide policies may still apply.'
                } else {
                    'Nothing in it could be read as preserving the mailbox.'
                }
                $odFact010 = if ($hasOdBackupData) { " OneDrive holds $([math]::Round($ctx.ODStorageMB / 1024, 1)) GB; the mailbox's hold information does not establish whether OneDrive is covered." } else { '' }
                $rec = [Recommendation]::new()
                $rec.Tag        = 'DISABLED_ACCOUNT_REVIEW'
                $rec.Text       = "Account sign-in is blocked. The hold information Exchange Online returned for this mailbox does not establish what is preserved. $holdWhy010 Review with the records owner which holds and retention policies apply before any change to the account or its license. No saving is counted until that is established.$archiveRetentionFact010$odFact010"
                $rec.Confidence = 'Review'
                $rec.Tier       = 2
                $rec.Priority   = 9999
                $rec.Savings    = 0
                $rec.Metadata['RemediationIneligible'] = $true
                $results.Add($rec)
            } else {
                # Inactive-Mailbox conversion eligibility: qualifying base SKUs include
                # Enterprise (E3/E5), Education (A3/A5), and Government (G3/G5). Business
                # Premium QUALIFIES too (EX-03/F1 ruling, BUGS/expert-answers-2026-08-29.md,
                # Learn-confirmed on two independent pages: the EXO service description
                # feature table lists In-Place/Litigation Hold as Yes for Business Premium,
                # and the EOA service description lists it among plans that already include
                # archiving) -- detected via the plan-token conjunction below, not this list.
                # Frontline (F1/F3) does NOT qualify -- 2 GB Kiosk mailbox + no native
                # Litigation Hold capability. Recommending Inactive Mailbox on F-series would
                # drive a license-removal action that destroys mailbox content after 30-day grace.
                # BF-147 -- membership is HELD-OR-CANONICAL (the PR #146/#153 alias rule).
                # The closed literal list below could only ever match the spellings named in
                # it, so a MICROSOFT365_E3 holder (Microsoft's modern partnumber) or any
                # EEA / no-Teams / HUB variant on hold read as "no qualifying subscription"
                # and got the generic verify-the-entitlement text instead of the confident
                # Inactive-Mailbox path -- while the very same product spelled SPE_E3 got it.
                # Resolve-SkuCanonicalBase brings that whole family in generically
                # (MICROSOFT365_E3 -> SPE_E3, Microsoft_365_E5_(no_Teams) -> SPE_E5,
                # O365_w/o Teams Bundle_M3 -> SPE_E3, Office_365_E3_(no_Teams) ->
                # ENTERPRISEPACK, and so on) rather than by growing the list again.
                # MICROSOFT365_E3 / MICROSOFT365_E5 are ALSO named literally: a literal
                # guarantee is never traded for a catalogue dependency (PR #164's rule), so
                # the two most common modern spellings still match on a degraded alias map.
                # OUT -- M365_E5_SUITE_COMPONENTS is the ONLY alias key resolving into this
                # set that is not a base suite at all. Learn ("Understand the Microsoft 365
                # E3 and E5 Extra Features license") describes it as an add-on assigned on
                # top of an E3/E5 Original Enterprise Agreement subscription, and its
                # service-plan list carries no Exchange plan, so it can never be the
                # subscription that entitles Inactive-Mailbox conversion. Same reasoning that
                # keeps its E3 twin (Microsoft_365_E3_Extra_Features) out of six other sites
                # in this repo -- and excluding it here is behaviour-preserving, since the
                # old literal list never matched it either.
                # DISABLED-PLAN EVIDENCE, read once for every entitlement leg below. The map is
                # in the same token vocabulary as suiteIncludes -- UserContext compares the two
                # directly (:591) -- so a plan name here is the same string a suite row carries.
                $dpMapAvailable010 = ($null -ne $tenant -and $tenant.ContainsKey('UserDisabledPlansMap') -and $null -ne $tenant.UserDisabledPlansMap)
                $dpArchive010 = if ($dpMapAvailable010 -and $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) { $tenant.UserDisabledPlansMap[$ctx.UPN] } else { $null }
                $archivePlanDisabled010 = ($null -ne $dpArchive010 -and @($dpArchive010 | Where-Object { $_ -eq 'EXCHANGE_ARCHIVE' }).Count -gt 0)
                # THE SUITE LEGS TURN ON A DIFFERENT PLAN THAN THE ADD-ON LEG DOES. Inactive
                # Mailbox needs the mailbox to be on hold, and Litigation Hold is an Exchange
                # Online PLAN 2 feature -- EXCHANGEENTERPRISE. EXCHANGE_ARCHIVE is Exchange
                # Online Archiving, which is what the Plan 1 + add-on route buys. So disabling
                # EXCHANGE_ARCHIVE on an E3 removes the archive and leaves Litigation Hold
                # intact; it is EXCHANGEENTERPRISE going dark that costs a suite holder the
                # entitlement. (CodeRabbit #225 raised this leg naming EXCHANGE_ARCHIVE; the
                # direction was right and the plan was not -- both sit in E3's row, so the
                # catalogue does not disambiguate them and the capability has to.)
                $exoP2PlanDisabled010 = ($null -ne $dpArchive010 -and @($dpArchive010 | Where-Object { $_ -eq 'EXCHANGEENTERPRISE' }).Count -gt 0)
                # ONE RULE FOR EVERY RAW-PARTNUMBER ROUTE: a held partnumber never proves the
                # plan behind it is enabled, because UserContext adds it unconditionally (:588).
                # Only a disabled-FILTERED suite token, or an available map, can establish that.
                # So every leg whose evidence is a raw SkuList entry needs both -- and a leg
                # reading a suite-derived token needs only the not-disabled half, since its
                # presence already survived the filter.
                $rawPartnumberPlanOk010 = ($dpMapAvailable010 -and -not $exoP2PlanDisabled010)
                # 2026-10-03 (PR #335 review): PER LICENCE where the inventory says which licence has
                # a plan off. The flat set reads Exchange Online (Plan 2) switched off on ONE licence
                # as off on every one, so a live standalone Plan 2 beside Office 365 E3 with its own
                # Plan 2 off read as holding no hold-capable licence -- the seat had qualified only
                # through the Plan 1 and archive tokens E3 carries through that switched-off plan,
                # which EffectiveSkuSet (built per licence) no longer keeps. The suite and standalone
                # Plan 2 legs below ask about the licence they name; without a per-licence entry the
                # flat reading stands. (The token leg, $hasExoP2Token, stays flat: every row carrying
                # Plan 2 belongs to a suite or standalone those two legs already name.)
                $licOff010 = Get-LoaUserLicenseOffEntry -Ctx $ctx -Tenant $tenant
                $p2LiveOn010 = {
                    param([string]$Sku)
                    if ($null -eq $licOff010) { return $rawPartnumberPlanOk010 }
                    return -not ($licOff010.Contains($Sku) -and @($licOff010[$Sku]) -contains 'EXCHANGEENTERPRISE')
                }
                # AND THE PLAN 1 SIDE OF THE CONJUNCTION. The archive half was gated but its
                # partner never was: a held EXCHANGESTANDARD stays in EffectiveSkuSet as a raw
                # partnumber even with Plan 1 switched off, so "Plan 1 + Archiving" could be
                # asserted with the Plan 1 disabled and only the archive enabled. Both halves of
                # a conjunction have to be measured, or the conjunction proves nothing.
                $exoP1PlanDisabled010 = ($null -ne $dpArchive010 -and @($dpArchive010 | Where-Object { $_ -eq 'EXCHANGESTANDARD' }).Count -gt 0)
                # WORDING ONLY -- this decides which product the qualifying-source sentence names,
                # and NEVER whether the card qualifies. (The separate question of giving SPB its
                # own entitlement leg is an owner decision, tracked with the catalogue-row fix.)
                $holdsBusinessPremium010 = @($ctx.SkuList | Where-Object {
                    $_ -eq 'SPB' -or (Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -eq 'SPB'
                }).Count -gt 0
                # THE FALLBACK ROLE AND THE MAP ARE ORTHOGONAL -- an earlier version of this note
                # conflated them to argue these legs should suppress only on a positive record.
                # They are the fallback for channel spellings whose suiteIncludes rows may be
                # absent, which is a CATALOGUE gap; the map is built in SkuInventory's same
                # per-user loop as SkuList itself, from the same source, with no separate stage
                # that can fail (SkuInventory.psm1:724-761). So on a live run the map is
                # effectively always present and requiring it costs the fallback nothing; the
                # absent-map case is reachable from hand-built contexts, where failing closed on
                # a High-confidence money claim is the direction to fail.
                $expensiveHoldSkus = @(
                    "SPE_E5","SPE_E3","MICROSOFT365_E3","MICROSOFT365_E5","ENTERPRISEPACK","ENTERPRISEPREMIUM",
                    "M365EDU_A3_FACULTY","M365EDU_A3_STUDENT","M365EDU_A5_FACULTY","M365EDU_A5_STUDENT",
                    "ENTERPRISEPACK_GOV","ENTERPRISEPREMIUM_GOV"
                )
                $notBaseSuiteSkus010 = @("M365_E5_SUITE_COMPONENTS")
                $hasExpensiveHoldSku = @($ctx.SkuList | Where-Object {
                    ($_ -notin $notBaseSuiteSkus010) -and (
                        ($_ -in $expensiveHoldSkus) -or
                        ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $expensiveHoldSkus)
                    ) -and (& $p2LiveOn010 $_)
                }).Count -gt 0
                # Detect F-series-only base for the "Inactive Mailbox not available" path.
                # BF-147: "SPE_F3" and "M365_F3" are NOT Microsoft partnumbers -- Microsoft 365
                # F3 is SPE_F1 and Office 365 F3 is DESKLESSPACK (Learn's
                # licensing-service-plan-reference; neither fake appears in M365SkuData.json).
                # Two of the five literals could therefore never match: DROPPED rather than
                # migrated, the 270/271 dead-literal precedent. M365_F1_COMM joins the real
                # ones (140:335's own F list already carries it), and membership is
                # held-OR-canonical so the EEA spellings finally reach this branch
                # (Microsoft_365_F3_EEA_(no_Teams) -> SPE_F1, Microsoft_365_F1_EEA_(no_Teams) /
                # M365_F1_COMM -> M365_F1, Office_365_F3_EEA_(no_Teams) -> DESKLESSPACK) --
                # they were taking the generic branch's High-confidence "conversion proceeds"
                # wording, which is exactly the advice F-series cannot support.
                $fSeriesSkus = @("SPE_F1","DESKLESSPACK","M365_F1","M365_F1_COMM")
                $hasFSeries = @($ctx.SkuList | Where-Object {
                    ($_ -in $fSeriesSkus) -or
                    ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $fSeriesSkus)
                }).Count -gt 0
                # EX-03 (spec lane A, BUGS/expert-answers-2026-08-29.md A2 + F1/F4 rulings):
                # the hold-capable entitlement is computed BEFORE the text branches so the
                # branch chain itself routes on it. The old order (partnumber legs computed
                # AFTER the text was chosen) is what left an F-series + EXO Plan 2 co-hold
                # on the F-series "not available on the current SKU" text -- the parked
                # elseif-ordering defect tracked alongside MEDIUM #97, fixed here by
                # construction.
                # cubic PR #184: the GCC/Faculty (P2) and GCC/Students/Alumni (P1) channel
                # spellings are the SAME plans under sovereign/education partnumbers -- every
                # one is a real catalogue entry (skuFriendlyNames names each as its plan).
                # Catalogue-derived LITERALS, deliberately not new alias-map entries:
                # EXCHANGEENTERPRISE is a suiteIncludes KEY, so aliasing its variants would
                # trip the BF-135 rowless-alias drift guard for no behavioural gain here.
                $hasExoP2Hold = @($ctx.SkuList | Where-Object { $_ -in @('EXCHANGEENTERPRISE', 'EXCHANGEENTERPRISE_GOV', 'EXCHANGEENTERPRISE_FACULTY') -and (& $p2LiveOn010 $_) }).Count -gt 0
                # BF-147: the archive half accepted only the token 'EXCHANGE_ARCHIVE', which
                # 210-ArchiveWaste:61-67 documents as the SERVICE-PLAN id bundled inside
                # suites -- not a partnumber, so it can never appear in SkuList and this leg
                # was dead. EXCHANGEARCHIVE_ADDON ("Exchange Online Archiving for Exchange
                # Online", Learn) is the real standalone add-on that, next to Exchange Online
                # Plan 1, gives the hold-capable archive an Inactive-Mailbox conversion needs.
                # The token is kept alongside it (inert, cannot occur) rather than removed, so
                # any caller populating SkuList from an expanded plan set still reads true.
                # DELIBERATELY NOT admitted: the legacy 'EXCHANGEARCHIVE' spelling is
                # "Exchange Online Archiving for Exchange SERVER" (210:63) -- an on-premises
                # primary mailbox is not the Plan 1 + cloud archiving combination Microsoft
                # names for Inactive Mailbox, and admitting it would suppress the Review
                # demotion on an account that has no cloud reclaim path after all.
                # THE ARCHIVE ADD-ON CAN BE HELD WITH ITS SERVICE PLAN SWITCHED OFF, and neither
                # of the two reads below can see that on its own. UserContext.psm1:588 adds each
                # HELD partnumber to EffectiveSkuSet UNCONDITIONALLY and applies the disabled-plan
                # filter only to a suite's INCLUDED tokens -- and EXCHANGEARCHIVE_ADDON has no
                # suiteIncludes row at all, so it contributes nothing but its own raw partnumber.
                # ctx.SkuList is likewise the raw assignment list. So a Plan 1 + EOA holder whose
                # EXCHANGE_ARCHIVE plan is disabled read as entitled, and this card then kept
                # Confidence High while promising a reclaim path that does not exist (CodeRabbit
                # #225, Major -- introduced by this PR's own entitlement widening).
                # THREE STATES, not two. An absent UPN inside a PRESENT map is a measured "this
                # user has nothing disabled" -- the map is built for every licensed user, so
                # suppressing on that would demote every ordinary holder. A MISSING map is
                # something else entirely: the question was never asked. The first version of
                # this gate collapsed the two and let a raw add-on partnumber establish
                # entitlement on evidence that was never collected (CodeRabbit #225) -- the
                # repo's own "unmeasured is not zero" rule, in the direction that matters, since
                # the output is a High-confidence claim that a reclaim path exists.
                # ($dpMapAvailable010 / $dpArchive010 / $archivePlanDisabled010 are read once,
                # above the suite legs, because those need the same evidence.)
                # The ADD-ON route needs positive evidence the plan is on, so it additionally
                # requires the map to exist. The suite route does not: its EXCHANGE_ARCHIVE token
                # is already disabled-filtered by UserContext, so its presence IS the evidence.
                $archiveAddonUsable010 = ($dpMapAvailable010 -and -not $archivePlanDisabled010)
                $hasExoP1ArchiveHold = (
                    @($ctx.SkuList | Where-Object { $_ -in @('EXCHANGESTANDARD', 'EXCHANGESTANDARD_GOV', 'EXCHANGESTANDARD_STUDENT', 'EXCHANGESTANDARD_ALUMNI') }).Count -gt 0 -and
                    @($ctx.SkuList | Where-Object { $_ -in @('EXCHANGE_ARCHIVE','EXCHANGEARCHIVE_ADDON') }).Count -gt 0 -and
                    $archiveAddonUsable010 -and -not $exoP1PlanDisabled010
                )
                # EX-03 / F1 (Learn-confirmed): the entitlement test ALSO runs at plan-token
                # level over ctx.EffectiveSkuSet (held partnumbers plus each held SKU's
                # ENABLED suiteIncludes tokens, UserContext.psm1:585-598):
                #   - EXCHANGEENTERPRISE token = an EXO Plan 2 service plan from any source
                #     (210-ArchiveWaste reads the same token spelling for its Plan-2 check);
                #   - EXCHANGESTANDARD + EXCHANGE_ARCHIVE together = the Plan 1 + EOA
                #     combination Microsoft names for Inactive Mailbox. Measured against the
                #     live catalogue (2026-10-01): SPB (Business Premium) and the three
                #     Business Premium (no Teams) spellings are the only rows carrying that
                #     pair without the Plan-2 token. The no-Teams rows gained EXCHANGE_ARCHIVE
                #     on 2026-10-01 (Microsoft's service plan reference lists it); before that
                #     their holders took the hedged non-qualifying branch below.
                # EffectiveSkuSet filters DISABLED service plans, so a user whose archive
                # plan is disabled correctly FAILS the conjunction (fail-closed by design).
                # (Since 2026-10-01 that includes EXCHANGE_S_ARCHIVE_ADDON, the archive plan
                # inside Business Premium and the Exchange Online archiving add-on: an explicit
                # entry in SkuInventory's plan-name map gives it the archive token, which enters
                # the set only while no other held license still provides the archive live. A
                # holder whose archive is switched off is named in the non-qualifying text.)
                # M-1 (local review): the archive half also accepts the EXCHANGEARCHIVE_ADDON
                # PARTNUMBER -- UserContext adds held partnumbers to EffectiveSkuSet
                # themselves, so a Plan-1-bearing SUITE (e.g. Business Standard, whose row
                # supplies the EXCHANGESTANDARD token) co-held with the standalone Archiving
                # add-on qualifies; without this leg that shape slipped BOTH tests (the
                # partnumber leg needs the EXCHANGESTANDARD partnumber the suite holder
                # lacks, and the add-on has no suiteIncludes row to supply EXCHANGE_ARCHIVE)
                # and the card contradicted its own P1+add-on sentence. The legacy
                # 'EXCHANGEARCHIVE' spelling stays EXCLUDED here too (Exchange SERVER
                # archiving -- see the partnumber-leg comment above). The partnumber legs
                # remain load-bearing for the GOV/STUDENT/ALUMNI channel spellings (whose
                # partnumbers differ from the plain tokens) and for null-set contexts.
                # Null-guarded: hand-built contexts can carry a null EffectiveSkuSet, and
                # ScenarioEngine swallows Evaluate exceptions -- a null deref would silently
                # delete the whole assessment.
                # EXCHANGEENTERPRISE reaches EffectiveSkuSet by TWO routes with opposite
                # evidential value, and the set cannot tell them apart -- so ask SkuList, which
                # can. As a suite-INCLUDED plan it has already survived UserContext's
                # disabled-plan filter, so its presence IS the measurement and needs no further
                # gate. As a HELD standalone partnumber it is added unconditionally (:588), so a
                # disabled Exchange plan leaves it sitting in the set saying "entitled" -- the
                # same blindness as the archive add-on, on the more expensive licence
                # (CodeRabbit #225).
                # The review's suggested fix put $dpMapAvailable010 on the whole expression.
                # That would also demote every SUITE holder on any run without the map, whose
                # token is already measured-enabled -- so the availability requirement is scoped
                # to the raw-partnumber route, exactly as it is for the add-on leg.
                # NO EXCEPTION FOR THE SUITE ROUTE EITHER, and this reverses a distinction an
                # earlier revision drew. The argument for exempting it was that a suite token has
                # already survived UserContext's disabled-plan filter, so its presence IS the
                # measurement -- true ONLY when there was a map to filter against. With the map
                # absent, UserContext adds every suite include unfiltered (:591), so the token
                # means "never checked", not "checked and enabled", and exempting it locked in
                # High confidence on unmeasured data (CodeRabbit #225).
                # The counter-argument -- that requiring a map would demote suite holders on real
                # runs -- was measured and is FALSE: SkuInventory builds the map in the same
                # per-user loop as SkuList, from the same source, with no separate stage that can
                # fail, so every live run has one and this costs nothing. It bites only
                # hand-built contexts, where failing closed on a High-confidence money claim is
                # the direction to fail.
                $hasExoP2Token    = ($rawPartnumberPlanOk010 -and $null -ne $ctx.EffectiveSkuSet -and $ctx.EffectiveSkuSet.Contains('EXCHANGEENTERPRISE'))
                # Same disabled-plan gate as $hasExoP1ArchiveHold above: this token is the RAW
                # held partnumber, which EffectiveSkuSet carries whether or not the archive plan
                # behind it is switched on. (The EXCHANGE_ARCHIVE token in the next line needs no
                # such gate -- it can only arrive as a suite-included plan, which UserContext
                # already filters against the same map.)
                $hasEoaAddonToken = ($null -ne $ctx.EffectiveSkuSet -and $ctx.EffectiveSkuSet.Contains('EXCHANGEARCHIVE_ADDON') -and $archiveAddonUsable010)
                # The suite-token half needs the map for the SAME reason the Plan 2 token does:
                # with no map every suite include was added unfiltered, so EXCHANGE_ARCHIVE here
                # means "never checked". The add-on half ($hasEoaAddonToken) already carries its
                # own map requirement, so the OR stays honest on both sides.
                $eoaTokenUsable010 = ($dpMapAvailable010 -and -not $archivePlanDisabled010)
                $hasP1EoaTokens   = ($null -ne $ctx.EffectiveSkuSet -and $ctx.EffectiveSkuSet.Contains('EXCHANGESTANDARD') -and -not $exoP1PlanDisabled010 -and (($eoaTokenUsable010 -and $ctx.EffectiveSkuSet.Contains('EXCHANGE_ARCHIVE')) -or $hasEoaAddonToken))
                $hasInactiveMailboxEntitlement = $hasExpensiveHoldSku -or $hasExoP2Hold -or $hasExoP1ArchiveHold -or $hasExoP2Token -or $hasP1EoaTokens
                $rec = [Recommendation]::new()
                $rec.Tag  = 'INACTIVE_HOLD'
                $rec.Tier = 1
                # Owner decision 2026-10-12 (the second one): this card rests on the account being disabled, so it CLAIMS a Dynamics 365
                # licence the account holds, hold-blocked as it is -- the litigation hold is on the mailbox, not on the Dynamics licence, and
                # nothing about the hold handling below changes. The figure, the claim stamp and the parenthetical that goes inside the money
                # sentence are decided here, before any of the four texts below is written. The stamp is the one the card has always carried
                # (the whole PAID stack, and only when the figure is above 0), with the licence appended by the claim.
                $rec.Savings = $userAnnualCost
                if ($rec.Savings -gt 0) { $rec.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
                $holdClaim010 = Add-UnassessedLicenceClaim -Rec $rec -Ctx $ctx -SkuData $tenant.SkuData -Inline -Reason $claimReason010
                $holdDynamics010 = if ($holdClaim010 -ne '') { $holdClaim010 } else { $unassessedInline010 }
                $holdFold010 = $unpricedOnlyFold010 + $holdDynamics010
                $holdFigure010 = $rec.Savings
                # The monthly amount the qualifying card quotes ("retains a paid license (EUR x/mo)") follows the annual figure the same card books. A card that
                # CLAIMS the Dynamics licence books the Microsoft 365 cost plus the licence's yearly price, so its monthly amount is that figure over 12 --
                # not the account's Microsoft 365 cost alone beside a total that holds more (39.67/mo beside 1,568.04/yr). With nothing claimed it is the
                # account's own MonthlyCost, byte for byte what the card always said. (A Dynamics-only account has no hold entitlement, so it takes the
                # non-qualifying text below, which quotes no monthly amount.)
                $holdMonthly010 = if ($holdClaim010 -ne '') { [math]::Round($holdFigure010 / 12, 2) } else { $userMonthlyCost }
                $holdRetains010 = if ($literalHold010) { 'all content' } else { 'the content the hold covers' }
                if ($hasInactiveMailboxEntitlement) {
                    # PR S6 (assessment-text plan, Task 7, filed item (e) from PR S3's review):
                    # the Inactive-Mailbox sentence rendered at 43 words. Split into the
                    # OPTION and HOW IT WORKS. The phrase "qualifying Enterprise / Education /
                    # Government subscription" is kept BYTE-IDENTICAL on purpose: eight tests
                    # use it as the discriminator between this branch and the non-qualifying
                    # branch below, so rewording it would silently weaken all of them.
                    # EX-03: non-suite qualifiers (SPB tokens / EXO P2 / P1+EOA -- including
                    # an F-series base CO-HOLDING one of those, the MEDIUM #97 fix) take the
                    # same confident branch but name their ACTUAL hold-capable source; the
                    # pinned Enterprise phrase renders for suite holders ONLY (negative tests
                    # pin its absence on the non-suite legs).
                    $qualSourceClause = if ($hasExpensiveHoldSku) {
                        "One alternative for organizations on a qualifying Enterprise / Education / Government subscription is to convert the mailbox to an Inactive Mailbox."
                    } elseif ($hasExoP2Hold -or $hasExoP2Token) {
                        "The account holds an Exchange Online Plan 2 entitlement, which supports Litigation Hold and Inactive Mailbox conversion. One alternative is to convert the mailbox to an Inactive Mailbox."
                    } elseif ($hasExoP1ArchiveHold -or $hasEoaAddonToken) {
                        # Partnumber co-hold, or the M-1 shape (a Plan-1-bearing suite plus
                        # the standalone add-on partnumber) -- both are the P1+EOA route,
                        # never the Business Premium wording below.
                        "The account holds Exchange Online Plan 1 plus the Exchange Online Archiving add-on, which together support Litigation Hold and Inactive Mailbox conversion. One alternative is to convert the mailbox to an Inactive Mailbox."
                    } elseif ($holdsBusinessPremium010) {
                        # NAMED ONLY WHEN ACTUALLY HELD. This branch used to say Business
                        # Premium unconditionally, on a measurement that SPB was the only
                        # catalogue row reaching it -- true until the disabled-plan guard on
                        # $hasExpensiveHoldSku above gave Enterprise suites a way to fall past
                        # it. An E3 whose Plan 2 is switched off still satisfies the Plan 1 +
                        # Archiving conjunction, lands here, and was told "Business Premium
                        # includes ..." about a product it does not hold. A guard that changes
                        # which branch a population reaches has to be checked against what that
                        # branch SAYS, not only against its Savings and Confidence -- the three
                        # tests added with the guard all passed while this rendered.
                        "Business Premium includes Exchange Online Archiving, which supports Litigation Hold and Inactive Mailbox conversion. One alternative is to convert the mailbox to an Inactive Mailbox."
                    } else {
                        # Capability, not product: the conjunction is all this branch measured,
                        # and any suite can now reach it. Naming the plans is exact for every
                        # holder; naming a product would be a guess about which one bundled them.
                        "This account's licensing includes Exchange Online Plan 1 with Exchange Online Archiving, which together support Litigation Hold and Inactive Mailbox conversion. One alternative is to convert the mailbox to an Inactive Mailbox."
                    }
                    $rec.Text = "Account is disabled but retains a paid license ($([char]0x20AC)$($holdMonthly010.ToString('N2', [cultureinfo]::InvariantCulture))/mo) due to $holdOn010. Removing the license alone is not safe -- it triggers a 30-day grace period after which mailbox content is permanently deleted. $qualSourceClause That is achieved by deleting the user account while the hold is active, and it retains $holdRetains010 for eDiscovery at no per-user cost. Review whether inactive-mailbox conversion is appropriate after confirming hold coverage and obtaining legal/records-owner approval. Annual savings if conversion proceeds: $([char]0x20AC)$($holdFigure010.ToString('N2', [cultureinfo]::InvariantCulture))$holdFold010."
                } else {
                    # EX-03: ONE non-qualifying branch for every base without a hold-capable
                    # entitlement (F-series, Business Basic/Standard, O365 E1, standalone
                    # EXO Plan 1, unknown bases). The old generic-else asserted the stale
                    # hedge "Microsoft documentation is inconsistent on Business Premium
                    # support" at Confidence High -- F1 resolved the inconsistency (Business
                    # Premium qualifies, so it now sits in Option 1's QUALIFYING list) and
                    # the whole branch carries the Review demotion below (RC1 ord 9's "no
                    # reclaim path on the current SKU" rationale applies verbatim).
                    # PR S2 shape kept: each remedy is its own "Option N:" sentence (the
                    # dashboards' splitter cannot break an "Options: (a)/(b)" run-on).
                    # The F-series lead is preserved verbatim inside the branch -- its
                    # "F1/F3 do not include Litigation Hold" sentence is the routing
                    # discriminator several BF-147/S2 tests key on.
                    $fSeriesHeld010 = if ($literalHold010) { 'Account is disabled and on litigation hold but holds an F-series license.' } else { "Account is disabled, holds an F-series license and is on $holdOn010." }
                    $nqLead = if ($hasFSeries) {
                        "$fSeriesHeld010 F1/F3 do not include Litigation Hold or the Exchange Online Archiving capability natively, so Inactive Mailbox conversion is not available on the current SKU."
                    } else {
                        "Account is disabled and on $holdOn010. No held subscription that includes Litigation Hold or Exchange Online Archiving was identified, so Inactive Mailbox conversion is not available on the current license set. Business Basic/Standard, Office 365 E1, and standalone Exchange Online Plan 1 do not include these capabilities natively."
                    }
                    # OPTION 2 IS ADVISORY, and on this card that is not a style point. Every
                    # other option label in this repo names a spend decision; this one names
                    # removing a LEGAL HOLD, where following the instruction while retention is
                    # still required can expose held content to deletion. It read "remove the
                    # hold and reclaim the license" -- a direct instruction (CodeRabbit #225).
                    # The repo's own precedent is the advisory form: 030:602 and 040:743 phrase
                    # the equivalent hold option as "review whether the retained content is still
                    # required", so 010 was the outlier on the highest-stakes card of the three.
                    # The records owner is named because the audit cannot know whether the hold
                    # is still required -- only that a licence sits behind it.
                    # EX-04 (F4 ruling): the reassignment clauses stay verify-with-reseller
                    # phrased -- the 90-day rule is Product Terms territory, not
                    # Learn-verifiable, so it is never quoted as measured fact.
                    # The termination-exception clause obeys that rule too, which it did not
                    # at first: "Single departures are covered by ..." asserted a Product Terms
                    # outcome flatly, in the same breath as a comment saying such material is
                    # never asserted (CodeRabbit #225). "Would normally fall under" carries the
                    # same practical guidance without claiming the agreement has been read --
                    # and the closing "Confirm reassignment terms with the licensing reseller"
                    # is where the reader is sent, so no second verify instruction is added.
                    $rec.Text = "$nqLead Option 1: consider whether upgrading to a qualifying entitlement (Enterprise E3/E5, Business Premium, Exchange Online Plan 2, or Exchange Online Plan 1 plus the Exchange Online Archiving add-on) would enable Inactive Mailbox conversion. Option 2: review with the records owner whether the hold is still required, and reclaim the license only once it is released. A single departure would normally fall under the license-reassignment termination exception rather than needing a pool. For a backlog, consider acquiring a pool of qualifying licenses sized to the batch and keeping it in inventory at least 90 days before cancelling, rather than cycling one license across accounts. Where the base already includes Exchange Online Plan 1, the Exchange Online Archiving add-on alone qualifies the mailbox. Confirm reassignment terms with the licensing reseller. Annual savings once a reclaim path is established: $([char]0x20AC)$($holdFigure010.ToString('N2', [cultureinfo]::InvariantCulture))$holdFold010."
                    # 2026-10-01: Exchange Online Archiving HELD but switched off. SkuInventory adds
                    # the EXCHANGE_ARCHIVE token only while no held license still provides the
                    # archive live, so a Plan-1-tier account whose archive license has it switched
                    # off lands in this branch -- rightly at Review, but the text above told it that
                    # nothing qualifying was held and offered an upgrade to Business Premium, or to
                    # the add-on, which it already pays for. The license is named instead, with the
                    # switch that restores eligibility, and the purchase advice is dropped.
                    $offArchive010 = @(Get-SwitchedOffArchiveLicenses -Ctx $ctx -Tenant $tenant -SkuData $tenant.SkuData)
                    # 2026-10-03: the same for Exchange Online (Plan 2), the plan Litigation Hold
                    # rides on. EffectiveSkuSet is built per licence, so Office 365 E3, Microsoft 365
                    # E3/E5 or a standalone Plan 2 with that plan switched off lands here -- and was
                    # told to upgrade to the licence it holds. It is named, with the switch.
                    $offMailbox010 = @(Get-LicensesWithPlanSwitchedOff -Ctx $ctx -Tenant $tenant -Token 'EXCHANGEENTERPRISE' -SkuData $tenant.SkuData)
                    if ($offMailbox010.Count -gt 0) {
                        $offMbxOne010 = $offMailbox010.Count -eq 1
                        $offMbxProvides010 = if ($offMbxOne010) { 'That plan provides' } else { 'Those plans provide' }
                        $offMbxPlans010 = if ($offMbxOne010) { 'that plan' } else { 'those plans' }
                        $rec.Text = "Account is disabled and on $holdOn010. $(Get-SwitchedOffPlanClause -Skus $offMailbox010 -Token 'EXCHANGEENTERPRISE'). $offMbxProvides010 Litigation Hold, so Inactive Mailbox conversion is not available as the license is assigned. Option 1: switching $offMbxPlans010 back on restores eligibility, after which converting the mailbox to an Inactive Mailbox may be considered. Option 2: review with the records owner whether the hold is still required, and reclaim the license only once it is released. Annual savings once a reclaim path is established: $([char]0x20AC)$($holdFigure010.ToString('N2', [cultureinfo]::InvariantCulture))$holdFold010."
                    } elseif ($offArchive010.Count -gt 0 -and $null -ne $ctx.EffectiveSkuSet -and $ctx.EffectiveSkuSet.Contains('EXCHANGESTANDARD') -and -not $exoP1PlanDisabled010) {
                        $offPlans010 = if ($offArchive010.Count -eq 1) { 'that plan' } else { 'those plans' }
                        $rec.Text = "Account is disabled and on $holdOn010. $(Get-SwitchedOffArchiveClause -Skus $offArchive010), so Inactive Mailbox conversion is not available as the license is assigned. Option 1: switching $offPlans010 back on restores eligibility, after which converting the mailbox to an Inactive Mailbox may be considered. Option 2: review with the records owner whether the hold is still required, and reclaim the license only once it is released. Annual savings once a reclaim path is established: $([char]0x20AC)$($holdFigure010.ToString('N2', [cultureinfo]::InvariantCulture))$holdFold010."
                    }
                }
                # Deleting the account converts the mailbox to a hold-protected Inactive
                # Mailbox, but OneDrive is not covered by Litigation Hold at all (155-
                # UnlicensedData.ps1:83) -- appended to BOTH branches above (EX-03 folded
                # the old generic-else into the non-qualifying branch, 3 branches -> 2).
                # PR S3 (Task 3, filed item (a) from S2's Fable review): every branch
                # must therefore END ITS MONEY LINE WITH A PERIOD. Without one
                # the " IMPORTANT:" lead has no sentence boundary in front of it, so the
                # dashboards' splitter -- ([.!?])\s+(?=[A-Z0-9]) -- merges the money line
                # INTO the styled callout: a ~48-word block with the figure buried in it and
                # no money bullet at all. S2 guarded only the F-series branch; the other two
                # were still unperiodded. The period is chip-NEUTRAL (extractAmount needs
                # the colon immediately after the keyword, and these labels are conditional
                # by design), so nothing about the euro badge changes either way.
                # The unpriced-licence disclosure is NOT appended here: every branch above carries it
                # as a parenthetical inside its money sentence ($holdFold010), so the card keeps
                # the bullet count it had and the sentence still ends with its period. The same
                # parenthetical carries the Dynamics 365 licence, claimed or not.
                $rec.Text += $odHoldBackupNote
                if ($archiveRetentionFact010) { $rec.Text += $archiveRetentionFact010 }
                $rec.Confidence = 'High'
                # RC1 ord 9, WIDENED by EX-03: on ANY base without a hold-capable
                # entitlement the branch's own prose says NO reclaim path exists on the
                # current SKU (it needs a hold removal or a base upgrade first), so High
                # confidence is not defensible -- demote to Review AFTER the default High
                # assignment above (225's set-after pattern; a future third branch cannot
                # silently inherit the demotion). The old gate was
                # `$hasFSeries -and -not $hasInactiveMailboxEntitlement`, which let a
                # hold-bound Business Basic/Standard or O365 E1 account keep High on the
                # same no-reclaim-path facts. Savings stays full annual cost per the design
                # note's forward-looking treatment -- EX-03 moves ONLY Confidence and text.
                if (-not $hasInactiveMailboxEntitlement) { $rec.Confidence = 'Review' }
                # Tier-1 stamping convention (tracker
                # 2026-09-01-tier1-supersede-vs-partial-claim, written down at OutputWriter's
                # Tier-1 override): Savings is the account's whole AnnualCost, so the claim is
                # the whole PAID stack. ONE stamp covers BOTH text arms of this rec, because
                # Tier is written ABOVE the fork (:332) and Savings AFTER it (:428) -- the
                # qualifying and non-qualifying arms differ in prose and Confidence only,
                # never in what the figure takes away.
                #
                # THE `-gt 0` GATE IS THE INVARIANT, not a branch condition, and it is on
                # every stamp site in this PR for the same reason: a stamp on a card that
                # books nothing is not a claim (Get-PriorClaimedSkus filters exactly that
                # out), so "FlaggedSkus present implies Savings > 0" must hold on every rec
                # these files emit. It is reachable here and in the DISABLED_ACCOUNT arm
                # below: an account whose only licence is UNPRICED has AnnualCost 0 while
                # Get-PaidSkuStack still returns that licence, since unpriced means paid
                # (unless Test-SkuRecognisedFree reads it as a trial or free licence).
                # The stamp is written at the top of the arm, ahead of the claim that appends the Dynamics licence to it.
                if ($dlpGate010.Blocked) {
                    Set-LoaRemovalHold -Rec $rec -Gate $dlpGate010 -RemovedSkus @($ctx.SkuList) `
                        -Lead "Account is disabled and on $holdOn010." `
                        -Keep " Removing the license alone triggers a 30-day grace period after which mailbox content is permanently deleted. Review with the records owner which holds apply.$odHoldBackupNote$archiveRetentionFact010"
                }
                $results.Add($rec)
            }
            return $results.ToArray()
        }

        # Hold status can't be verified -- either Exchange Online was never connected, or it
        # was and this specific mailbox was absent from the sweep (the hybrid/on-premises
        # case). This file is where the shared Test-ExoDataVerified idiom originally came
        # from, but it kept its own inline $tenant.ExoConnected read and so never picked up
        # the ExoDataPopulated depth check -- nor, until now, the per-user one. Without it the
        # fall-through branch below asserts "no litigation hold detected" for accounts EXO
        # never looked at (75 of 77 cards on the run that surfaced this).
        # ...unless we now know WHY it was absent. The recipient sweep (SkuInventory [7b/12])
        # distinguishes "Exchange Online has no mailbox for this account" from "we never
        # looked". For the former, removing the licence endangers no mailbox -- it lives in
        # the customer's own Exchange server, outside this licence's authority -- so the
        # hedge below is a pointless errand rather than a safety net, and the card is better
        # SHORTER. Positive-form predicate so any context predating the sweep ('Unknown', or
        # the field absent) keeps the hedge. The cross-premises archive is the one genuine
        # exception: it IS licensed and cloud-resident, so those accounts keep the hedge.
        $noCloudMailbox = (Test-NoCloudMailbox -Ctx $ctx) -and -not $ctx.HasCrossPremisesArchive
        if (-not (Test-ExoDataVerified -Tenant $tenant -Ctx $ctx) -and -not $noCloudMailbox) {
            # BF-166's -SkipEXO population lands HERE, not on the generic fall-through below
            # (Fable round-4 PR 3 review MEDIUM): on an EXO-unverified run every cloud-mailbox
            # disabled account takes this early return, and its card hedged litigation hold
            # while saying nothing about MDO -- whose policy fetch also never ran. Same
            # default-true absent-key gate as the two sibling hedges; the byte-identical
            # 020:196 sentence keeps the three-copy drift pin honest.
            $earlyMdoChecked010 = if ($tenant -and $tenant.ContainsKey('MdoCoverageChecked')) { [bool]$tenant.MdoCoverageChecked } else { $true }
            $earlyMdoWarning010 = if (-not $earlyMdoChecked010) {
                " Note: MDO policy scope was not evaluated -- verify this mailbox is not covered by Defender policies before removing license."
            } else { "" }
            $rec = [Recommendation]::new()
            $rec.Tag        = 'DISABLED_ACCOUNT_REVIEW'
            $rec.Confidence = 'Review'
            $rec.Tier       = 1
            # The scenario's own priority, stated: the unresolved-hold card above emits the same tag at 9999, and the
            # never-primary tag group (TagDisplay) is derived from the priorities written in these files.
            $rec.Priority   = 10
            $rec.Savings    = $userAnnualCost
            # Tier-1 stamping convention: whole AnnualCost, so the whole PAID stack.
            if ($rec.Savings -gt 0) { $rec.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
            # THE CLAIM (owner decision 2026-10-12, the second one): a disabled account is dead on every channel, so this card claims a
            # Dynamics 365 licence the account holds (Add-UnassessedLicenceClaim: the figure, the stamp and the sentence), still at Review.
            $reviewClaim010 = Add-UnassessedLicenceClaim -Rec $rec -Ctx $ctx -SkuData $tenant.SkuData -Reason $claimReason010
            $reviewDynamics010 = if ($reviewClaim010 -ne '') { $reviewClaim010 } else { $unassessedClause010 }
            $rec.Text       = "Account sign-in is blocked. Exchange Online mailbox data is not available for this account, so hold status could not be checked. Review whether a hold or retention policy applies before removing the license to avoid data loss.$unpricedOnlyClause010$reviewDynamics010$earlyMdoWarning010$dataBackupNote"
            if ($dlpGate010.Blocked) {
                Set-LoaRemovalHold -Rec $rec -Gate $dlpGate010 -RemovedSkus @($ctx.SkuList) `
                    -Lead 'Account sign-in is blocked. Exchange Online mailbox data is not available for this account, so hold status could not be checked.' `
                    -Keep " Review whether a hold or retention policy applies to avoid data loss.$earlyMdoWarning010$dataBackupNote"
            }
            $results.Add($rec)
            return $results.ToArray()
        }

        # Disabled shared mailbox: size/archive guards (mirrors 020-SharedMailbox.ps1) --
        # a mailbox at/over the 50 GB Plan 1 ceiling or carrying an active in-place archive
        # still needs a Plan 2 (or Plan 1 + Archive add-on) license to retain that capacity/
        # archive, so a full-savings removal or "swap to standalone MDO P1" rec would break
        # the entitlement exactly as it would on an active shared mailbox.
        $mbSizeMB = $ctx.MailboxSizeMB
        $mbDisplay = if ($null -ne $mbSizeMB) { "${mbSizeMB} MB" } else { "unknown" }

        # BF-027 (code-review follow-up, cubic): 020-SharedMailbox checks null-size
        # BEFORE its own over-50GB/MDO/archive branches (:63, right after the hold
        # guard) precisely because those later branches don't verify size themselves --
        # the archive-active branch below offers "Plan 1 + Archiving" regardless of
        # actual size (adequate only under 50 GB), and the MDO branch's "swap to
        # standalone MDO P1" implicitly assumes no paid Exchange plan is needed at all.
        # This guard originally sat AFTER those two branches, so a null-size mailbox
        # matching either one was never intercepted here and got an unverified-size
        # recommendation from them instead. Moved to match 020's order.
        if ($ctx.IsSharedMailbox -and $null -eq $mbSizeMB) {
            # Code-review follow-up (cubic): this branch now runs BEFORE the archive/MDO
            # checks below (see the comment above), which is correct for the SAVINGS
            # decision (a null size must never fall into their unverified-size-assuming
            # text) -- but it must not silently drop those two blockers from the REVIEW
            # wording just because it intercepts first. A reader told only "check size and
            # hold" would miss that this mailbox ALSO has an active archive or MDO coverage
            # that needs its own accommodation once size is confirmed under 50 GB.
            $blockers010 = [System.Collections.Generic.List[string]]::new()
            if ($ctx.ArchiveStatus -eq 'Active') {
                [void]$blockers010.Add("this mailbox also has an active in-place archive -- if size is confirmed under 50 GB, $keepArchive010 is still needed to keep the archive")
            }
            # Archive-precedence exclusion (independent review follow-up, cubic round 3):
            # once size is confirmed, the real MDO branch below is never reached on an
            # active-archive account (the archive branch returns first) -- without this
            # exclusion, an account with BOTH blockers would be told here to expect an MDO
            # P1 add-on, but the real card it eventually gets only ever mentions the
            # archive.
            #
            # cubic round 4 (2x): this disclosure's job is "is this mailbox in real MDO
            # policy scope", not "would the swap-to-standalone-MDO-P1 REC TEXT specifically
            # apply" -- so the real MDO branch's own `-not Capabilities.DefenderForO365`
            # clause (an implementation detail of THAT recommendation's wording, gating
            # whether the current suite already bundles MDO) does not belong here: a suite
            # that bundles MDO natively is an EVEN MORE certain case of losing coverage on
            # removal, not a reason to go silent. Dropped. Also: MdoPolicyCoverage can list
            # 'BuiltInProtection' (Microsoft's free preset, no licensing dependency)
            # alongside a real policy -- counted here as if it were licensable, matching
            # this file's own "Standard disabled account" branch's correct exclusion below.
            if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoSharedDomainOk -and $ctx.ArchiveStatus -ne 'Active') {
                $mdoCount010 = @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_.Trim() -and $_.Trim() -ne 'BuiltInProtection' }).Count
                [void]$blockers010.Add("this mailbox is also covered by $mdoCount010 Defender for Office 365 $(if ($mdoCount010 -eq 1) { 'policy' } else { 'policies' }) -- if size is confirmed under 50 GB, a standalone Defender for Office 365 P1 add-on is still needed to keep that protection")
            }
            $blockerNote010 = if ($blockers010.Count -gt 0) { " Note: $($blockers010 -join '; ')." } else { "" }
            $rec = [Recommendation]::new()
            $rec.Tag        = 'DISABLED_SHARED_MAILBOX'
            $rec.Text       = "Account is disabled and converted to a shared mailbox; size unknown (usage report missing). Review whether the mailbox is under 50 GB and not on hold before removing the license.$blockerNote010"
            $rec.Savings    = 0
            $rec.Confidence = 'Review'
            $rec.Tier       = 2
            # Audit finding 32: while the telephone service is open the card states what is known and no condition for a removal.
            if ($dlpGate010.Phone.Blocked) {
                $sizeKeep010 = "$(if ($ctx.ArchiveStatus -eq 'Active') { ' The mailbox has an active in-place archive.' })$(if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoSharedDomainOk) { ' A Defender for Office 365 policy covers the mailbox.' })"
                Set-LoaRemovalHold -Rec $rec -Gate $dlpGate010 -RemovedSkus @($ctx.SkuList) -Lead 'Account is disabled and converted to a shared mailbox; size unknown (usage report missing).' -Keep $sizeKeep010
            }
            $results.Add($rec)
            return $results.ToArray()
        }

        if ($ctx.IsSharedMailbox -and $null -ne $mbSizeMB -and $mbSizeMB -ge 51200) {
            # RC7 ordinal 11 twin (this file mirrors 020-SharedMailbox.ps1 -- see its own
            # RC7 comment for the full Learn citations): the Business Basic/Standard/Premium
            # clause here was WRONG, not merely unverified -- Microsoft ties the shared-mailbox
            # 50->100 GB bump to an Exchange Online Plan 2 license (or an E3/E5 suite) ONLY.
            # Get-MailboxQuotaGB's July 2026 100 GB override is a PRIMARY/user-mailbox change
            # and does not apply to shared mailboxes.
            $rec = [Recommendation]::new()
            $rec.Tag        = 'DISABLED_SHARED_MAILBOX'
            $rec.Text       = "Account is disabled and converted to a shared mailbox over 50 GB ($mbDisplay) -- requires Exchange Online Plan 2 (100 GB + auto-expanding archive) or an E3/E5 suite. Exchange Plan 1 and Business Basic/Standard/Premium all cap shared mailboxes at 50 GB."
            $rec.Savings    = 0
            $rec.Confidence = 'High'
            $rec.Tier       = 2
            $results.Add($rec)
            return $results.ToArray()
        }
        if ($ctx.IsSharedMailbox -and $ctx.ArchiveStatus -eq 'Active') {
            $exo2Price = Get-SkuMonthlyPrice "EXCHANGEENTERPRISE"
            $exo1Price = Get-SkuMonthlyPrice "EXCHANGESTANDARD"
            $eoaPrice  = Get-SkuMonthlyPrice "EXCHANGE_ARCHIVE"
            # RC7 ordinal 10 twin: price the Plan 1 base alongside the EOA add-on instead of
            # quoting the add-on price alone as the "Plan 1 + Archiving" total (see
            # 020-SharedMailbox.ps1's own RC7 comment for the full rationale).
            $exo1PlusEoa = $exo1Price + $eoaPrice
            # Run 20260903_100239 (B2): this arm used to state "removing the license will
            # disable the archive" and price two retention options for EVERY holder, as if
            # each held a suite. On that run three of its seven cards sat on a stack that
            # hosts no mailbox at all (Defender for Office 365 P1 alone -- the archive is not
            # licensed by it, so removing it changes nothing), two on Exchange Online Plan 1
            # (which already licenses the archive, so BOTH "retain" options cost more than
            # what is held -- the PR #241 class), and two on Business Premium (which carries
            # the archive plan, where only a CHEAPER option is worth naming). The arm now
            # reads the held stack and branches three ways. Savings stays 0, the tag and the
            # tier are unchanged on every arm.
            #   MAILBOX: Helpers' Test-SkuGrantsMailbox per held SKU (capability profile
            #     first, Exchange-token evidence second; an evidence-less SKU reads "no
            #     mailbox" by that helper's owner-decided default).
            #   ARCHIVE: a held SKU licenses the archive when its own suiteIncludes row
            #     (held-first, canonical fallback ONLY when the held spelling has no row --
            #     the PR #153 rule) carries EXCHANGESTANDARD / EXCHANGEENTERPRISE /
            #     EXCHANGE_ARCHIVE, or the partnumber is itself one of the Exchange plans or
            #     archiving add-ons. Exchange Online Plan 1 includes a 50 GB archive; Plan 2
            #     and the EOA add-on make it auto-expanding -- the same reading 080's rescue
            #     ("E1/Business Basic ... 50 GB archive") and 130's Plan 1 target rely on.
            #     EXCHANGE_S_ARCHIVE is deliberately NOT in the token list: no catalogue row
            #     carries it (measured 2026-09-03 -- EXCHANGE_ARCHIVE is the only archive
            #     token any suiteIncludes row uses).
            #   DISABLED-PLAN AWARE, and MEASURED or nothing: a held row's archive token must
            #     survive in the disabled-filtered EffectiveSkuSet (080's held-row conjunct),
            #     and a raw partnumber's own plan must be absent from a PRESENT disabled-plans
            #     map (this file's own :139-158 idiom). A canonical-only token, an absent map,
            #     or a hand-built context with a null set is UNMEASURED: such a holding never
            #     reads as licensing the archive, and when nothing measured does, the card
            #     takes (c) with a hedge sentence at Review (see $arcHedged010 below).
            #   UNKNOWN: a SKU the catalogue holds no DATA about (no price row, no row held-or-
            #     canonical, no capability profile; a display name alone does not count, so a
            #     named Dynamics 365 app is unknown too) blocks the no-mailbox determination:
            #     unknown never accuses and never releases. Such a stack lands on (c) with a
            #     sentence saying the archive question could not be confirmed and the card at
            #     Review (see $arcHedged010 below) -- never on (a)'s "hosts a mailbox" claim and
            #     never on (c)'s determinate "will disable the archive".
            $arcSuiteMap010  = if ($tenant -and $tenant.SkuData -and $tenant.SkuData.SuiteIncludes) { $tenant.SkuData.SuiteIncludes } else { $null }
            $arcRowTokens010 = @('EXCHANGESTANDARD', 'EXCHANGEENTERPRISE', 'EXCHANGE_ARCHIVE')
            # Archive-licensing PARTNUMBERS -> the service plan the disabled-plans map names
            # for each (the map speaks suiteIncludes vocabulary, UserContext.psm1:591).
            $arcPartnumbers010 = @{
                'EXCHANGESTANDARD'      = 'EXCHANGESTANDARD'
                'EXCHANGEENTERPRISE'    = 'EXCHANGEENTERPRISE'
                'EXCHANGEARCHIVE'       = 'EXCHANGE_ARCHIVE'
                'EXCHANGEARCHIVE_ADDON' = 'EXCHANGE_ARCHIVE'
                'EXCHANGE_ARCHIVE'      = 'EXCHANGE_ARCHIVE'
            }
            # UNMEASURED IS NOT ZERO (PR #248 review round 1): a held SKU counts as
            # archive-licensing ONLY when its archive plan is MEASURED enabled. A held row is
            # measured through the disabled-filtered EffectiveSkuSet. A rowless alias whose
            # CANONICAL row carries the token is NOT measured -- EffectiveSkuSet is built from
            # held rows only (UserContext.psm1:588-596), so the disabled-plan state of a
            # canonical-only token was never read. A raw archive partnumber is measured only
            # while the disabled-plans map is PRESENT (an absent map is not an empty one; an
            # absent UPN inside a present map is a measured "nothing disabled"). Unmeasured
            # holdings are collected apart: they never place the stack on arm (b), and when
            # they are the ONLY archive-capable holdings the card takes arm (c) with a hedge
            # sentence at Review -- no assertion either way about what the held license covers.
            $arcMapPresent010 = [bool]($tenant -and $tenant.ContainsKey('UserDisabledPlansMap') -and $null -ne $tenant.UserDisabledPlansMap)
            $arcDisabled010 = if ($arcMapPresent010 -and $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) { @($tenant.UserDisabledPlansMap[$ctx.UPN]) } else { @() }
            $arcMailboxSkus010    = [System.Collections.Generic.List[string]]::new()
            $arcLicensingSkus010  = [System.Collections.Generic.List[string]]::new()
            $arcUnmeasuredSkus010 = [System.Collections.Generic.List[string]]::new()
            $arcUnknownSkus010    = [System.Collections.Generic.List[string]]::new()
            foreach ($arcHeld010 in @($ctx.SkuList | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
                if (Test-SkuGrantsMailbox -Sku $arcHeld010 -SkuData $tenant.SkuData) { $arcMailboxSkus010.Add($arcHeld010) }
                $arcHeldRow010  = [bool]($arcSuiteMap010 -and $arcSuiteMap010.ContainsKey($arcHeld010))
                $arcCanon010    = Resolve-SkuCanonicalBase -Sku $arcHeld010 -SkuData $tenant.SkuData
                $arcCanonRow010 = [bool]($arcSuiteMap010 -and $arcCanon010 -ne $arcHeld010 -and $arcSuiteMap010.ContainsKey($arcCanon010))
                $arcRow010 = @(
                    if ($arcHeldRow010) { $arcSuiteMap010[$arcHeld010] }
                    elseif ($arcCanonRow010) { $arcSuiteMap010[$arcCanon010] }
                )
                $arcRowArc010 = @($arcRow010 | Where-Object { $_ -in $arcRowTokens010 })
                # Held row + a real EffectiveSkuSet = measured; a canonical-only row, or a
                # hand-built context with a null set, is not. 2026-10-03: THIS licence's own part
                # of the set when the inventory says which licence has a plan off
                # (Get-LoaLicenseEffectiveSet) -- the union would name it as licensing an archive
                # it has switched off whenever a co-held licence has one live.
                $arcSet010 = Get-LoaLicenseEffectiveSet -Ctx $ctx -Tenant $tenant -Sku $arcHeld010
                if ($null -eq $arcSet010) { $arcSet010 = $ctx.EffectiveSkuSet }
                $arcRowMeasured010   = $arcHeldRow010 -and ($null -ne $arcSet010)
                $arcRowLicenses010   = $arcRowMeasured010 -and (@($arcRowArc010 | Where-Object { $arcSet010.Contains($_) }).Count -gt 0)
                $arcRowUnmeasured010 = ($arcRowArc010.Count -gt 0) -and -not $arcRowMeasured010
                $arcRawKnown010      = $arcPartnumbers010.ContainsKey($arcHeld010)
                $arcRawLicenses010   = $arcRawKnown010 -and $arcMapPresent010 -and ($arcDisabled010 -notcontains $arcPartnumbers010[$arcHeld010])
                $arcRawUnmeasured010 = $arcRawKnown010 -and -not $arcMapPresent010
                if ($arcRowLicenses010 -or $arcRawLicenses010) { $arcLicensingSkus010.Add($arcHeld010) }
                elseif ($arcRowUnmeasured010 -or $arcRawUnmeasured010) { $arcUnmeasuredSkus010.Add($arcHeld010) }
                # Unknown = the catalogue holds no data about it (Test-SkuUnderstood: a price row, a
                # suite row or a capability profile). A name alone does not make a licence known: a
                # named-only mailbox suite (the 500-seat Microsoft 365 E3 spelling) would otherwise
                # read as "hosts no mailbox" and the card would claim the archive is unlicensed.
                if (-not $arcHeldRow010 -and -not $arcCanonRow010 -and $null -eq (Get-PlanCapabilities $arcHeld010) -and -not (Test-SkuUnderstood -Sku $arcHeld010 -SkuData $tenant.SkuData)) {
                    $arcUnknownSkus010.Add($arcHeld010)
                }
            }
            # The hedge fires only when NOTHING measured licenses the archive and at least one
            # holding could not be read either way -- an UNMEASURED one (its archive plan state was
            # not collected) or an UNKNOWN one (the catalogue holds no data about it): a measured
            # (b) holding beside either still keeps the archive on its own.
            $arcHedged010 = ($arcLicensingSkus010.Count -eq 0) -and ($arcUnmeasuredSkus010.Count -gt 0 -or $arcUnknownSkus010.Count -gt 0)
            # 2026-10-01: a held license whose Exchange Online Archiving is switched off no longer
            # reads as licensing the archive (its token is in the disabled-plans set); it is named
            # in its own sentence instead of dropping silently out of the list arms (b) and (c) give.
            $arcOffArchive010 = @(Get-SwitchedOffArchiveLicenses -Ctx $ctx -Tenant $tenant -SkuData $tenant.SkuData)
            $arcSwitchedOff010 = if ($arcOffArchive010.Count -gt 0) { " $(Get-SwitchedOffArchiveClause -Skus $arcOffArchive010)." } else { '' }
            # 2026-10-03: likewise a held licence whose archive rides on its Exchange Online (Plan 2)
            # plan and that plan is switched off (Office 365 E3, Microsoft 365 E3/E5) -- with
            # EffectiveSkuSet built per licence it no longer licenses the archive, and the card says
            # why instead of dropping it silently from arms (b) and (c).
            $arcOffMailbox010 = @(@(Get-LicensesWithPlanSwitchedOff -Ctx $ctx -Tenant $tenant -Token 'EXCHANGEENTERPRISE' -SkuData $tenant.SkuData) | Where-Object {
                $_ -notin $arcOffArchive010 -and $arcSuiteMap010 -and $arcSuiteMap010.ContainsKey($_) -and @($arcSuiteMap010[$_]) -contains 'EXCHANGE_ARCHIVE'
            })
            if ($arcOffMailbox010.Count -gt 0) {
                $arcOffMbxVerb010 = if ($arcOffMailbox010.Count -eq 1) { 'it does' } else { 'they do' }
                $arcSwitchedOff010 += " $(Get-SwitchedOffPlanClause -Skus $arcOffMailbox010 -Token 'EXCHANGEENTERPRISE'), so $arcOffMbxVerb010 not license the archive as assigned."
            }
            $rec = [Recommendation]::new()
            $rec.Tag        = 'DISABLED_SHARED_MAILBOX'
            $arcLead010 = "Account is disabled and converted to a shared mailbox ($mbDisplay) with an active in-place archive.$archiveRetentionFact010"
            if ($arcMailboxSkus010.Count -eq 0 -and $arcUnknownSkus010.Count -eq 0 -and $arcUnmeasuredSkus010.Count -eq 0) {
                # (a) nothing held hosts a mailbox: the archive is already unlicensed by this
                # stack, and removing the stack changes nothing about it. An UNMEASURED
                # archive holding blocks this arm too -- "the archive is not licensed by them"
                # is exactly the claim that was not read. The closing follows
                # the MDO MEASUREMENT instead of asking the reader to establish it (the
                # maximize-usable-signals rule): a mailbox in measured Defender policy scope is
                # told that the standalone MDO P1 it holds is the license that protection
                # rides on (this file's own MDO branch prices exactly that replacement for a
                # suite holder); otherwise the question is genuinely open and is asked. The
                # add-on is named from the catalogue, never hand-typed.
                $arcMdoName010   = Resolve-SkuFriendlyName 'ATP_ENTERPRISE'
                $arcHoldsMdo010  = @($ctx.SkuList | Where-Object { $_ -eq 'ATP_ENTERPRISE' }).Count -gt 0
                $arcMdoScoped010 = [bool]($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoSharedDomainOk)
                $arcClose010 = if ($arcHoldsMdo010 -and $arcMdoScoped010) {
                    $arcMdoCount010 = @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_.Trim() -and $_.Trim() -ne 'BuiltInProtection' }).Count
                    " It is protected by $(Get-LoaCountPhrase -Count $arcMdoCount010 -Singular 'Defender for Office 365 policy' -Plural 'Defender for Office 365 policies'), and the standalone $arcMdoName010 it holds is the license that protection relies on for a shared mailbox."
                } elseif ($arcHoldsMdo010) {
                    " Consider whether the standalone $arcMdoName010 it holds is still needed for a shared mailbox."
                } elseif ($dlpGate010.Phone.Blocked) { '' } else {   # finding 32: one of them may carry the telephone service
                    " Consider whether the licenses it holds are still needed for a shared mailbox."
                }
                $rec.Text = "$arcLead010 None of its licenses hosts a mailbox, so the archive is not licensed by them and removing them does not affect it.$arcClose010"
            } elseif ($arcLicensingSkus010.Count -gt 0) {
                # (b) a held license already carries the archive: keeping it keeps the
                # archive. A cheaper archive-capable option is named ONLY when the held
                # archive-licensing stack is fully priced, the option is priced, and the
                # option costs less (PR #241: never propose what costs more than what is
                # held); the delta is prose, never a booking -- Savings is 0 on this card.
                $arcNames010 = @($arcLicensingSkus010 | ForEach-Object { Resolve-SkuFriendlyName $_ })
                $arcNameList010 = if ($arcNames010.Count -eq 1) { $arcNames010[0] } else { ($arcNames010[0..($arcNames010.Count - 2)] -join ', ') + ' and ' + $arcNames010[-1] }
                $arcKeep010 = if ($arcNames010.Count -eq 1) {
                    "The $arcNameList010 it holds licenses that archive. Keeping that license keeps the archive."
                } else {
                    "The $arcNameList010 it holds license that archive. Keeping those licenses keeps the archive."
                }
                # 2026-10-03: an archive add-on with no mailbox plan of its own
                # (Test-SkuIsArchiveAddOn -- the archiving add-on, F5 Compliance and its frontline
                # siblings) licenses the archive on a mailbox another held license hosts. The
                # options below are mailbox plans carrying the archive, so they replace that
                # mailbox license too: where the licensing set is add-ons alone, the comparison
                # adds the held mailbox licenses, and the sentence names what it compares against.
                # Comparing against the add-on alone understated the delta, or hid the option.
                # A mailbox license counts only while it hosts the mailbox: one of the four
                # mailbox tokens Build-UserContext's HasExchangeEntitlement reads is live on
                # THIS license's part of the set (2026-10-04, with the per-license set). Office 365
                # E3 with its Exchange Online (Plan 2) plan switched off hosts nothing the option
                # would replace; the arm already names that plan instead. The set keeps a held part
                # number even with its own plan off (a standalone Plan 1 or Plan 2 is its own token),
                # so each token is also read against that license's switched-off plans.
                $arcAddOnOnly010 = (@($arcLicensingSkus010 | Where-Object { -not (Test-SkuIsArchiveAddOn -Sku $_ -SkuData $tenant.SkuData) }).Count -eq 0)
                $arcHostsMailbox010 = {
                    param($sku)
                    $arcHostSet010 = Get-LoaLicenseEffectiveSet -Ctx $ctx -Tenant $tenant -Sku $sku
                    if ($null -eq $arcHostSet010) { $arcHostSet010 = $ctx.EffectiveSkuSet }
                    if ($null -eq $arcHostSet010) { return $true }
                    foreach ($arcHostTok010 in @('EXCHANGESTANDARD', 'EXCHANGEENTERPRISE', 'EXCHANGEDESKLESS', 'EXCHANGE_S_DESKLESS')) {
                        if ($arcHostSet010.Contains($arcHostTok010) -and
                            (@(Get-LicensesWithPlanSwitchedOff -Ctx $ctx -Tenant $tenant -Token $arcHostTok010 -SkuData $tenant.SkuData) -notcontains $sku)) { return $true }
                    }
                    return $false
                }
                $arcCompareSkus010 = @($ctx.SkuList | Where-Object {
                    ($arcLicensingSkus010 -contains $_) -or ($arcAddOnOnly010 -and ($arcMailboxSkus010 -contains $_) -and (& $arcHostsMailbox010 $_))
                } | Select-Object -Unique)
                $arcHeldPrices010 = @($arcCompareSkus010 | ForEach-Object { Get-SkuMonthlyPrice $_ })
                $arcHeldPriced010 = (@($arcHeldPrices010 | Where-Object { $_ -le 0 }).Count -eq 0)
                [decimal]$arcHeldCost010 = 0
                foreach ($arcPrice010 in $arcHeldPrices010) { $arcHeldCost010 += [decimal]$arcPrice010 }
                # 2026-10-04: where the archiving add-on itself is held and licenses the archive,
                # the Plan 1 option keeps it instead of buying a second one, so the label names
                # Plan 1 beside the add-on already held. The figures are unchanged: the option is
                # Plan 1 plus the add-on's price, against a held set that already includes the
                # add-on. Only the EXCHANGEARCHIVE_ADDON part number: EXCHANGEARCHIVE is the archive
                # for an Exchange Server mailbox, and the EXCHANGE_ARCHIVE spelling is not read as an
                # archive add-on by Test-SkuIsArchiveAddOn, so the comparison above would leave out
                # the mailbox licence it replaces. An add-on whose OWN archive plan is off (read per
                # licence; the per-user set shows the archive on while F5 Compliance keeps it live)
                # is not one the option can keep, so it keeps the purchase label. F5 Compliance and
                # its siblings are not this add-on.
                $arcHeldEoa010 = @($arcLicensingSkus010 | Where-Object {
                    ($_ -eq 'EXCHANGEARCHIVE_ADDON') -and -not (Test-LicenseArchivePlanOff -Ctx $ctx -Tenant $tenant -Sku $_)
                })
                $arcPlan1Label010 = if ($arcHeldEoa010.Count -gt 0) {
                    "Exchange Online Plan 1 beside the $(Resolve-SkuFriendlyName $arcHeldEoa010[0]) it already holds ($([char]0x20AC)$($exo1Price.ToString('N2', [cultureinfo]::InvariantCulture)) + $([char]0x20AC)$($eoaPrice.ToString('N2', [cultureinfo]::InvariantCulture)) = $([char]0x20AC)$($exo1PlusEoa.ToString('N2', [cultureinfo]::InvariantCulture))/mo combined)"
                } else {
                    "Exchange Online Plan 1 + Archiving add-on ($([char]0x20AC)$($exo1Price.ToString('N2', [cultureinfo]::InvariantCulture)) + $([char]0x20AC)$($eoaPrice.ToString('N2', [cultureinfo]::InvariantCulture)) = $([char]0x20AC)$($exo1PlusEoa.ToString('N2', [cultureinfo]::InvariantCulture))/mo combined)"
                }
                $arcOptions010 = @(
                    if ($exo2Price -gt 0) { @{ Cost = [decimal]$exo2Price; Label = "an Exchange Online Plan 2 ($([char]0x20AC)$($exo2Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo)" } }
                    if ($exo1Price -gt 0 -and $eoaPrice -gt 0 -and -not $dlpGate010.DlpBlocked) { @{ Cost = [decimal]$exo1PlusEoa; Label = $arcPlan1Label010 } }
                )
                $arcCheapest010 = $arcOptions010 | Sort-Object { $_.Cost } | Select-Object -First 1
                # Option FLOOR (T4 follow-up to the B2 arm): the cheaper option is named only
                # when it saves at least this much per month. On the reference shapes the
                # delta was EUR 0.27 (Business Basic vs Plan 1 + Archiving) and EUR 0.80
                # (Plan 2 vs the same) -- a licence swap proposed for cents is noise on a card
                # that books nothing. The delta is prose, never a booking, so the floor moves
                # no money.
                $arcOptionFloorMonthly010 = [decimal]1.00
                # Audit finding 32: no replacement is suggested while the telephone service is open.
                $arcOption010 = if (-not $dlpGate010.Phone.Blocked -and $arcHeldPriced010 -and $arcCheapest010 -and ($arcHeldCost010 - $arcCheapest010.Cost) -ge $arcOptionFloorMonthly010) {
                    $arcHeldWord010 = if ($arcCompareSkus010.Count -gt $arcLicensingSkus010.Count) {
                        $arcCompareNames010 = @($arcCompareSkus010 | ForEach-Object { Resolve-SkuFriendlyName $_ })
                        ($arcCompareNames010[0..($arcCompareNames010.Count - 2)] -join ', ') + ' and ' + $arcCompareNames010[-1]
                    } elseif ($arcNames010.Count -eq 1) { 'license' } else { 'licenses' }
                    " Consider $($arcCheapest010.Label), which would cost about $([char]0x20AC)$(([decimal]($arcHeldCost010 - $arcCheapest010.Cost)).ToString('N2', [cultureinfo]::InvariantCulture))/mo less than the $arcHeldWord010 it holds."
                } else { "" }
                $rec.Text = "$arcLead010 $arcKeep010$arcSwitchedOff010$arcOption010"
            } else {
                # (c) the stack hosts a mailbox but nothing on it licenses the archive (Exchange
                # Online Kiosk, an F-series mailbox): the pre-existing wording, byte-identical, at
                # High. Where the stack also holds a licence the catalogue has no plan data for,
                # the card does NOT state that removing the license disables the archive -- it has
                # no data for that licence either way -- but says so and drops to Review. When the
                # archive-capable holdings could not be read either way (UNMEASURED), ONE more
                # hedge sentence follows. The card neither claims a held license covers the archive
                # nor that it does not.
                $arcRemoval010 = ' Removing the license will disable the archive.'
                if ($arcUnknownSkus010.Count -gt 0) {
                    $arcUnknownPronoun010 = if ($arcUnknownSkus010.Count -eq 1) { 'it' } else { 'them' }
                    $arcRemoval010 = " The catalogue holds no plan data for $(Format-LicenseNameList -Skus $arcUnknownSkus010), so whether removing $arcUnknownPronoun010 would disable the archive could not be confirmed."
                }
                $plan1Retain010 = if ($dlpGate010.DlpBlocked) { '' } else { " or Exchange Online Plan 1 + Archiving add-on ($([char]0x20AC)$($exo1Price.ToString('N2', [cultureinfo]::InvariantCulture)) + $([char]0x20AC)$($eoaPrice.ToString('N2', [cultureinfo]::InvariantCulture)) = $([char]0x20AC)$($exo1PlusEoa.ToString('N2', [cultureinfo]::InvariantCulture))/mo combined)" }
                $arcAdvice010 = if ($dlpGate010.Phone.Blocked) { '' } else { " To maintain archive access, consider an Exchange Online Plan 2 ($([char]0x20AC)$($exo2Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo)$plan1Retain010." }   # finding 32
                $rec.Text   = "Account is disabled and converted to a shared mailbox ($mbDisplay) with an active in-place archive.$archiveRetentionFact010$arcRemoval010$arcAdvice010$arcSwitchedOff010"
                if ($arcHedged010 -and $arcUnmeasuredSkus010.Count -gt 0) {
                    $rec.Text += " Whether a held license already covers the archive could not be confirmed from the plan data collected."
                }
            }
            $rec.Savings    = 0
            $rec.Confidence = if ($arcHedged010) { 'Review' } else { 'High' }
            $rec.Tier       = 2
            $results.Add($rec)
            return $results.ToArray()
        }

        # Disabled shared mailbox with MDO coverage
        #
        # BF-003 (2026-08-14): the gate used to also require `-not
        # $ctx.Capabilities.DefenderForO365`, i.e. it only fired when MDO came from a
        # STANDALONE add-on. Since the July 2026 packaging change put ATP_ENTERPRISE in
        # every E3/E5 suiteIncludes, DefenderForO365 is true for most real disabled shared
        # mailboxes -- so they failed this gate and fell straight through to the
        # unconditional "shared mailboxes typically do not require a user license" branch
        # below: Tier 1, FULL AnnualCost, and no MDO caveat anywhere on the card. The
        # customer was told a mailbox in active Defender policy scope was free to unlicense.
        #
        # Where the coverage comes from does not change the finding: removing the licence
        # removes the protection either way, so the replacement still has to be priced. If
        # anything the suite-bundled case is MORE certain, which is exactly the argument
        # this file's own null-size disclosure comment above (see the cubic round-4 note)
        # already makes about this identical clause. RC5/PR #37 removed the same clause
        # from 020-SharedMailbox.ps1's byte-analogous MDO-retain branch; this is its twin.
        if ($ctx.IsSharedMailbox -and $ctx.MdoCoverageNonBuiltIn -and $ctx.MdoSharedDomainOk) {
            $mdoP1Cost = Get-SkuMonthlyPrice "ATP_ENTERPRISE"
            $mdoP1Annual = [math]::Round($mdoP1Cost * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag        = 'DISABLED_SHARED_MAILBOX'
            # BF-003 review follow-up: exclude BuiltInProtection from the customer-visible
            # count, matching every other consumer of this field (this file's own null-size
            # branch and standard disabled-account branch, Helpers' Get-MdoDependencyFinding,
            # and 110-ComplianceGaps per RC6 ord 40). Microsoft's free preset creates no
            # licensing dependency, so counting it inflates the number of policies the priced
            # replacement is being sold to preserve. The MdoCoverageNonBuiltIn gate only
            # guarantees at least ONE real policy exists, not that every entry is real. This
            # line was near-dormant before BF-003 -- the removed DefenderForO365 clause kept
            # suite holders out of this branch -- so the fix makes it the routine wording.
            $mdoCount = @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_.Trim() -and $_.Trim() -ne 'BuiltInProtection' }).Count
            # BF-003 review follow-up: $dataBackupNote is REQUIRED on removal advice for a
            # disabled account (see this file's own note near the top -- it carries
            # Get-UnlicensedOneDriveRetentionFact: unlicensed OneDrive goes read-only at 60
            # days and is archived at 93). This branch IS removal advice -- it tells the
            # customer to drop the current licence and buy a standalone MDO P1 -- which starts
            # exactly that clock. Before BF-003 this population landed on the fall-through
            # branch below, which appends the note; without this the fix would have silently
            # traded an overstated figure for a missing data-loss warning. OneDrive-only
            # variant here -- see $odOnlyBackupNote's own comment for why the mailbox half
            # does not apply to a licence-replacement on a sub-50 GB shared mailbox.
            # B9 (run 20260903_100239): two live cards told a mailbox holding ATP_ENTERPRISE
            # as its own partnumber to "replace with a standalone Defender for Office 365 P1
            # add-on" -- the add-on it already holds. When the standalone add-on is held, the
            # protection rides on it and the question is the OTHER licenses on the account;
            # when it is the ONLY license, nothing is being proposed for removal (so the
            # OneDrive removal warning is not appended either). The MONEY is unchanged in
            # both shapes and that is arithmetic, not policy: the netting below subtracts the
            # ATP_ENTERPRISE price, which on a standalone holder is exactly the held add-on's
            # own cost -- "keep the held MDO P1, review the rest" nets the same figure as
            # "buy a replacement" (EUR 62.76 - 20.76 = 42.00 on the reference row either way;
            # an ATP-only holder books 0 either way). Zeroing the netting would have booked
            # the retained add-on's price as a saving.
            $mdoHeldStandalone010 = @($ctx.SkuList | Where-Object { ($_ -replace '[\u200B\uFEFF]', '') -eq 'ATP_ENTERPRISE' }).Count -gt 0
            $mdoOtherSkus010 = @($ctx.SkuList | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and ($_ -replace '[\u200B\uFEFF]', '') -ne 'ATP_ENTERPRISE' })
            $mdoSwap010 = if ($mdoHeldStandalone010 -and $mdoOtherSkus010.Count -gt 0) {
                " The standalone Defender for Office 365 P1 it holds keeps that protection; consider whether the other licenses on this account are still needed."
            } elseif ($mdoHeldStandalone010) {
                " The standalone Defender for Office 365 P1 it holds keeps that protection, and it is the only license on this account."
            } else {
                " Consider replacing with a standalone Defender for Office 365 P1 add-on ($([char]0x20AC)$($mdoP1Cost.ToString('N2', [cultureinfo]::InvariantCulture))/mo, $([char]0x20AC)$($mdoP1Annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
            }
            $mdoOdNote010 = if ($mdoHeldStandalone010 -and $mdoOtherSkus010.Count -eq 0) { "" } else { $odOnlyBackupNote }
            $rec.Text       = "Account is disabled and converted to a shared mailbox, protected by $mdoCount Defender for Office 365 $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' }). A license is needed to maintain this protection.$mdoSwap010$unpricedClause010$($ctx.MdoUpnNote)$mdoOdNote010"
            # NOTE: zero MUST be [decimal] -- a bare int 0 lets the .NET binder pick
            # Math.Max(int, int) and silently truncate the decimal result to a whole euro.
            $rec.Savings    = [math]::Max([decimal]0, $userAnnualCost - $mdoP1Annual)
            $rec.Confidence = 'High'
            # RC1 ord 8: Tier 2, not Tier 1 -- the prose tells the customer to BUY a standalone
            # MDO P1 replacement and Savings nets that add-on out; at Tier 1, OutputWriter's D5
            # rule would fall back to full AnnualCost whenever the netted figure clamps to
            # exactly 0 (exact-0 reads as unset there) and would supersede co-fired Tier-2
            # deltas, contradicting the branch's own figure
            # (same reclassification RC5/PR #37 applied to 020's byte-analogous MDO-retain branch).
            $rec.Tier       = 2
            if ($dlpGate010.Blocked) {
                Set-LoaRemovalHold -Rec $rec -Gate $dlpGate010 -RemovedSkus @($ctx.SkuList) `
                    -Lead "Account is disabled and converted to a shared mailbox, protected by $mdoCount Defender for Office 365 $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' }). A license is needed to maintain this protection." `
                    -Keep "$($ctx.MdoUpnNote)$mdoOdNote010"
            }
            $results.Add($rec)
            return $results.ToArray()
        }

        # $unpricedPaid010 and $unpricedClause010 are read below and were built at the top of this
        # block, before the first return.

        # Disabled shared mailbox without MDO concern
        if ($ctx.IsSharedMailbox -and ($userAnnualCost -gt 0 -or $unpricedPaid010.Count -gt 0 -or $unassessedClause010 -ne '')) {
            # BF-148: this branch is the fall-through for "MdoCoverageNonBuiltIn is false" --
            # which is ALSO what a failed MDO policy collection (or a -SkipEXO run) looks like
            # for EVERY user in the tenant, since the flag is EXO-policy-sourced. The card then
            # advised a full-cost removal with nothing on it to say the coverage check never
            # ran. 020-SharedMailbox.ps1's byte-analogous safe-removal branch has carried this
            # exact hedge since 020:195-198; this twin never got it, so the sentence below is
            # that one VERBATIM.
            #
            # TEXT-ONLY by design: the convention for a failed collection here is HEDGE IN TEXT,
            # KEEP THE MONEY (255/256/260's shared posture), and zeroing a Tier-1 rec would in
            # any case fall back to full AnnualCost in OutputWriter's D5 rule. Default $true on
            # an absent key (020:195's back-compat idiom) keeps every pre-existing fixture
            # byte-identical. Placed before $dataBackupNote so the IMPORTANT callout, which both
            # dashboards eject from the bullet list, stays last.
            $dsmMdoChecked010 = if ($tenant -and $tenant.ContainsKey('MdoCoverageChecked')) { [bool]$tenant.MdoCoverageChecked } else { $true }
            $dsmMdoWarning010 = if (-not $dsmMdoChecked010) {
                " Note: MDO policy scope was not evaluated -- verify this mailbox is not covered by Defender policies before removing license."
            } else { "" }
            $rec = [Recommendation]::new()
            $rec.Tag        = 'DISABLED_SHARED_MAILBOX'
            $rec.Text       = "Account is disabled and converted to a shared mailbox. Shared mailboxes typically do not require a user license (under 50 GB). If the mailbox is still actively delegated, consider removing the paid license.$unpricedClause010$dsmMdoWarning010$dataBackupNote"
            $rec.Savings    = $userAnnualCost
            $rec.Confidence = 'High'
            $rec.Tier       = 1
            # Tier-1 stamping convention: whole AnnualCost, so the whole PAID stack. The
            # sibling DISABLED_SHARED_MAILBOX arms are all Tier 2 and stay unstamped -- the
            # retain arms book 0, and the MDO-netted arm (:822) keeps a licence on the seat.
            if ($rec.Savings -gt 0) { $rec.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
            if ($dlpGate010.Blocked) {
                Set-LoaRemovalHold -Rec $rec -Gate $dlpGate010 -RemovedSkus @($ctx.SkuList) `
                    -Lead 'Account is disabled and converted to a shared mailbox.' -Keep "$dsmMdoWarning010$dataBackupNote"
            }
            $results.Add($rec)
            return $results.ToArray()
        }

        # Standard disabled account with paid license
        if ($userAnnualCost -gt 0 -or $unpricedPaid010.Count -gt 0 -or $unassessedClause010 -ne '') {
            # Build compliance dependency note
            # CA policies are irrelevant for disabled accounts (sign-in is blocked, CA can't enforce)
            # MDO policies protect the mailbox regardless of sign-in state (inbound email still flows)
            $compWarning = ""
            $compParts = [System.Collections.Generic.List[string]]::new()
            if ((Get-LoaCaEvidenceView $ctx).General.Count) {
                $caCount = (Get-LoaCaEvidenceView $ctx).General.Count
                [void]$compParts.Add("targeted by $caCount Conditional Access $(if ($caCount -eq 1) { 'policy' } else { 'policies' }) (not enforced while sign-in is blocked -- review CA scope)")
            }
            if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoPolicyCoverage -and $ctx.MailboxType) {
                $mdoCount = @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_.Trim() -and $_.Trim() -ne 'BuiltInProtection' }).Count
                if ($mdoCount -gt 0) {
                    [void]$compParts.Add("mailbox covered by $mdoCount MDO $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' }) (active MDO protection -- inbound email flows regardless of sign-in state)")
                }
            }
            if ($compParts.Count -gt 0) {
                $compWarning = " Note: this account is $($compParts -join '; and '). Review policy scope before removing the license."
            }
            # BF-166: the MDO clause above is a POSITIVE-only read of ctx.MdoCoverageNonBuiltIn,
            # which is EXO-POLICY-sourced and reads false for EVERY user in the tenant when the
            # policy collection failed (or partly failed -- FU-01 made MdoCoverageChecked
            # per-stage). This card is the ONLY assessment its population gets (110:20 skips
            # disabled+licensed accounts outright) and it books the FULL AnnualCost at Tier 1,
            # so it advised a removal with nothing on it to say the coverage check never ran.
            # 020:195-198 has carried this hedge since BF-148, as has this file's own
            # DISABLED_SHARED_MAILBOX fall-through (:418-421); the sentence is that one VERBATIM
            # (three copies now, pinned byte-identical by a source-scan test).
            #
            # TEXT-ONLY by design (HEDGE IN TEXT, KEEP THE MONEY -- 255/256/260's shared
            # posture); zeroing a Tier-1 rec would in any case fall back to full AnnualCost in
            # OutputWriter's D5 rule. Default $true on an absent key (020:195's back-compat
            # idiom) keeps every pre-existing fixture byte-identical.
            #
            # GATED ON $noCloudMailbox, NEVER ON ctx.MailboxType (which is what the MDO clause
            # above uses for its own quite different purpose -- counting real policies). The
            # sentence says "this mailbox", so it must not be printed for an account Exchange
            # Online demonstrably holds no mailbox for -- the same determination that drops the
            # litigation-hold line from $daHoldLead below. MailboxType would be the WRONG gate:
            # it is EXO-sourced and empty for every user on a -SkipEXO run, precisely when
            # MdoCoverageChecked is false, so keying on it would make the hedge dead on its own
            # primary population. $noCloudMailbox is positive-form, so 'Unknown' (a failed
            # recipient sweep) fails closed and keeps the question open.
            $daMdoChecked010 = if ($tenant -and $tenant.ContainsKey('MdoCoverageChecked')) { [bool]$tenant.MdoCoverageChecked } else { $true }
            $daMdoWarning010 = if ((-not $daMdoChecked010) -and -not $noCloudMailbox) {
                " Note: MDO policy scope was not evaluated -- verify this mailbox is not covered by Defender policies before removing license."
            } else { "" }

            # Batch 3 Item 2: account-specific anchors so 76 byte-identical cards become
            # individually gradable. Phrasing mirrors 040-Dormant's $workloadHistoryNote
            # (including the ActiveUserDetail hedge). RC2: sign-in claims gate on
            # SignInDataLoaded; mailbox size renders only when a size is known.
            $daSignInNote = if ($ctx.SignInDataLoaded) {
                if ($ctx.LastSignIn) { " Last interactive sign-in: $($ctx.LastSignIn) ($(Get-LoaCountPhrase -Count $ctx.DaysSinceSignIn -Singular 'day') ago)." }
                else { " No interactive sign-in on record for this account." }
            } else { "" }
            # FU-R2 (2026-08-27): receive-only and no-cloud-mailbox arms, byte-identical
            # twins with 040-Dormant's $workloadHistoryNote -- see the full rationale
            # there. Two notes specific to this file: the rescoped arm's scope sentence
            # COMPLEMENTS (never restates) $daHoldLead's "There is no Exchange Online
            # mailbox" lead below -- the lead states the account fact, this states the
            # report-scope fact; and the arm deliberately reads the bare location
            # predicate, NOT this file's archive-adjusted $noCloudMailbox -- an on-prem
            # primary mailbox's email activity is invisible to the usage reports whether
            # or not a cloud archive exists (the archive carve-out is a HOLD question).
            $daWorkloadNote = if ($ctx.MissingDataSources -contains 'ActiveUserDetail') {
                " Workload activity history could not be verified for this account (ActiveUserDetail data unavailable)."
            } elseif ($ctx.LastWorkloadActivity) {
                " Most recently recorded M365 workload activity ($($ctx.LastWorkloadActivitySource)): $($ctx.LastWorkloadActivity), $(Get-LoaCountPhrase -Count $ctx.DaysSinceLastWorkloadActivity -Singular 'day') ago."
            } elseif ([int]$ctx.EmailReceive -gt 0) {
                " The usage reports record no last-activity date for any workload (Exchange, Teams, OneDrive, or SharePoint) on this account. $(Get-LoaCountPhrase -Count ([int]$ctx.EmailReceive) -Singular 'email was' -Plural 'emails were') received in the reporting period, but receipt alone does not set Exchange's last-activity date; only sending or reading does."
            } elseif (Test-NoCloudMailbox -Ctx $ctx) {
                " The usage reports record no last-activity date for Teams, OneDrive, or SharePoint on this account. Email activity cannot be measured because the email usage reports only cover mailboxes hosted in Exchange Online."
            } else {
                " The usage reports record no last-activity date for any workload (Exchange, Teams, OneDrive, or SharePoint) on this account."
            }
            $daMailboxNote = if ($null -ne $ctx.MailboxSizeMB) {
                $daMbDisplay = if ([decimal]$ctx.MailboxSizeMB -ge 1024) { "$([math]::Round([decimal]$ctx.MailboxSizeMB / 1024, 1)) GB" } else { "$([int]$ctx.MailboxSizeMB) MB" }
                " Mailbox size: $daMbDisplay."
            } else { "" }

            $rec = [Recommendation]::new()
            $rec.Tag        = 'DISABLED_ACCOUNT'
            # Three states, not two. "No litigation hold detected" is only honest when a
            # mailbox was actually inspected; when Exchange Online holds no mailbox for this
            # account there is nothing for a hold to attach to, and saying so is both shorter
            # and more useful than either the false claim or a hedge. Wording stays
            # location-neutral -- the classifier cannot prove on-premises hosting (MailUser is
            # also a cloud-native / cross-tenant-migration recipient type).
            $daHoldLead = if ($noCloudMailbox) {
                "Account sign-in is blocked. There is no Exchange Online mailbox for this account."
            } else {
                "Account sign-in is blocked, no litigation hold detected."
            }
            $rec.Savings    = $userAnnualCost
            $rec.Confidence = 'High'
            $rec.Tier       = 1
            # Tier-1 stamping convention: whole AnnualCost, so the whole PAID stack. The
            # free-SKU twin in the else below books 0 and claims nothing, so it stays
            # unstamped (a Savings-0 card is not a claim; on a readable catalogue Get-PaidSkuStack
            # would return an empty stack there anyway, every licence being recognised free).
            if ($rec.Savings -gt 0) { $rec.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
            # THE CLAIM (owner decision 2026-10-12, the second one): a disabled account is dead on every channel, so this card claims a
            # Dynamics 365 licence the account holds (Add-UnassessedLicenceClaim: the figure, the stamp and the sentence). The free-SKU
            # twin in the else below is a different card and does not.
            $daClaim010 = Add-UnassessedLicenceClaim -Rec $rec -Ctx $ctx -SkuData $tenant.SkuData -Reason $claimReason010
            $daDynamics010 = if ($daClaim010 -ne '') { $daClaim010 } else { $unassessedClause010 }
            # $daMdoWarning010 sits before $dataBackupNote: both dashboards eject the IMPORTANT
            # callout from the bullet list, so it must stay last.
            $rec.Text       = "$daHoldLead Review whether the license can be removed to reduce costs.$unpricedOnlyClause010$daDynamics010$compWarning$daSignInNote$daWorkloadNote$daMailboxNote$daMdoWarning010$dataBackupNote"
            if ($dlpGate010.Blocked) {
                Set-LoaRemovalHold -Rec $rec -Gate $dlpGate010 -RemovedSkus @($ctx.SkuList) -Lead $daHoldLead `
                    -Keep "$compWarning$daSignInNote$daWorkloadNote$daMailboxNote$daMdoWarning010$dataBackupNote"
            }
            $results.Add($rec)
        } else {
            # Free SKU only
            $rec = [Recommendation]::new()
            $rec.Tag        = 'DISABLED_ACCOUNT'
            $rec.Text       = "Account sign-in is blocked with free SKU only. No financial waste but consider reviewing this account for hygiene."
            $rec.Savings    = 0
            $rec.Confidence = 'High'
            $rec.Tier       = 1
            $results.Add($rec)
        }

        return $results.ToArray()
    }
}
