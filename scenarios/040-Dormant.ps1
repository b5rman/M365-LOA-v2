# 040-Dormant.ps1 - Dormant user (no sign-in within threshold)
# Source: M365-LOA.ps1 lines 5969-6000
# Detects: users with no interactive sign-in beyond InactiveSignInDays threshold.
# Includes sub-detections: stale sign-in, automation account, dormant admin.

@{
    Tag        = 'DORMANT'
    Category   = 'Dormant'
    Tier       = 1
    Confidence = 'High'
    Priority   = 40
    DependsOn  = @('SignInData', 'ActivityData')
    Evaluate   = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if (-not $ctx.IsDormant) { return $null }
        if ($ctx.IsRoomOrEquipment) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox) { return $null }
        if (-not $ctx.IsLicensed) { return $null }
        # 028-DeviceAccount fires before 040 and covers kiosk-shape accounts
        # (dormant or active). Suppress dormant-flow for kiosks here.
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $daysSinceSignIn = $ctx.DaysSinceSignIn
        $inactiveDays = if ($tenant -and $tenant.ContainsKey('InactiveSignInDays')) { $tenant.InactiveSignInDays } else { 30 }

        # Policy dependency note (CA/MDO) -- compact form. Only include the "(Entra P1 /
        # MDO P1 required)" suffix for capabilities the user does NOT already have via
        # their current license stack; otherwise the note misleadingly implies missing
        # entitlement (e.g., F3 + F5 Security Add-on already includes Entra P2 + MDO P2).
        $caCount = (Get-LoaCaEvidenceView $ctx).General.Count
        $mdoCount = if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoPolicyCoverage) {
            @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_.Trim() -and $_.Trim() -ne 'BuiltInProtection' }).Count
        } else { 0 }
        $_hasEntraP1Plus = $ctx.Capabilities -and $ctx.Capabilities.ContainsKey('EntraIdTier') -and ($ctx.Capabilities['EntraIdTier'] -in @('P1','P2'))
        $_hasMdoP1Plus   = $ctx.Capabilities -and (($ctx.Capabilities['MdoP1'] -eq $true) -or ($ctx.Capabilities['MdoP2'] -eq $true))
        $_pParts = @(); $_rParts = @()
        if ($caCount  -gt 0) { $_pParts += "$caCount CA $(if ($caCount -eq 1) { 'policy' } else { 'policies' })";   if (-not $_hasEntraP1Plus) { $_rParts += 'Entra P1' } }
        if ($mdoCount -gt 0) { $_pParts += "$mdoCount MDO $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })"; if (-not $_hasMdoP1Plus)   { $_rParts += 'MDO P1' } }
        $_reqText = if ($_rParts.Count -gt 0) { " ($($_rParts -join ' / ') required)" } else { '' }
        $policyWarning = if ($_pParts.Count -gt 0) { " In scope of $($_pParts -join ' + ')$_reqText -- review scope before reclaiming." } else { "" }

        # SIG-69 (signal sweep 2026-08-28): the two ADMIN AUTOMATION_ACCOUNT legs ask the
        # reader to "verify that Conditional Access covers non-interactive flows" while the
        # run already measured whether ANY CA policy targets this account at all
        # (ctx.CaPolicies, batch-built). State what was measured: in scope narrows the ask
        # to the client-app-types axis (which this run does not collect -- SIGC-02 owns the
        # full closure); a measured zero IS the answer (no policy covers anything for this
        # account); a failed CA fetch keeps the ask and names the cause. CaDataLoaded
        # absent-key reads $true (the 200/255 back-compat idiom).
        $caLoaded040 = if ($tenant -and $tenant.ContainsKey('CaDataLoaded')) { [bool]$tenant.CaDataLoaded } else { $true }
        $caNiClause040 = if (-not $caLoaded040) {
            "verify that Conditional Access covers non-interactive flows (CA policy data was not collected this run)"
        } elseif ($caCount -gt 0) {
            "verify that the $caCount Conditional Access $(if ($caCount -eq 1) { 'policy' } else { 'policies' }) in scope $(if ($caCount -eq 1) { 'covers' } else { 'cover' }) non-interactive flows"
        } elseif (Test-LoaCaScopeUnresolved -Ctx $ctx) {
            # Audit finding 07: a policy names a role whose holders are not all known, so no policy found is not a measured zero.
            "verify that Conditional Access covers non-interactive flows (a policy is scoped to an admin role whose membership was not read completely, so the policy scope of this account is unknown)"
        } elseif ((Get-LoaCaEvidenceView $ctx).General.Note) {
            'consider whether Conditional Access also covers non-interactive flows'
        } else {
            "note that no Conditional Access policy currently targets this account"
        }

        # Service account UPN pattern detection
        $isServiceAccountByPattern = Test-LoaServiceAccount -Ctx $ctx

        # Check for interactive activity. Critically, this excludes passive
        # EmailReceive -- a long-dormant account that still receives spam/automated
        # mail is not "active" in any actionable sense, and downgrading such users
        # from DORMANT (Tier 1, full annual savings) to STALE_SIGNIN (Tier 2,
        # savings=0) buries a real reclaim signal. Shared mailboxes are excluded
        # at the top of the scenario, so this strict check is safe.
        # BF-073 splits this in two, because the two questions this file asks of it are not the
        # same question. $hasInteractiveActivityExclReads is the historic expression and stays
        # READ-BLIND; $hasInteractiveActivity adds EmailRead. See the comment on the derived
        # flag below, and $sharedMbxShape at the bottom of this file, for which gate reads which.
        $hasInteractiveActivityExclReads = ($ctx.EmailSend -gt 0 -or $ctx.TeamsTotal -gt 0 -or
            $ctx.ODTotal -gt 0 -or $ctx.SPTotal -gt 0 -or
            $ctx.UsesDesktop -or $ctx.UsesWeb -or $ctx.UsesMobile -or
            $ctx.TeamsUsesDesktop -or $ctx.TeamsUsesWeb -or $ctx.TeamsUsesMobile)
        # Real-tenant finding (2026-07-19): a profiled NI-log 'Automation' verdict
        # (steady traffic, one app, 0% device-bound) is also exactly what a human's
        # Teams client on an unregistered device produces -- several genuinely active
        # employees (up to 40 private chats, 7 calls in the window) were flagged
        # AUTOMATION_ACCOUNT below before this guard existed. Test-HasHumanTeamsSignal
        # gates the verdict on the absence of direct human-interaction evidence.
        $hasHumanTeamsSignal = Test-HasHumanTeamsSignal -TeamsCalls $ctx.TeamsCalls -TeamsPrivateMsg $ctx.TeamsPrivateMsg -TeamsMeetingsOrganized $ctx.TeamsMeetingsOrganized
        # cubic P1: TeamsMeetingsOrganized is NOT one of TeamsTotal's summands
        # (UserContext.psm1: TeamsChatMsg + TeamsPrivateMsg + TeamsCalls + TeamsMeetings),
        # so an account whose ONLY human signal is an organized-but-unattended meeting
        # left $hasInteractiveActivity false and fell into the truly-dormant branch below
        # -- full-cost DORMANT/pattern-matched AUTOMATION_ACCOUNT, bypassing this guard
        # entirely instead of reaching the STALE_SIGNIN path it was meant to redirect to.
        if ($hasHumanTeamsSignal) { $hasInteractiveActivityExclReads = $true }
        # B5 (run 20260903_100239): the Power BI activity log is the third human signal. A
        # Power BI Pro holder whose only sign-in traffic is the Authentication Broker and the
        # Power BI service profiles exactly like automation (steady, two apps, no registered
        # device), while the activity log says a person opened reports through that broker
        # (Viewer, 3 events, Power BI Mobile on the reference seat). Folded into the SAME flag
        # as the Teams and PSTN signals, for the same reason: gating only the verdict arm
        # below would leave $noHumanInteraction true and hand the seat to the NI-recency
        # AUTOMATION_ACCOUNT branch (:526) -- the arm that actually booked the reference
        # seat at full AnnualCost -- or to the generic DORMANT rec. Test-HasHumanPbiSignal
        # fails CLOSED to $false on unmeasured data ('Unmeasured'/'None'/'Unknown', a blank
        # count), so a seat the log never measured books exactly as it did before.
        $hasHumanPbiSignal = Test-HasHumanPbiSignal -Ctx $ctx
        if ($hasHumanPbiSignal) { $hasInteractiveActivityExclReads = $true }
        # BF-PSTN: a desk phone or reception line places and receives real PSTN calls and
        # generates NO interactive sign-in at all, so the sign-in log reads it as dormant.
        # Run 20260831_081535 booked EUR 588.48 to convert/remove exactly such a mailbox
        # while another segment of the SAME card printed "84 Direct Routing call records
        # for this user -- a PSTN route IS configured and in use". Test-HasPstnEvidence
        # folds Direct Routing into its combined count, which is what catches DR-only
        # tenants where getPstnCalls itself returns zero rows.
        # Folded into the SAME flag as the PR #92 Teams signal ON PURPOSE: gating only the
        # conversion shape below would leave $hasSubTag false and hand the seat to the
        # generic DORMANT rec at full AnnualCost (:817 / :442 / :453) -- a worse booking,
        # not a fixed one.
        # Authoritative AND HasUsage: HasUsage is also true on the VoIP-proxy branch
        # (Helpers.psm1's Test-HasPstnEvidence), and a proxy must never delete a finding.
        $pstn040 = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
        $hasLivePstn040 = ($pstn040.Authoritative -and $pstn040.HasUsage)
        if ($hasLivePstn040) { $hasInteractiveActivityExclReads = $true }
        # The hedge at the end of this file (BF-PSTN-UNMEASURED) zeroes every concluding card of a seat that holds a telephony licence while the
        # call log is unmeasured. Decided here, once, because the two cards that claim a Dynamics 365 licence read it: a card the hedge is going
        # to zero does not claim (030-NeverSignedIn.ps1's flat arm is the twin -- KEEP IN LOCKSTEP). The hedge reads the same variable.
        $pstnUnmeasured040 = ((-not $pstn040.Authoritative) -and (Test-HoldsTelephonyLicence -SkuList $ctx.SkuList -EffectiveSkuSet $ctx.EffectiveSkuSet))
        # BF-073: EmailRead is a SEPARATE UserContext field (UserContext.psm1:177) and is not one
        # of EmailTotal's summands (:178 = Send + Receive), so nothing above can see it. The
        # exclusion of passive EmailReceive documented above is deliberate and is NOT breached by
        # this: receiving is something done TO a mailbox, opening a message is something a person
        # DOES, so a read is exactly the "actionable sense" that comment asks for. The gate routes
        # DORMANT (Tier 1, full AnnualCost) against STALE_SIGNIN (Tier 2, Savings 0) and guards the
        # three Tier-1 sub-tag branches -- the two AUTOMATION_ACCOUNT branches through
        # $noHumanInteraction, DORMANT_ADMIN by reading $hasInteractiveActivity itself -- all four
        # cards assert an account nobody is using.
        # Honest limitation, recorded rather than hidden: preview-pane reads are partly automatic,
        # so EmailRead is MEDIUM-strength evidence -- strong enough to block an unqualified
        # zero-activity claim, and it books no money of its own (the account it releases lands on
        # STALE_SIGNIN at Savings 0, or on no card at all when $clearlyActive).
        # $clearlyActive (:244) deliberately keeps its own read-blind Low bars: it decides whether
        # the hygiene card is noise for a demonstrably busy user, not whether the account is used.
        $hasMailReads040 = ([int]$ctx.EmailRead -gt 0)
        # Audit finding 28: a meeting created or interacted with in the email report is use of the mailbox that neither EmailTotal nor
        # EmailRead holds. Like a read it joins $hasInteractiveActivity and NOT $hasInteractiveActivityExclReads, so the conversion gate
        # below ($sharedMbxShape) stays reachable. ONLY a positive count counts here: a measured zero, a blank or invalid cell and a
        # missing column open no branch of this file. (A blank or invalid cell does hold a card this file books:
        # Set-LoaCalendarUnreadHold, in the scenario engine.) Where the calendar is the one signal that opens the branch, the STALE_SIGNIN card it
        # produces is an advisory no remediation package may act on (Metadata.RemediationIneligible, the 01 routing contract).
        $calendar040 = Get-LoaCalendarUseReading -Ctx $ctx
        $calendarOnly040 = $calendar040.Used -and -not ($hasInteractiveActivityExclReads -or $hasMailReads040)
        $hasInteractiveActivity = $hasInteractiveActivityExclReads -or $hasMailReads040 -or $calendar040.Used
        # Stage 2: the conversion cards below KEEP their routing, tier, price and package beside a calendar (a shared mailbox keeps its calendar).
        # They name the counts and ask for the delegates to be confirmed first. $calLead040 splices before a sentence: it ends in a space.
        $calAdvice040 = Get-LoaCalendarConversionAdvice -Reading $calendar040
        $calLead040 = if ($calAdvice040) { "$calAdvice040 " } else { '' }
        # The mailbox terms of the shared-mailbox conversion ($sharedMbxShape below reads them). An automation reading beside
        # calendar use keeps that conversion closed (owner ruling 2026-07-18: converting a mailbox automation still signs in to
        # would break it), as in 030. The account keeps the STALE_SIGNIN card, which quotes the reading. Without calendar use
        # the conversion is still offered beside an automation reading: a separate, open question.
        $conversionMailbox040 = ($ctx.MailboxType -eq 'UserMailbox' -and
            -not $ctx.IsAdmin -and
            -not $ctx.IsLitigationHold -and
            $ctx.EmailSend -eq 0 -and
            [int]$ctx.EmailReceive -gt 100 -and
            [decimal]$ctx.MailboxSizeMB -gt 100)
        $heldAutomation040 = $ctx.NiSignatureVerdict -eq 'Automation' -and $calendar040.Used -and -not $hasInteractiveActivityExclReads -and $conversionMailbox040
        # Initialize $baseRec so the post-sub-tag fallback at the end of this scenario
        # has a defined variable in either branch (STALE_SIGNIN never assigns it).
        $baseRec = $null

        # RC3/deep-review Task 4 (2026-07-19): hold-safety disclosure for EVERY Tier-1
        # full-savings branch in this scenario (base DORMANT, verdict-Automation reclaim,
        # NI-recency AUTOMATION_ACCOUNT, pattern AUTOMATION_ACCOUNT, DORMANT_ADMIN). Savings
        # stays at full AnnualCost (no clean reclaim path exists until the hold question is
        # resolved), but Confidence demotes to 'Review' and the text gains a disclosure
        # naming what could not be confirmed. Originally a file-local $holdWarningSuffix
        # guarding only IsLitigationHold; now the shared Get-HoldDisclosure helper (single
        # source of truth with 030-NeverSignedIn/050-NoActivity) ALSO demotes when Exchange
        # Online was never connected this run -- an unverified hold is a safety-check gap on
        # this Graph-measured premise, not a premise gap (money/hold policy). Without this,
        # a fired sub-tag (which REPLACES $baseRec, discarding its hold text) gave a
        # hold-bound dormant admin/service account unqualified full-confidence "reassign the
        # license" advice with zero hold warning.
        $hold = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant

        # The Dynamics 365 sentence (owner decision 2026-10-12, the class rule of 2026-10-12 applied to every card that books).
        # A priced Dynamics app licence the account holds is counted in spend and never assessed, so it is in none of the figures
        # below (AnnualCost leaves it out). Get-UnassessedLicenceClause is the one sentence that says so. It is built ONCE here and
        # spliced into every card of this file that books (Savings above 0) or is Tier 1, so a card that quotes the account's cost
        # never reads as covering the whole stack. WHERE: immediately BEFORE the card's money sentence when it has one (the money
        # sentence stays last, so the euro badge still lifts the card's own figure); otherwise after the card's last descriptive
        # sentence and ahead of the hold, data-backup and OneDrive callouts. Empty, and the card byte-identical to before, on an
        # account that holds no such licence. The Savings-0 review cards (STALE_SIGNIN, the admin AUTOMATION_ACCOUNT cards, an
        # admin's base card) book nothing and stay as they were; the blocked conversion card carries it in its mixed-price note.
        # THE TWO EXCEPTIONS (owner decision 2026-10-12, the second one): the base DORMANT removal of a non-admin and DORMANT_ADMIN rest on
        # sign-in evidence alone -- no interactive sign-in, no recent non-interactive sign-in and no workload activity, so the account is dead
        # on every channel -- and CLAIM the Dynamics 365 licence through Add-UnassessedLicenceClaim instead (the claimed sentence takes this
        # one's place on those two cards). The automation cards, STALE_SIGNIN and the conversion cards never claim it: an automation account
        # may drive Dynamics through its API, and the others rest on activity or keep the licence question open.
        # KEEP IN LOCKSTEP with 030-NeverSignedIn.ps1.
        # The route's own evidence, for the claimed sentence ("included in this figure because <this>"): a dormant account HAS a sign-in on
        # record, so the reason is the absence of a RECENT interactive one -- the card's own lead says how long ago it was. -PriorResults: a card of
        # this file that does not claim, beside an earlier assessment that books the claim, says the licence is already included there.
        $claimReason040 = 'the account shows no recent interactive sign-in'
        $unassessedClause040 = Get-UnassessedLicenceClause -Ctx $ctx -PriorResults $priorResults

        # Bruno ask (2026-07-21): full-removal advice on a dormant account must warn when
        # the account still holds OneDrive or mailbox data. Gating idiom reused verbatim
        # from 050-NoActivity.ps1:89-97 (null-guarded, >100 MB threshold on either store,
        # GB display via [math]::Round(x/1024, 1)); OneDrive retention fact reused from
        # 155-UnlicensedData.ps1:83 (unlicensed OneDrive read-only at 60 days, archived at
        # 93 days). "IMPORTANT:" is the lead-in (not "Note:") so this text can never
        # collide with Get-HoldDisclosure's own NOTE/CAUTION keywords.
        # A valid reading belongs to this mailbox even when a later statistics request left
        # the collection stage incomplete. Zero confirms a provisioned archive.
        $archiveReading040 = Get-ArchiveSizeReading -Ctx $ctx
        $archiveProvisioned040 = ($archiveReading040.Measured -or $ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active' -or $ctx.HasCrossPremisesArchive)
        $archiveDisplay040 = ''
        if ($archiveReading040.Measured) {
            if ($archiveReading040.Mb -eq 0) { $archiveDisplay040 = '0 MB (provisioned)' }
            elseif ($archiveReading040.Mb -ge 1024) { $archiveDisplay040 = "$([math]::Round($archiveReading040.Mb / 1024, 1)) GB" }
            else { $archiveDisplay040 = "$([math]::Round($archiveReading040.Mb, 1)) MB" }
        }
        $archiveRetentionFact040 = if ($archiveReading040.Measured) { " Archive: $archiveDisplay040." } elseif ($archiveProvisioned040) { ' A provisioned archive was detected, but its used size was not measured.' } else { '' }
        $hasMbBackupData = ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 100)
        $hasOdBackupData = ($null -ne $ctx.ODStorageMB -and $ctx.ODStorageMB -gt 100)
        $dataBackupNote = ""
        $archiveHasContent040 = ($archiveReading040.Measured -and $archiveReading040.Mb -gt 0)
        if ($hasMbBackupData -or $hasOdBackupData -or $archiveHasContent040) {
            $backupParts = @()
            if ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 0) { $backupParts += "mailbox: $([math]::Round($ctx.MailboxSizeMB / 1024, 1)) GB" }
            if ($null -ne $ctx.ODStorageMB -and $ctx.ODStorageMB -gt 0) { $backupParts += "OneDrive: $([math]::Round($ctx.ODStorageMB / 1024, 1)) GB" }
            if ($archiveHasContent040) { $backupParts += "archive: $archiveDisplay040" }
            if ($backupParts.Count -gt 0) {
                $odSuffix = if ($hasOdBackupData) { "; $(Get-UnlicensedOneDriveRetentionFact)." } else { "." }
                $dataBackupNote = " IMPORTANT: this account has data ($($backupParts -join ', ')) -- back up or migrate this content before removing the license$odSuffix"
                if ($archiveReading040.Measured -and -not $archiveHasContent040) {
                    $dataBackupNote += $archiveRetentionFact040
                }
            }
        } elseif ($archiveReading040.Measured) {
            $dataBackupNote = " IMPORTANT: this account has a provisioned archive measured at $archiveDisplay040. Verify its archive entitlement before removing the license."
        }
        if ($archiveProvisioned040 -and -not $archiveReading040.Measured) {
            $dataBackupNote += ' IMPORTANT: a provisioned archive was detected, but its used size was not measured. Verify the archive contents before removing the license.'
        }

        # Audit finding 37: asked once for the arms below that remove the licenses, and once for the arms whose proposal keeps
        # the mailbox or its work running (a conversion, an automation account): those are never dead.
        $dlpGate040     = Get-LoaRemovalGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($ctx.SkuList)
        $dlpGateStays040 = Get-LoaRemovalGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($ctx.SkuList) -StaysInUse
        # SHARED_MBX_CANDIDATE preserves the mailbox via conversion -- only OneDrive is at
        # risk from the license removal, so its sub-tag branches below get this OneDrive-only
        # variant instead of $dataBackupNote (which would wrongly imply the mailbox is at risk too).
        $odConversionNote = ""
        if ($hasOdBackupData) {
            $odGB = [math]::Round($ctx.ODStorageMB / 1024, 1)
            $odConversionNote = " IMPORTANT: the mailbox is preserved by conversion, but this account's OneDrive has data ($odGB GB) -- back up or migrate this content before removing the license; $(Get-UnlicensedOneDriveRetentionFact)."
        }

        # run-review item D: both AUTOMATION_ACCOUNT card families share one skeleton
        # ([1] headline -> [2] NI citation -> [3] in-window workload summary -> [4] evidence
        # -> [5]/[6] conclusion+advisory -> [7] suffixes). PR S3 compacted slots [2] and [5]
        # without changing that order: the NI-recency family renders [2] as a CLAUSE of [1]
        # ($niCiteClause040) because it carries $workloadHistoryNote as an extra evidence
        # slot, and the verdict-Automation family drops [5] whenever $ctx.NiEvidence already
        # states the reading ($autoReading040). Both still say every fact once.
        # $rpDays and $wlSummary are hoisted
        # above the interactive-activity branch so the NI-recency AUTOMATION_ACCOUNT sub-tag
        # (which fires in the truly-dormant path) can render section [3] too -- its all-zero
        # counters are informative there ("Workload activity (last 90d): 0 emails sent, ...").
        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        # Task C10 (PR C, 2026-07-24, item 29): identity-class SKUs (Entra P1/P2, EMS, ITP
        # -- Helpers.psm1 Test-IdentityOnlyLicenseStack, single source of truth extracted
        # from 050-NoActivity's identical guard) grant no Exchange/Teams/OneDrive/SharePoint
        # workload, so the "0 emails sent, 0 received, Teams 0, ..." line below just
        # restates what the license already guarantees for a user with none of those
        # services. Additionally gated on -not HasAnyActivity (not identity-only alone):
        # Test-IdentityOnlyLicenseStack only inspects PAID SkuList entries, so a
        # paid-identity-only stack can still show real measured activity via a co-held FREE
        # workload-granting SKU (e.g. a viral Teams grant -- 165-ViralCleanup.ps1 exists
        # precisely because this combination occurs in real tenants); without this guard the
        # override could render "no M365 workloads to measure" in the interactive-activity
        # branches below (STALE_SIGNIN, verdict-Automation), directly contradicting their
        # own headline naming the detected activity. Deliberately a STATEMENT-form if/else
        # for $freeSkuSet040, not a tail-expression assignment -- verified during this task
        # that PowerShell's pipeline unrolls an IEnumerable returned from an if/else used as
        # a tail expression (a by-design, version-independent semantic, not a bug that might
        # be fixed upstream): an empty HashSet collapses the assignment to $null, a
        # non-empty one silently degrades to Object[]. The statement form avoids that
        # capture entirely.
        # Trial ruling (owner, 2026-10-09: an unpriced trial counts as $0 / free and cannot justify a
        # paid claim): twin of 030's block. The helper reads "free" through Test-SkuRecognisedFree
        # when it is handed the catalogue, so an Entra ID P1 beside a trial is identity-only exactly
        # as it is beside an explicit 0.00 licence, and the sentence names Get-PaidSkuStack's
        # licences -- the same paid stack this file stamps as FlaggedSkus -- never the trial. No
        # catalogue (the else side) keeps the raw-set reading.
        if ($tenant -and $tenant.SkuData) {
            $freeSkuSet040 = $tenant.SkuData.FreeSkuSet
            $skuData040 = $tenant.SkuData
        } else {
            $freeSkuSet040 = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
            $skuData040 = $null
        }
        $identityOnly040 = Test-IdentityOnlyLicenseStack -SkuList $ctx.SkuList -FreeSkuSet $freeSkuSet040 -SkuData $skuData040
        if ($identityOnly040) {
            # ASSIGN first: Get-PaidSkuStack returns a leading-comma array, and piping the call nests it.
            $paidStack040 = Get-PaidSkuStack -Ctx $ctx -Tenant $tenant
            $idNames040 = ($paidStack040 | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ', '
        } else {
            $idNames040 = ''
        }
        if ($identityOnly040 -and -not $ctx.HasAnyActivity) {
            $wlSummary = " Holds only identity-class paid licenses ($idNames040) -- no M365 workloads to measure."
        } else {
            $wlSummary = " Workload activity (last ${rpDays}d): $(Get-LoaCountPhrase -Count ([int]$ctx.EmailSend) -Singular 'email' -Plural 'emails') sent, $([int]$ctx.EmailReceive) received; Teams $([int]$ctx.TeamsTotal); OneDrive $([int]$ctx.ODTotal); SharePoint $([int]$ctx.SPTotal)."
        }
        # $staleNiCite is the shared section [2] non-interactive citation used by the
        # verdict-Automation card family. Legitimately empty when no non-interactive sign-in
        # date is on record (plan-review fix #5) -- callers must not assume it is present.
        # (The STALE_SIGNIN branch keeps its own longer "background token refreshes" wording
        # in $staleNiNote below; the two serve different cards and are not merged.)
        $staleNiCite = if ($ctx.LastNonInteractiveSignIn -and $ctx.LastNonInteractiveSignIn -ne '') {
            " Last non-interactive sign-in: $($ctx.LastNonInteractiveSignIn) ($(Get-LoaCountPhrase -Count $ctx.DaysSinceNonInteractive -Singular 'day') ago)."
        } else { "" }

        # PR S3 (assessment-text plan, Task 3): $ctx.NiEvidence CLOSES with its own reading
        # of the pattern ("This pattern -- steady traffic, a narrow application set, and no
        # registered device -- is consistent with unattended automation rather than a user's
        # device.", SignInLogCollection.psm1:155), so the verdict-Automation cards below
        # restated a conclusion the sentence immediately before them had already drawn --
        # the eighth bullet on a 7-sentence budget, measured on the 20260824 reference run.
        # KEPT as the claim carrier when NiEvidence is empty: the branch gate is
        # NiSignatureVerdict -eq 'Automation' and Get-NiSignatureAssessment always emits
        # Evidence for that verdict, so this is defensive only -- but without it a caller
        # supplying the verdict alone would get a card that never states the reading at all.
        # Text-only -- Savings/Tier/Confidence unchanged on both branches.
        $autoReading040 = if ([string]::IsNullOrWhiteSpace($ctx.NiEvidence)) {
            " The activity pattern is consistent with an automation or service account operating under a user license."
        } else { "" }

        if ($hasInteractiveActivity) {
            # Build specific activity details, naming the SOURCE per channel: a bare
            # "desktop app usage" reads like Office desktop, but the two signals come from
            # independent reports -- UsesDesktop/Web/Mobile cover ONLY the five Office apps
            # (M365 Apps usage report), TeamsUses* is the Teams client (Teams device usage
            # report) -- and a Teams-only user on Windows + browser previously rendered an
            # unqualified "desktop app usage, web app usage".
            $activityDetails = [System.Collections.Generic.List[string]]::new()
            if ($ctx.UsesDesktop -or $ctx.TeamsUsesDesktop) {
                $src = @(if ($ctx.UsesDesktop) { 'Office apps' }; if ($ctx.TeamsUsesDesktop) { 'Teams' })
                [void]$activityDetails.Add("desktop app usage: $($src -join ' and ')")
            }
            if ($ctx.UsesWeb -or $ctx.TeamsUsesWeb) {
                $src = @(if ($ctx.UsesWeb) { 'Office apps' }; if ($ctx.TeamsUsesWeb) { 'Teams' })
                [void]$activityDetails.Add("web app usage: $($src -join ' and ')")
            }
            if ($ctx.UsesMobile -or $ctx.TeamsUsesMobile) {
                $src = @(if ($ctx.UsesMobile) { 'Office apps' }; if ($ctx.TeamsUsesMobile) { 'Teams' })
                [void]$activityDetails.Add("mobile app usage: $($src -join ' and ')")
            }
            # TeamsMeetingsOrganized isn't part of TeamsTotal (cubic P1) -- name it
            # explicitly, since it can be the ONLY activity signal an account has.
            if ($ctx.TeamsMeetingsOrganized -gt 0) { [void]$activityDetails.Add("organized Teams meetings") }
            # BF-PSTN: same reasoning as the two entries around it -- a desk phone or
            # reception line can be routed into this branch by PSTN activity ALONE, so the
            # card must be able to name it rather than assert activity it never identifies.
            if ($hasLivePstn040) { [void]$activityDetails.Add("PSTN call activity ($(Get-LoaCountPhrase -Count ([int]$pstn040.CallCount) -Singular 'call' -Plural 'calls') recorded)") }
            # B5: the Power BI signal routes an account into this branch too, and for a
            # report-only viewer it is the ONLY signal it has, so the card names it (the
            # shared phrase builder, so 030's list reads the same way).
            if ($hasHumanPbiSignal) { [void]$activityDetails.Add((Get-HumanPbiSignalPhrase -Ctx $ctx -Tenant $tenant)) }
            # BF-073: same reasoning one line up -- mail reads are now one of the signals that
            # routes an account into this branch, and they can be the only one it has, so the
            # card must be able to name them rather than assert activity it never identifies.
            if ($hasMailReads040) { [void]$activityDetails.Add("mailbox read activity ($(Get-LoaCountPhrase -Count ([int]$ctx.EmailRead) -Singular 'message' -Plural 'messages') read)") }
            # Audit finding 28: the calendar can be the only signal that routes the account here. Said as what the report recorded.
            if ($calendar040.Used) { [void]$activityDetails.Add("calendar activity ($(Get-LoaCalendarUsePhrase -Reading $calendar040) recorded)") }
            # Channels join on ';' -- each entry now carries its own ':' source list.
            # $rpDays / $wlSummary are hoisted above this branch (run-review item D).
            $activityStr = if ($activityDetails.Count -gt 0) { " ($($activityDetails -join '; '))" } else { "" }

            # BF-073 (cubic r1, P1): the mail-read term belongs in this gate, not only in the
            # branch-selecting flag above. BF-073 admitted reads as evidence that an account is
            # in use -- and then this branch discarded that evidence and booked the full
            # AnnualCost at Tier 1 anyway, on a card whose whole claim is that the account is a
            # machine. A dormant non-admin with EmailRead > 0, an 'Automation' NI verdict and no
            # human Teams signal is exactly the shape that reached it.
            # Gated identically to $hasHumanTeamsSignal, and for the identical reason: opening
            # mail is a human action the automation verdict cannot explain away. The whole
            # branch is gated (not just its non-admin leg) because the admin leg asserts the
            # same "consistent with an automation or service account" reading, which a read
            # falsifies whether or not money moves.
            # Falling through lands on STALE_SIGNIN -- Tier 2, Savings 0 -- whose $activityStr
            # already names "mailbox read activity" (BF-073 added it above), so the read is
            # both the reason the card changed and visible on the card. $clearlyActive stays
            # read-blind by design, so a read-only account is not suppressed there either.
            # BF-PSTN: -not $hasLivePstn040 is LOAD-BEARING. Before the PSTN fold above, a
            # receive-only dormant account had $hasInteractiveActivity false and never
            # reached this branch at all; the fold newly routes it here, and this arm books
            # full AnnualCost at Tier 1 for a non-admin. Without this conjunct the fix would
            # simply rebook the seat it just released, under a different tag.
            # B5: -not $hasHumanPbiSignal has the same standing as the Teams term -- a person
            # opening reports is direct evidence the automation verdict cannot explain away,
            # and without it the fold above would route the seat here and this arm would
            # rebook it at Tier 1 under the verdict's own wording.
            if ($ctx.NiSignatureVerdict -eq 'Automation' -and -not $hasHumanTeamsSignal -and -not $hasMailReads040 -and -not $calendar040.Used -and -not $hasLivePstn040 -and -not $hasHumanPbiSignal) {
                # NI sign-in log evidence says this "working" account is a machine, not a
                # human riding background token refreshes -- the exact real-tenant case
                # STALE_SIGNIN was built to describe (interactive-quiet but workload-active)
                # is better explained here as an automation/service account. Fire
                # AUTOMATION_ACCOUNT instead of STALE_SIGNIN; $ctx.NiEvidence is the richer
                # superset of $staleNiNote below and replaces it in this branch. Gated on
                # -not $hasHumanTeamsSignal: a real Teams call, private chat, or organized
                # meeting is direct evidence of live human interaction that the automation
                # verdict cannot explain away (see Test-HasHumanTeamsSignal).
                $rec = [Recommendation]::new()
                $rec.Tag       = 'AUTOMATION_ACCOUNT'
                if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ VerifyHold=$hold.Demote } }
                $rec.Category  = 'Automation Account'
                $rec.Priority  = 38
                if ($ctx.IsAdmin) {
                    $adminDisplay = if ($ctx.AdminRolesDisplay) { " ($($ctx.AdminRolesDisplay))" } else { "" }
                    $rec.Text = "No interactive sign-in for $daysSinceSignIn days on admin account$adminDisplay, yet M365 workload activity continues.$staleNiCite$wlSummary$($ctx.NiEvidence)$autoReading040 Review the account's purpose, $caNiClause040, and consider whether converting to a dedicated Workload Identity is appropriate.$($hold.Suffix)"
                    $rec.Savings    = 0
                    $rec.Confidence = 'Review'
                    $rec.Tier       = 2
                } else {
                    $rec.Text = "No interactive sign-in for $daysSinceSignIn days, yet M365 workload activity continues.$staleNiCite$wlSummary$($ctx.NiEvidence)$autoReading040 Review the account's purpose and consider whether converting to a dedicated Workload Identity is appropriate.$unassessedClause040$($hold.Suffix)$dataBackupNote"
                    $rec.Savings    = $ctx.AnnualCost
                    # RC3/Task 4-consistent: this is the same AUTOMATION_ACCOUNT non-admin
                    # Tier-1 full-savings tag the hold-disclosure guard below already
                    # protects -- demote Confidence to Review on $hold.Demote (confirmed
                    # hold OR unverified EXO) so this occurrence doesn't slip through with
                    # unqualified full-confidence advice.
                    $rec.Confidence = if ($hold.Demote) { 'Review' } else { 'Medium' }
                    $rec.Tier       = 1
                    # Tier-1 stamping convention (tracker
                    # 2026-09-01-tier1-supersede-vs-partial-claim, written down at
                    # OutputWriter's Tier-1 override): whole AnnualCost, so the whole PAID
                    # stack. The admin fork above stays unstamped -- Tier 2, Savings 0, and
                    # the admin's money path is DORMANT_ADMIN, not this card. The `-gt 0`
                    # gate is the invariant (see 010:441-455); the PSTN hedge at the end of
                    # this file strips the stamp again when it zeroes a card.
                    if ($rec.Savings -gt 0) { $rec.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
                    # Hold ruling 2026-10-09: on a CONFIRMED litigation hold (Get-HoldDisclosure's Confirmed) this
                    # card still books its figure but the removal waits on the hold, so it is stamped HoldBlocked.
                    # Helpers' claim helpers (-HoldSafe) and Test-DormancyRemovalPresent -HoldSafe read the stamp
                    # for the later cards that stay actionable under the hold. An unverified hold never stamps.
                    if ($rec.Savings -gt 0 -and $hold.Confirmed) { $rec.Metadata['HoldBlocked'] = $true }
                }
                if ($dlpGateStays040.Phone.Blocked -or ($dlpGateStays040.Blocked -and -not $ctx.IsAdmin)) {
                    Set-LoaRemovalHold -Rec $rec -Gate $dlpGateStays040 -RemovedSkus @($ctx.SkuList) `
                        -Lead "No interactive sign-in for $daysSinceSignIn days, yet M365 workload activity continues.$staleNiCite$wlSummary$($ctx.NiEvidence)$autoReading040 Review the account's purpose." `
                        -Keep "$($hold.Suffix)$dataBackupNote"
                }
                $results.Add($rec)
            } else {
                # Stale sign-in but workload activity detected.
                # Option A (2026-07-22): suppress this STALE_SIGNIN hygiene card when the user
                # is CLEARLY ACTIVE -- a direct human Teams signal ($hasHumanTeamsSignal), or any
                # single workload at or above the tool's own Low-intensity bar (Invoke-M365LOA.ps1's
                # $Thresholds Low values: Exchange send+receive >= 50, Teams >= 20,
                # OneDrive >= 10, SharePoint >= 10). For such a user an old interactive sign-in is
                # a benign background-token-refresh artefact, not worth a card; the card is kept
                # only for the "marginal" set (some interactive signal, every workload below the
                # bar). This never re-enables a reclaim: this branch runs only when
                # $hasInteractiveActivity is already true, so a suppressed user never falls through
                # to the truly-dormant DORMANT/AUTOMATION_ACCOUNT full-cost path below. Thresholds
                # read raw ctx totals (not ctx.*Intensity, which the scenario unit tests do not
                # populate).
                $clearlyActive = $hasHumanTeamsSignal -or
                    ([int]$ctx.EmailSend + [int]$ctx.EmailReceive) -ge 50 -or
                    [int]$ctx.TeamsTotal -ge 20 -or
                    [int]$ctx.ODTotal -ge 10 -or
                    [int]$ctx.SPTotal -ge 10
                $rec = [Recommendation]::new()
                $rec.Tag        = 'STALE_SIGNIN'
                $rec.Category   = 'Stale Sign-In'
                # Evidence that explains the finding: an active user with no interactive
                # sign-in is riding on background token refreshes / device SSO -- show the
                # non-interactive trail so the card is self-explanatory (the truly-dormant
                # branch below already cites it; this branch did not).
                $staleNiNote = if ($ctx.LastNonInteractiveSignIn -and $ctx.LastNonInteractiveSignIn -ne '') {
                    " Last non-interactive sign-in: $($ctx.LastNonInteractiveSignIn) ($(Get-LoaCountPhrase -Count $ctx.DaysSinceNonInteractive -Singular 'day') ago) -- background token refreshes keep this account working."
                } else { "" }
                # BF-043 removed a Teams-only $automationOverrideNote here as dead code: the Teams
                # signal is the FIRST disjunct of $clearlyActive below, so the exact input that
                # filled the note also discarded the card. B5 brings the note back through the
                # shared Get-AutomationOverrideNote (030's own wording, one builder for both
                # files), and this time it CAN render: the Power BI signal is deliberately NOT
                # in $clearlyActive -- a handful of report views does not make a user "clearly
                # active" on the tool's own Low bars -- so a Pro-only viewer whose NI log read as
                # automation lands on THIS card, and the card must say why the automation
                # reading the same evidence supports elsewhere is not asserted here. The Teams
                # flag is passed too so the helper sees the whole picture; with it true the
                # card is still discarded, exactly as BF-043 recorded.
                $automationOverrideNote040 = Get-AutomationOverrideNote -Ctx $ctx -Tenant $tenant -HasHumanTeamsSignal $hasHumanTeamsSignal -HasHumanPbiSignal $hasHumanPbiSignal
                # A held automation reading gets no conversion offer below, so the card quotes the reading as the sign-in log gave it.
                if ($heldAutomation040 -and $automationOverrideNote040 -eq '') { $automationOverrideNote040 = $ctx.NiEvidence }
                $rec.Text       = "No interactive sign-in for $daysSinceSignIn days -- yet M365 workload activity was detected in the last $rpDays days$activityStr.$wlSummary$staleNiNote$automationOverrideNote040 Review whether sign-in hygiene needs attention before considering any license changes."
                $rec.Savings    = 0
                $rec.Confidence = 'Review'
                $rec.Tier       = 2
                $rec.Priority   = 45
                if ($calendarOnly040 -or $heldAutomation040) { $rec.Metadata['RemediationIneligible'] = $true }
                # The conversion mailbox receives enough mail to count as clearly active. A held one keeps this card all the same:
                # without it the account would have no card of this file, and the automation reading would be quoted nowhere.
                if (-not $clearlyActive -or $heldAutomation040) { $results.Add($rec) }
            }
        } else {
            # Truly dormant -- build base rec but defer adding until we know if a sub-tag fires
            $niNote = if ($ctx.LastNonInteractiveSignIn -and $ctx.LastNonInteractiveSignIn -ne '') {
                " Last non-interactive sign-in: $($ctx.LastNonInteractiveSignIn) ($(Get-LoaCountPhrase -Count $ctx.DaysSinceNonInteractive -Singular 'day') ago)."
            } else { "" }
            # Sign-in LOG retention is short (Entra Free 7 days, P1/P2 30 days; the 90-day
            # figure applies to risky sign-ins, not sign-in logs). The last-sign-in date here
            # comes from signInActivity.lastSignInDateTime, which is stored on the user object
            # for as long as it exists (interactive sign-ins recorded since April 2020) and is
            # the same property the Entra admin center shows. For very old dates, surface a
            # note explaining the data source so the reader doesn't distrust an accurate date.
            $retentionNote = if ([int]$daysSinceSignIn -gt 365) {
                ' Note: the last-sign-in date is stored on the account itself, not in the sign-in log, so dates older than a year remain accurate.'
            } else { '' }
            # Hold-safety disclosure guard: removing a license from a mailbox under
            # litigation hold triggers Microsoft's 30-day grace period, after which content
            # is permanently deleted -- the account remaining enabled does not change this;
            # an EXO-unverified run means the hold question itself was never checked. 010
            # and 020 enforce the same guard for their own populations (disabled accounts
            # and shared mailboxes); the SHARED_MBX_CANDIDATE sub-tag above enforces it
            # within this file. RC3: this was originally the ONLY guarded path in this
            # scenario -- the Tier-1 full-savings sub-tag branches below (AUTOMATION_ACCOUNT
            # non-admin/pattern variants, DORMANT_ADMIN) REPLACE this base rec via
            # $hasSubTag whenever they fire, discarding its hold text entirely, so a
            # hold-bound dormant admin/service account got unqualified full-confidence/
            # full-savings "reassign the license" advice with no hold warning at all.
            # Extended to all of them via the shared $hold (Get-HoldDisclosure) computed
            # once above, near the top of this scenario.
            #
            # deep-review Task 4 (2026-07-19): $removalNote is now a flat, unconditional
            # sentence -- the bespoke on-hold wording this branch used to carry ("Review
            # the hold before any license change; the license may need to remain in place
            # until it is.") collapsed into $hold.Suffix (appended at the end of
            # $baseRec.Text below), the single source of truth shared with 030/050. This is
            # a deliberate wording rebaseline: the generic "may be a candidate for removal
            # or reassignment" sentence now appears on every base DORMANT rec regardless of
            # hold state, with $hold.Suffix carrying the hold-specific CAUTION/NOTE text.
            #
            # This branch keeps Savings at full annual cost (not 0, unlike 010/020's
            # no-reclaim-path branches) with Confidence demoted to 'Review': this is an ENABLED
            # account, so unlike 010's INACTIVE_HOLD path (delete a disabled account -> Inactive
            # Mailbox conversion, a concrete mechanism available today), there's no clean reclaim
            # mechanism until the hold lifts or the account later becomes a genuine offboarding
            # candidate -- see the DESIGN NOTE in 010-DisabledAccount.ps1's litigation-hold block
            # for the full rationale across all five hold-handling scenarios.
            $removalNote = " The license may be a candidate for removal or reassignment."
            # FU-R2 (2026-08-27): two new arms between the dated arm and the flat absence
            # claim, byte-identical twins with 010-DisabledAccount's $daWorkloadNote.
            # (a) RECEIVE-ONLY: the flat sentence rendered beside non-zero Exchange:
            #     Received counters on the same card (Exchange's last-activity date tracks
            #     sends and reads, NOT passive receipt, so a receive-only mailbox
            #     legitimately has counters and no date) -- say what was measured instead
            #     of a bare absence a sibling segment's counter flatly contradicts. The
            #     clause only renders on a MEASURED non-zero (a failed emailActivity
            #     download leaves EmailReceive 0), never on unmeasured data.
            # (b) NO CLOUD MAILBOX: naming Exchange among the checked workloads on an
            #     account whose mailbox the cloud usage reports structurally cannot see is
            #     the PR #140 "a re-run will not change that" class -- rescope to the
            #     cloud-side workloads and state the email-report scope fact.
            #     Test-NoCloudMailbox is location-only BY DESIGN here: report visibility
            #     is a location question, so the cross-premises-archive carve-out (a HOLD
            #     question) is deliberately not applied. Positive-form: 'Unknown' fails
            #     closed to the flat arm.
            # ARM ORDER is load-bearing: receive outranks no-cloud so a migration-window
            # account with residual measured counters gets the measured-counters reading
            # rather than a "cannot be measured" claim beside visible counters.
            $workloadHistoryNote = if ($ctx.MissingDataSources -contains 'ActiveUserDetail') {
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
            $baseRec = [Recommendation]::new()
            # The Dynamics 365 sentence rides the card that books: a non-admin's base card is Tier 1 at the account's cost and CLAIMS the
            # licence (Add-UnassessedLicenceClaim, below: the figure, the stamp and the sentence are decided together, and the Text is
            # written last); an admin's is Tier 2 at Savings 0 (DORMANT_ADMIN carries the admin's money) and quotes no figure.
            $baseRec.Savings    = if ($ctx.IsAdmin) { [decimal]0 } else { $ctx.AnnualCost }
            $baseRec.Confidence = if ($hold.Demote) { 'Review' } else { 'High' }
            if ($tenant -and $tenant['IncludeAssessmentText']) { $baseRec.Metadata.Presentation = @{ VerifyHold=$hold.Demote } }
            # Tier is admin-aware (D5 checkpoint, 2026-07-21): an admin's base DORMANT card
            # deliberately books NO savings -- the admin's money path is the DORMANT_ADMIN
            # sub-tag, not this base card (Task C4, 2026-07-25, later removed the base card's
            # own "Annual cost: EUR..." bullet entirely, for admin and non-admin alike, as a
            # duplicate of the card header -- unrelated to this Tier/Savings split). At
            # Tier 1 the OutputWriter Tier-1 fallback would book the full AnnualCost this card
            # never claims (Savings is already 0 for admins). Tier 2 keeps the rec out of that
            # override so the money column matches the card (admins book 0 here). Non-admin is
            # unchanged: Tier 1, Savings = AnnualCost (a genuine full-removal reclaim).
            # Since 2026-10-01 DORMANT_ADMIN takes every such admin (received mail included), so
            # the admin leg here is left only where a recent non-interactive sign-in shows the
            # account still refreshing tokens -- where the automation review books nothing either --
            # and for a Directory Synchronization Accounts holder that receives mail.
            $baseRec.Tier       = if ($ctx.IsAdmin) { 2 } else { 1 }
            # Tier-1 stamping convention -- and the `-gt 0` gate does the admin split for
            # free here: Savings is already 0 for an admin (the ternary above), so only the
            # non-admin Tier-1 leg carries a claim, which is exactly the leg that books the
            # whole AnnualCost.
            if ($baseRec.Savings -gt 0) { $baseRec.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
            # THE CLAIM (a non-admin only: DORMANT_ADMIN carries the admin's money): adds the Dynamics licence's yearly price to the figure
            # (an explicit one -- a Tier-1 rec at Savings 0 would be re-inflated to the assessable cost alone by the row builder), appends
            # the licence to the stamp above (or stamps the whole paid stack plus it when the account has no assessable cost) and returns
            # the sentence that says it is in the figure. '' when the account holds no priced Dynamics licence, in which case the
            # not-claimed sentence is empty too and the card is byte-identical to before.
            $baseClaim040 = if ($ctx.IsAdmin -or $pstnUnmeasured040) { '' } else { Add-UnassessedLicenceClaim -Rec $baseRec -Ctx $ctx -SkuData $tenant.SkuData -Reason $claimReason040 }
            $baseUnassessed040 = if ($ctx.IsAdmin) { '' } elseif ($baseClaim040 -ne '') { $baseClaim040 } else { $unassessedClause040 }
            # Hold ruling 2026-10-09: on a CONFIRMED litigation hold (Get-HoldDisclosure's Confirmed) this
            # card still books its figure but the removal waits on the hold, so it is stamped HoldBlocked.
            # Helpers' claim helpers (-HoldSafe) and Test-DormancyRemovalPresent -HoldSafe read the stamp
            # for the later cards that stay actionable under the hold. An unverified hold never stamps.
            # After the claim: a non-admin whose only licence is a Dynamics one books its figure only through it.
            if ($baseRec.Savings -gt 0 -and $hold.Confirmed) { $baseRec.Metadata['HoldBlocked'] = $true }
            # NiEvidence is only appended when the NI-signature verdict is UserDevice --
            # that fall-through path (below) reuses this same base rec and needs the
            # evidence to explain why the account still reads as dormant. Any other
            # verdict (Inconclusive, Automation, or unqueried '') must NOT leak evidence
            # text into this base rec: an Automation verdict contradicts a "dormant, full
            # savings" card outright, and an Inconclusive/unqueried verdict has nothing to
            # add here -- both would otherwise land on the receive-only-below-thresholds
            # shape (HasAnyActivity true blocks every sub-tag except DORMANT_ADMIN on an admin
            # without a recent non-interactive sign-in, EmailReceive below the
            # SHARED_MBX_CANDIDATE gate) and on licensed dormant guests (IsGuest blocks the
            # AUTOMATION_ACCOUNT sub-tag), breaking the byte-identical-to-master contract.
            $baseRec.Text       = "No interactive sign-in for $daysSinceSignIn days (flagged at ${inactiveDays}+ days of inactivity).$niNote$removalNote$policyWarning$retentionNote$workloadHistoryNote$(if ($ctx.NiSignatureVerdict -eq 'UserDevice') { $ctx.NiEvidence } else { '' })$baseUnassessed040$($hold.Suffix)$dataBackupNote"
        }

        # Sub-tag detection -- more specific finding replaces the generic DORMANT base.
        # NOTE: device-class kiosk accounts (DEVICE_ACCOUNT) are now handled by
        # 028-DeviceAccount.ps1, which runs before this scenario. The early-exit
        # at the top of Evaluate suppresses the dormant flow when 028 already fired.
        $hasSubTag = $false

        # BF-005 (2026-08-14): this reset -- and every sub-tag branch below it -- sits
        # OUTSIDE the if/else on $hasInteractiveActivity above, so it runs for interactive
        # and truly-dormant accounts alike. The two AUTOMATION_ACCOUNT branches gate on `-not
        # $ctx.HasAnyActivity` (DORMANT_ADMIN did too until 2026-10-01; it now accepts received
        # mail on purpose, and reads $noHumanInteraction only to keep a Directory Synchronization
        # Accounts holder that receives mail off its card -- see its branch), and
        # HasAnyActivity (UserContext.psm1:710) sums
        # Email/Teams/OneDrive/SharePoint totals plus the device-usage flags -- it never
        # references TeamsMeetingsOrganized. PR #92 folded that signal into
        # $hasInteractiveActivity (via Test-HasHumanTeamsSignal) but not into
        # HasAnyActivity, so an account whose ONLY workload signal is an organized Teams
        # meeting still reached these branches and collected a Tier-1 reclaim at its FULL
        # annual licence cost -- on exactly the human-interaction evidence the guard above
        # exists to respect. Worse, PR #111's Option A suppresses the STALE_SIGNIN hygiene
        # card for that same "clearly active" account, so the full-cost automation card was
        # the ONLY card it got.
        #
        # $hasInteractiveActivity is the right predicate (not HasAnyActivity): it is the
        # union of the workload counters AND the human-Teams signal, so it closes the gap
        # without weakening any existing gate. The SHARED_MBX_CANDIDATE branch further down
        # already carries this same term in $sharedMbxShape -- these three were the omission.
        # (2026-10-01: DORMANT_ADMIN now gates on -not $hasInteractiveActivity and reads this flag
        # only to keep a Directory Synchronization Accounts holder that receives mail off its card
        # -- see its branch. The two AUTOMATION_ACCOUNT branches keep it as their gate.)
        $noHumanInteraction = (-not $ctx.HasAnyActivity) -and (-not $hasInteractiveActivity)

        # Workload-history evidence for the three sub-tag branches below (AUTOMATION_ACCOUNT
        # non-admin/pattern variants, DORMANT_ADMIN) -- the first two fire only when
        # $noHumanInteraction (BF-005: zero measured Email/Teams/OneDrive/SharePoint/app-usage
        # in the report window AND no organized-meeting/call/private-chat human signal), and
        # DORMANT_ADMIN on the same evidence except that received mail is allowed (unless the
        # account holds the Directory Synchronization Accounts role). That
        # evidence is real but invisible on the card: the reviewer has
        # no way to tell "this account has never once shown a human workload signal" (a
        # genuine automation/service account fingerprint) apart from "this is a real user who
        # went dormant N months ago" (e.g. an offboarded employee whose phone still silently
        # refreshes an app token -- exactly the alternative these branches already name in
        # prose). ctx.LastWorkloadActivity surfaces whichever is true. (Batch 3 Item 4: this
        # note is now built earlier, above the base-rec assignment, so the base DORMANT rec
        # can also carry it -- $workloadHistoryNote is defined there and read here unchanged.)

        # Automation account: non-interactive sign-in recent but interactive dormant.
        # NiSignatureVerdict 'UserDevice' means the NI sign-in log itself says this is a
        # user's enrolled device/apps refreshing tokens, not automation -- exactly what
        # STALE_SIGNIN/this branch already guesses at from indirect signals, so let it fall
        # through to the base DORMANT rec below (dormancy is still real; the automation
        # label would be wrong) rather than firing this sub-tag.
        if (-not $hasSubTag -and $ctx.HasRecentNonInteractive -and $noHumanInteraction -and -not $ctx.IsGuest -and $ctx.NiSignatureVerdict -ne 'UserDevice') {
            $hasSubTag = $true
            $daysNI = $ctx.DaysSinceNonInteractive
            $lastNI = $ctx.LastNonInteractiveSignIn
            $adminDisplay = if ($ctx.AdminRolesDisplay) { " ($($ctx.AdminRolesDisplay))" } else { "" }
            # PR S3 (Task 3): the NI citation is a CLAUSE of the headline here, not its own
            # sentence. This family carries one evidence slot more than the verdict-Automation
            # family above ($workloadHistoryNote, PR #57), so with a two-sentence NiEvidence
            # and a data-backup callout it rendered EIGHT bullets against a 7-sentence budget
            # -- the two flagged live cards on the 20260824 reference run. Merging is
            # deliberately preferred to cutting: both the date and the day count survive. The
            # label is LOWERCASED here ("last non-interactive sign-in:") because it is now a
            # mid-sentence clause, not a sentence lead; the fact pins in Scenarios.Tests.ps1
            # (~:1841) use case-insensitive -Match and match either casing BY DESIGN -- the
            # verdict-Automation family's $staleNiCite keeps the capital-L own-sentence form.
            # The renderer's cleanBody turns " -- " into ", ", so this reads
            # as one bullet: "No interactive sign-in for N days, last non-interactive sign-in:
            # <date> (M days ago)." Text-only -- Savings/Tier/Confidence unchanged.
            $niCiteClause040 = " -- last non-interactive sign-in: $lastNI ($(Get-LoaCountPhrase -Count $daysNI -Singular 'day') ago)"

            $rec2 = [Recommendation]::new()
            $rec2.Tag       = 'AUTOMATION_ACCOUNT'
            if ($tenant -and $tenant['IncludeAssessmentText']) { $rec2.Metadata.Presentation = @{ VerifyHold=$hold.Demote } }
            $rec2.Category  = 'Automation Account'
            $rec2.Priority  = 38
            if ($ctx.IsAdmin) {
                $rec2.Text = "No interactive sign-in for $daysSinceSignIn days on admin account$adminDisplay$niCiteClause040.$wlSummary $(if ($ctx.NiSignatureVerdict -eq 'Automation') { $ctx.NiEvidence.TrimStart() } else { 'This may indicate a service or automation account.' }) Review the account's purpose, $caNiClause040, and consider whether converting to a dedicated Workload Identity is appropriate.$workloadHistoryNote"
                $rec2.Savings = 0
                $rec2.Confidence = 'Review'
                $rec2.Tier       = 2
            } else {
                $rec2.Text = "No interactive sign-in for $daysSinceSignIn days$niCiteClause040.$wlSummary $(if ($ctx.NiSignatureVerdict -eq 'Automation') { $ctx.NiEvidence.TrimStart() } else { 'This may indicate a service or automation account, or a device with apps refreshing tokens.' }) Review the account's purpose and consider whether converting to a dedicated Workload Identity is appropriate.$workloadHistoryNote$unassessedClause040$($hold.Suffix)$dataBackupNote"
                $rec2.Savings = $ctx.AnnualCost
                # NiSignatureVerdict 'Automation' is direct sign-in log evidence (vs. the
                # indirect NI-recency heuristic alone) -- bump Confidence to High, but
                # $hold.Demote (confirmed hold OR unverified EXO) still demotes to Review
                # same as every other Tier-1 full-savings branch in this scenario (RC3/Task 4).
                $rec2.Confidence = if ($ctx.NiSignatureVerdict -eq 'Automation') {
                    if ($hold.Demote) { 'Review' } else { 'High' }
                } else {
                    if ($hold.Demote) { 'Review' } else { 'Medium' }
                }
                $rec2.Tier       = 1
                # Tier-1 stamping convention -- whole AnnualCost, so the whole PAID stack.
                # The admin fork above stays unstamped (Tier 2, Savings 0).
                if ($rec2.Savings -gt 0) { $rec2.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
                # Hold ruling 2026-10-09: on a CONFIRMED litigation hold (Get-HoldDisclosure's Confirmed) this
                # card still books its figure but the removal waits on the hold, so it is stamped HoldBlocked.
                # Helpers' claim helpers (-HoldSafe) and Test-DormancyRemovalPresent -HoldSafe read the stamp
                # for the later cards that stay actionable under the hold. An unverified hold never stamps.
                if ($rec2.Savings -gt 0 -and $hold.Confirmed) { $rec2.Metadata['HoldBlocked'] = $true }
            }
            if ($dlpGateStays040.Phone.Blocked -or ($dlpGateStays040.Blocked -and -not $ctx.IsAdmin)) {
                Set-LoaRemovalHold -Rec $rec2 -Gate $dlpGateStays040 -RemovedSkus @($ctx.SkuList) `
                    -Lead "No interactive sign-in for $daysSinceSignIn days$niCiteClause040.$wlSummary Review the account's purpose." `
                    -Keep "$($hold.Suffix)$dataBackupNote"
            }
            $results.Add($rec2)
        # BF-103: the UPN pattern at :46 matches 'admin_' / '_admin@', so an administrator
        # whose account follows the recommended adm* naming convention matched HERE first and
        # was told to convert to a Workload Identity -- advice that is wrong for a human
        # administrator, and which suppressed the DORMANT_ADMIN branch immediately below
        # (this elseif sets $hasSubTag, and that branch requires -not $hasSubTag). The two
        # branches book the same full AnnualCost, so no figure moves; what changes is that a
        # dormant admin now gets the access-control review its own branch was written for.
        # Deliberately guards ONLY the naming-pattern path: the Directory Synchronization
        # Accounts role in the same predicate is a genuine service identity -- and, cubic r2
        # on PR #167 caught, it IS IsAdmin: "Directory Synchronization Accounts" sits in
        # SkuInventory's high-privilege role list, so a bare -not $ctx.IsAdmin term sent every
        # dir-sync account to DORMANT_ADMIN and made the role-match $patternSignal wording
        # below unreachable. The role is therefore let through explicitly; a human admin whose
        # UPN merely matches a service pattern is still excluded.
        } elseif (-not $hasSubTag -and $isServiceAccountByPattern -and ((-not $ctx.IsAdmin) -or ($ctx.AdminRoles -match 'Directory Synchronization Accounts')) -and $noHumanInteraction -and $ctx.NiSignatureVerdict -ne 'UserDevice') {
            $hasSubTag = $true
            $patternSignal = if ($ctx.AdminRoles -match 'Directory Synchronization Accounts') { "Directory Synchronization Accounts role" } else { "service account UPN pattern" }
            $rec2 = [Recommendation]::new()
            $rec2.Tag        = 'AUTOMATION_ACCOUNT'
            if ($tenant -and $tenant['IncludeAssessmentText']) { $rec2.Metadata.Presentation = @{ VerifyHold=$hold.Demote } }
            $rec2.Category   = 'Automation Account'
            $rec2.Text       = "$patternSignal detected. No interactive sign-in for $daysSinceSignIn days. Review the account's purpose and consider whether converting to a dedicated Workload Identity is appropriate.$workloadHistoryNote$unassessedClause040$($hold.Suffix)$dataBackupNote"
            $rec2.Savings    = $ctx.AnnualCost
            $rec2.Confidence = if ($hold.Demote) { 'Review' } else { 'Medium' }
            $rec2.Tier       = 1
            $rec2.Priority   = 38
            # Tier-1 stamping convention -- whole AnnualCost, so the whole PAID stack.
            if ($rec2.Savings -gt 0) { $rec2.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
            # Hold ruling 2026-10-09: on a CONFIRMED litigation hold (Get-HoldDisclosure's Confirmed) this
            # card still books its figure but the removal waits on the hold, so it is stamped HoldBlocked.
            # Helpers' claim helpers (-HoldSafe) and Test-DormancyRemovalPresent -HoldSafe read the stamp
            # for the later cards that stay actionable under the hold. An unverified hold never stamps.
            if ($rec2.Savings -gt 0 -and $hold.Confirmed) { $rec2.Metadata['HoldBlocked'] = $true }
            if ($dlpGateStays040.Blocked) {
                Set-LoaRemovalHold -Rec $rec2 -Gate $dlpGateStays040 -RemovedSkus @($ctx.SkuList) `
                    -Lead "$patternSignal detected. No interactive sign-in for $daysSinceSignIn days. Review the account's purpose." `
                    -Keep "$workloadHistoryNote$($hold.Suffix)$dataBackupNote"
            }
            $results.Add($rec2)
        # The admin's money path. It gates on -not $hasInteractiveActivity -- the base card's own
        # predicate, which treats RECEIVED mail as no use (:66-71) -- instead of requiring
        # $noHumanInteraction, whose HasAnyActivity half counts received mail (EmailTotal = Send
        # + Receive). With $noHumanInteraction an admin receiving mail and nothing else matched
        # no branch: the base card booked 0 on the premise that this one carries the money, so
        # the seat booked nothing and the summary counted no dormant admin (2026-10-01; a
        # hand-off must never be wider than its receiver). The two AUTOMATION_ACCOUNT branches
        # above keep $noHumanInteraction: theirs is a "no workload signal at all" fingerprint.
        # A Directory Synchronization Accounts holder that RECEIVES MAIL stays off this card: its
        # place is the service-account path above (BF-103), which received mail closes, so it
        # keeps the base card at 0, as before, rather than advice to remove a sync role. Without
        # mail ($noHumanInteraction) nothing changes for it: the service-account path takes it
        # first, and a UserDevice verdict -- which that path skips -- still lands here, as on master.
        } elseif (-not $hasSubTag -and $ctx.IsAdmin -and -not $hasInteractiveActivity -and -not $ctx.HasRecentNonInteractive -and
                  ($noHumanInteraction -or -not ($ctx.AdminRoles -match 'Directory Synchronization Accounts'))) {
            $hasSubTag = $true
            $adminDisplay = if ($ctx.AdminRolesDisplay) { " ($($ctx.AdminRolesDisplay))" } else { "" }
            # RC6 ord 19: DaysSinceSignIn is INTERACTIVE-only, and HasRecentNonInteractive is
            # a threshold check (not proof the non-interactive channel has been silent for the
            # SAME N days) -- the blanket "(interactive or non-interactive)" claim overstated
            # the evidence. Mirror the base DORMANT branch's $niNote pattern with the real figure.
            $adminNiNote = if ($ctx.LastNonInteractiveSignIn -and $ctx.LastNonInteractiveSignIn -ne '') {
                " Last non-interactive sign-in: $($ctx.LastNonInteractiveSignIn) ($(Get-LoaCountPhrase -Count $ctx.DaysSinceNonInteractive -Singular 'day') ago)."
            } else { " No non-interactive sign-in record found." }
            # Repo convention: never render a false EUR 0,00 -- an admin whose SKUs are
            # all free (AnnualCost 0) has no "unused license spend" to name, so that
            # money-specific fragment is gated on AnnualCost > 0 (mirrors
            # 256-ExoOnlyDowngrade's $annualCostNote/$suitePriceLabel -gt-0 gate); the
            # access-control-review advice is true either way and stays in both branches. The sentence is built below, after the claim,
            # because it quotes the figure the card books.
            # Received mail is the one thing to rule out first: an admin mailbox is a common alert
            # address. The action stays ONE sentence opening with "Consider " -- the dashboards'
            # closed advisory set (formatRecBody's isAdvisory), so the advice still closes the card
            # (test-pinned); an account with no mail keeps the original sentence byte for byte.
            $admActionClause = if ([int]$ctx.EmailReceive -gt 0) {
                " Consider removing the admin role or reassigning the license once this mailbox, which received mail in the reporting period, is confirmed not to be an alert or notification address."
            } else {
                " Consider removing the admin role or reassigning the license."
            }
            $rec2 = [Recommendation]::new()
            $rec2.Tag        = 'DORMANT_ADMIN'
            $rec2.Category   = 'Dormant Admin Review'
            $rec2.Savings    = $ctx.AnnualCost
            $rec2.Confidence = if ($hold.Demote) { 'Review' } else { 'High' }
            if ($tenant -and $tenant['IncludeAssessmentText']) { $rec2.Metadata.Presentation = @{ VerifyHold=$hold.Demote } }
            $rec2.Tier       = 1
            $rec2.Priority   = 39
            # Tier-1 stamping convention -- whole AnnualCost, so the whole PAID stack. This
            # is the admin's money path (the base DORMANT card books 0 for an admin).
            if ($rec2.Savings -gt 0) { $rec2.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
            # THE CLAIM (owner decision 2026-10-12, the second one): this card rests on sign-in evidence alone, so it claims a Dynamics 365
            # licence the account holds (see the base card above for what Add-UnassessedLicenceClaim does to the figure and the stamp).
            $adminClaim040 = if ($pstnUnmeasured040) { '' } else { Add-UnassessedLicenceClaim -Rec $rec2 -Ctx $ctx -SkuData $tenant.SkuData -Reason $claimReason040 }
            $adminUnassessed040 = if ($adminClaim040 -ne '') { $adminClaim040 } else { $unassessedClause040 }
            # Hold ruling 2026-10-09: on a CONFIRMED litigation hold (Get-HoldDisclosure's Confirmed) this
            # card still books its figure but the removal waits on the hold, so it is stamped HoldBlocked.
            # Helpers' claim helpers (-HoldSafe) and Test-DormancyRemovalPresent -HoldSafe read the stamp
            # for the later cards that stay actionable under the hold. An unverified hold never stamps.
            if ($rec2.Savings -gt 0 -and $hold.Confirmed) { $rec2.Metadata['HoldBlocked'] = $true }
            # The spend sentence quotes the card's figure, so once the claim has run it quotes the figure the row books: "included in this
            # figure" in the sentence that follows would otherwise point at an amount that does not hold the licence. On an admin whose only
            # licence is a Dynamics one it is the claimed price (a claimed card has a figure to name).
            $admSpendClause = if ($rec2.Savings -gt 0) { " This represents both unused license spend ($([char]0x20AC)$($rec2.Savings.ToString('N2', [cultureinfo]::InvariantCulture))/yr) and an opportunity to tighten access controls." } else { " This is an opportunity to tighten access controls." }
            # The Dynamics 365 sentence follows the spend sentence it qualifies (its own figure is inline there, never last and never
            # a badge): ahead of it, the spend sentence's "This" would point at the Dynamics license instead of the dormant account.
            $rec2.Text       = "Admin account$adminDisplay has not signed in interactively for $daysSinceSignIn days.$adminNiNote$admSpendClause$adminUnassessed040$admActionClause$workloadHistoryNote$($hold.Suffix)$dataBackupNote"
            if ($dlpGate040.Blocked) {
                Set-LoaRemovalHold -Rec $rec2 -Gate $dlpGate040 -RemovedSkus @($ctx.SkuList) `
                    -Lead "Admin account$adminDisplay has not signed in interactively for $daysSinceSignIn days.$adminNiNote Consider whether the admin role is still needed." `
                    -Keep "$workloadHistoryNote$($hold.Suffix)$dataBackupNote"
            }
            $results.Add($rec2)
        }

        # Sub-tag: SHARED_MBX_CANDIDATE -- a UserMailbox that behaves like a group/distribution
        # endpoint (zero outbound, significant inbound, retained content) and is dormant. The
        # right path is conversion to SharedMailbox, not blanket license removal: a shared
        # mailbox is free for <50GB and preserves the mail-routing endpoint.
        # MDO-aware: when the mailbox is in non-builtin MDO scope, conversion alone would
        # strip the mailbox of MDO P1 entitlement (license carries the entitlement, not the
        # mailbox object). Surface that trade-off in the rec text and adjust the savings
        # figure to reflect the realistic 'convert + retain MDO P1 add-on' net.
        # Litigation-hold guard: SHARED_MBX_CANDIDATE recommends "convert to free SharedMailbox"
        # which removes the user's license. Removing a license from a mailbox under litigation
        # hold triggers Microsoft's 30-day grace period, after which content is permanently
        # deleted. 010 and 020 enforce this guard explicitly; 040's sub-tag must too.
        # -not $hasInteractiveActivityExclReads: the STALE_SIGNIN branch does not set $hasSubTag, so
        # without this guard a workload-active user (Teams/OD usage, receive-only mailbox
        # shape) would get a contradictory SHARED_MBX_CANDIDATE conversion rec with full
        # AnnualCost savings on top of the STALE_SIGNIN hygiene-review rec.
        # Shape first, blockers second (2026-07-16, restructured after cubic's P1 on the
        # first draft): a plain archive gate inside the if-condition silently dropped an
        # archived distribution-shape mailbox into the generic DORMANT fallback -- Tier 1,
        # full savings, High confidence, no archive mention. The blocked variant below
        # names the blocker instead (010's DISABLED_SHARED_MAILBOX archive/size-branch
        # precedent). Archive is the RC3 two-field check; the 50 GB cap closes a
        # pre-existing gap (the gate had no upper bound, so a 60 GB mailbox got "free
        # under 50 GB" advice -- unlicensed shared mailboxes are capped at 50 GB).
        # BF-073: this one gate reads the READ-BLIND flag, and that is the whole point of the
        # split. It decides whether the mailbox is a shared-mailbox CONVERSION candidate -- a
        # distribution-shape endpoint that delegates read BY DESIGN -- so mail reads are evidence
        # FOR the conversion, not against it. (Measured on the reference run: the single account
        # matching this shape reads 1,972 of its 1,982 received messages; folding EmailRead in
        # here would delete a correct finding, which is the larger of the two errors available.)
        # 030-NeverSignedIn's twin shape gate holds the same line, for the same reason.
        $sharedMbxShape = (-not $hasSubTag -and -not $hasInteractiveActivityExclReads -and
            $conversionMailbox040 -and -not $heldAutomation040)
        $sharedMbxArchiveBlocked = ($ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active')
        $sharedMbxOversize = [decimal]$ctx.MailboxSizeMB -ge 51200

        # Task L (owner request 2026-08-28) -- KEEP IN LOCKSTEP with 030-NeverSignedIn.ps1's
        # $mailFlowRecency030. Both files call the SAME helper with the same arguments, so the
        # rendered sentence is byte-identical between the twins by construction rather than by
        # two hand-maintained copies (the drift class the S2/FU-R2 twin pins exist to catch).
        # See Get-MailboxFlowRecencyNote for why the sentence talks about a "send or read" and
        # never about mail ARRIVING: receives do not set Exchange's last-activity date.
        # SPLICE FORM: "<headline>. ${mailFlowRecency040}<next sentence>" (the helper's own
        # SPLICE CONTRACT -- trailing space, no leading space).
        $mailFlowRecency040 = Get-MailboxFlowRecencyNote -Ctx $ctx -Tenant $tenant

        if ($sharedMbxShape -and ($sharedMbxArchiveBlocked -or $sharedMbxOversize)) {
            # Blocked variant: the conversion opportunity exists but the free path does not.
            # Savings=0/Review -- the realistic net depends on whether the archive/content
            # must be retained (RC1: an unconfirmed premise is prose money, not booked money).
            # cubic P2 x2 (2026-07-16): (a) the retained license is blocker-specific -- Plan 1
            # + Archiving adds ARCHIVE capacity only and does NOT raise the 50 GB primary cap
            # (010's RC7-corrected fact: the 50->100 GB shared-mailbox bump is tied to Plan 2
            # or an E3/E5 suite), so an oversize mailbox is only ever offered Plan 2; (b) an
            # MDO-scoped mailbox cannot free the FULL cost -- mirror the unblocked branch's
            # MDO-aware alternatives (keep standalone MDO P1 = netted figure, or exclude from
            # MDO scope = full figure).
            $hasSubTag = $true
            $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
            $mbDisplay = if ([decimal]$ctx.MailboxSizeMB -ge 1024) { "$([math]::Round([decimal]$ctx.MailboxSizeMB / 1024, 1)) GB" } else { "$([int]$ctx.MailboxSizeMB) MB" }
            $blockerParts = [System.Collections.Generic.List[string]]::new()
            if ($sharedMbxArchiveBlocked) { [void]$blockerParts.Add("the mailbox has an in-place archive (an unlicensed shared mailbox cannot keep an archive)") }
            if ($sharedMbxOversize) { [void]$blockerParts.Add("the mailbox is at or over the 50 GB unlicensed shared-mailbox cap") }
            $retainedLicense = if ($sharedMbxOversize -and $sharedMbxArchiveBlocked) {
                "an Exchange Online Plan 2 license to keep both the archive and the primary-mailbox capacity entitlement (Plan 1 plus the Archiving add-on does not raise the 50 GB primary cap)"
            } elseif ($sharedMbxOversize) {
                "an Exchange Online Plan 2 license to keep the primary-mailbox capacity entitlement (Plan 1 plus the Archiving add-on does not raise the 50 GB primary cap)"
            } else {
                "an Exchange Online Plan 2$(if (-not $dlpGateStays040.DlpBlocked) { ' (or Plan 1 + Archiving add-on)' }) license to keep the archive entitlement"
            }
            $mdoP1CostB   = [decimal](Get-SkuMonthlyPrice 'ATP_ENTERPRISE')
            $mdoP1AnnualB = [math]::Round($mdoP1CostB * 12, 2)
            # Final whole-branch review FIX 4: both legs below built their reclaim figure(s)
            # directly from $ctx.AnnualCost with no -gt-0 guard -- reachable whenever a held
            # SKU has no pricing row (Get-SkuMonthlyPrice returns 0; SkuInventory's own
            # pricing-coverage warning confirms this happens on real tenants), which would
            # render a false "EUR 0,00/yr" claim. Mirrors the $admSpendClause guard one
            # clause away (this file's DORMANT_ADMIN branch) -- omit the money fragment and
            # keep a grammatically complete, honest alternative when the figure is unpriced.
            $hasPricedAnnualCostB = $ctx.AnnualCost -gt 0
            if ($ctx.MdoCoverageNonBuiltIn -and $mdoP1AnnualB -gt 0) {
                if ($hasPricedAnnualCostB) {
                    $rawNetB = [math]::Round($ctx.AnnualCost - $mdoP1AnnualB, 2)
                    $netB = if ($rawNetB -lt [decimal]0) { [decimal]0 } else { $rawNetB }
                    # PR S3 (assessment-text plan, Task 3): this clause sits INSIDE the
                    # "Option 1: review whether the retained content is still required (...)"
                    # sentence, whose fixed lead already costs 10 rendered words, so the old
                    # 35-word option pushed the sentence to 45 against a 40-word budget (S2's
                    # measurement). Compressed to 27; every fact survives -- the MDO scope
                    # fact, the standalone MDO P1 option with its price, the netted figure and
                    # the excluded-from-scope figure. KEEP BYTE-TWINNED with the same clause
                    # in 030-NeverSignedIn.ps1 (a test pins the two substrings equal).
                    # Text-only -- Savings/Tier/Confidence unchanged.
                    $reclaimOption = "if not, conversion frees about $([char]0x20AC)$($netB.ToString('N2', [cultureinfo]::InvariantCulture))/yr with a standalone Defender for O365 P1 add-on ($([char]0x20AC)$($mdoP1AnnualB.ToString('N2', [cultureinfo]::InvariantCulture))/yr) retaining MDO policy scope, or $([char]0x20AC)$($ctx.AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr if the mailbox leaves that scope"
                } else {
                    # PR S3 cubic round (twin of 030's fix): the add-on price IS known in
                    # this block ($mdoP1AnnualB -gt 0) -- the old "for either path" wording
                    # hid it and rendered 50 words. KEEP BYTE-TWINNED with 030.
                    $reclaimOption = "if not, the options are a standalone Defender for O365 P1 add-on ($([char]0x20AC)$($mdoP1AnnualB.ToString('N2', [cultureinfo]::InvariantCulture))/yr) or leaving MDO policy scope -- the held license is unpriced, so no savings figure is quoted"
                }
                $mdoRetainNote = " Note: the retain-an-Exchange-license path also requires a standalone Defender for O365 P1 add-on while the mailbox remains in MDO policy scope."
            } else {
                $reclaimOption = if ($hasPricedAnnualCostB) {
                    "if not, conversion would free approximately $([char]0x20AC)$($ctx.AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr"
                } else {
                    "if not, conversion would free the license, though current pricing data does not show an annual cost to quote"
                }
                $mdoRetainNote = ""
            }

            # PR S6 (assessment-text plan, Task 7, filed item (f) from PR S3's cubic
            # round). ctx.AnnualCost sums only the licences that HAVE a price row, so on a
            # MIXED holder (some priced, some not) every figure quoted from it covers the
            # priced subset alone. The direction is conservative -- it under-states, never
            # over-states -- and the wording already hedges with "approximately", but the
            # reader has no way to know a licence was left out of it. The read is cheap and
            # already used verbatim at 025:154, so this is a prose selector over existing
            # data rather than new plumbing. Rendered ONLY when a figure is actually quoted
            # (an unpriced-stack card quotes none) and at least one held licence is
            # unpriced. KEEP BYTE-TWINNED with the sibling file.
            # What counts as unpriced (S6 verify round, MEDIUM, then the trial ruling) -- see
            # 030's twin comment: an explicit 0.00 price row is priced-free and an unpriced
            # TRIAL counts as $0 / free (owner ruling 2026-10-09), so only a licence paid at
            # an unknown price counts: Get-LoaUnpricedPaidSkus. KEEP BYTE-TWINNED with 030.
            # The same card says what its figure leaves out whenever something is left out: the priced licenses only when an
            # unpriced one is held, and in every case the Dynamics 365 license the audit counts and does not assess. ONE carrier --
            # the note, or its else side -- so the clause is on the card exactly once. KEEP BYTE-TWINNED with 030.
            $unpricedHeldB = @(Get-LoaUnpricedPaidSkus -SkuList $ctx.SkuList -SkuData $tenant.SkuData)
            $mixedPriceNoteB = if ($hasPricedAnnualCostB -and $unpricedHeldB.Count -gt 0) {
                " The quoted figure covers this account's priced licenses only; $($unpricedHeldB.Count) held license(s) have no price on record.$unassessedClause040"
            } else { $unassessedClause040 }
            $rec2 = [Recommendation]::new()
            $rec2.Tag      = 'SHARED_MBX_CANDIDATE'
            $rec2.Category = 'Shared Mailbox Candidate'
            $rec2.Priority = 42
            # PR S2 (assessment-text plan, Task 2): "Options: X, or Y." was one sentence
            # the dashboards' splitter cannot break. Each remedy is now its own sentence.
            # KEEP BYTE-TWINNED with 030-NeverSignedIn.ps1's blocked SHARED_MBX_CANDIDATE
            # card from the blocker clause onward (a test pins the two substrings equal).
            # Text-only -- Savings/Tier/Confidence unchanged.
            $rec2.Text = "Distribution-shape mailbox -- 0 sent / $([int]$ctx.EmailReceive) received in ${rpDays}d, $mbDisplay retained, no sign-in for ${daysSinceSignIn}d. ${mailFlowRecency040}$($archiveRetentionFact040.TrimStart()) Conversion to an unlicensed shared mailbox is blocked: $($blockerParts -join '; and '). Option 1: review whether the retained content is still required ($reclaimOption). Option 2: convert while retaining $retainedLicense.$mdoRetainNote$mixedPriceNoteB"
            $rec2.Savings    = 0
            $rec2.Confidence = 'Review'
            $rec2.Tier       = 2
            # ConversionBlocked (review round on PR #249): the BLOCKED variant keeps the licence, so a
            # same-seat right-sizer (090/260) may still propose its swap; a HEDGED candidate (Savings
            # withheld, conversion still the advice -- the PSTN-unmeasured hedge below) must NOT be read
            # that way. The Savings axis cannot tell the two apart; this stamp can.
            $rec2.Metadata['ConversionBlocked'] = $true
            # Audit finding 32: while the telephone service is open the card keeps its facts and drops both options and their amounts.
            if ($dlpGateStays040.Phone.Blocked) {
                Set-LoaRemovalHold -Rec $rec2 -Gate $dlpGateStays040 -RemovedSkus @($ctx.SkuList) -Proposal 'A conversion to a shared mailbox' `
                    -Lead "Distribution-shape mailbox -- 0 sent / $([int]$ctx.EmailReceive) received in ${rpDays}d, $mbDisplay retained, no sign-in for ${daysSinceSignIn}d. ${mailFlowRecency040}$($archiveRetentionFact040.TrimStart())".TrimEnd() `
                    -Keep " The conversion is also blocked: $($blockerParts -join '; and ')."
            }
            $results.Add($rec2)
        }

        if ($sharedMbxShape -and -not $sharedMbxArchiveBlocked -and -not $sharedMbxOversize) {
            $hasSubTag = $true
            # Use explicit [decimal] to avoid double-precision FP drift on the subtraction
            # downstream (114.96 - 20.76 must equal 94.20 exactly, not 93.999...).
            $mdoP1Cost   = [decimal](Get-SkuMonthlyPrice 'ATP_ENTERPRISE')
            $mdoP1Annual = [math]::Round($mdoP1Cost * 12, 2)
            $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
            $mbDisplay = if ([decimal]$ctx.MailboxSizeMB -ge 1024) { "$([math]::Round([decimal]$ctx.MailboxSizeMB / 1024, 1)) GB" } else { "$([int]$ctx.MailboxSizeMB) MB" }
            $rec2 = [Recommendation]::new()
            $rec2.Tag      = 'SHARED_MBX_CANDIDATE'
            $rec2.Category = 'Shared Mailbox Candidate'
            $rec2.Priority = 42
            if ($ctx.MdoCoverageNonBuiltIn -and $mdoP1Annual -gt 0) {
                # Use [decimal] floor-at-zero rather than [math]::Max(0, ...) -- the
                # int 0 literal would force [math]::Max(Int32,Int32) overload binding
                # and truncate the decimal result.
                $rawNet = [math]::Round($ctx.AnnualCost - $mdoP1Annual, 2)
                $netSavings = if ($rawNet -lt [decimal]0) { [decimal]0 } else { $rawNet }
                # v0.9.177 (CodeRabbit, PR #219): a card that books no saving must never
                # speak in the booking voice -- state the cause instead (the PR #199/#200
                # zero-fork contract, and the 080 precedent of deciding the money label
                # AFTER every zeroing path). Both legs are REACHABLE on the real price
                # list, not defensive: Exchange Online Kiosk is 1.73/mo and ATP_ENTERPRISE
                # is 1.73/mo, so a Kiosk-only distribution mailbox in MDO scope nets
                # exactly 0 (reproduced), and an all-unpriced stack books 0 on both legs.
                # KEEP BYTE-TWINNED with the sibling file.
                $pathANet = if ($netSavings -gt 0) {
                    "potential net savings $([char]0x20AC)$($netSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr"
                } else {
                    "the add-on costs at least as much as the license, so this path frees nothing"
                }
                $pathBNet = if ($ctx.AnnualCost -gt 0) {
                    "potential savings $([char]0x20AC)$($ctx.AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr"
                } else {
                    "current pricing data does not show an annual cost to quote"
                }
                # The opener and both paths are ONE sentence (a colon, then a semicolon between the paths), so the dashboard shows them as one
                # bullet and the card stays within seven (owner, 2026-12-19).
                # The Dynamics 365 sentence follows Path B: the two paths are ONE unit with two inline figures and no labelled
                # money sentence, so the clause qualifies both and comes before the OneDrive callout. KEEP BYTE-TWINNED with 030.
                $rec2.Text = "Distribution-shape mailbox -- 0 sent / $([int]$ctx.EmailReceive) received in ${rpDays}d, $mbDisplay retained, no sign-in for ${daysSinceSignIn}d -- currently in MDO policy scope. ${mailFlowRecency040}${calLead040}Two paths worth considering: Path A: converting to a shared mailbox while keeping a standalone Defender for O365 P1 add-on ($([char]0x20AC)$($mdoP1Annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr) so the MDO policy remains enforceable -- $pathANet; Path B: excluding this mailbox from MDO policy scope and removing the license -- $pathBNet.$unassessedClause040$odConversionNote"
                $rec2.Savings    = $netSavings
                if ($tenant -and $tenant['IncludeAssessmentText']) { $rec2.Metadata.Presentation = @{ Alternative=$ctx.AnnualCost } }
                $rec2.Confidence = 'High'
                # Tier 2, NOT 1 (2026-07-16 fix): this branch books a NETTED figure -- at
                # Tier 1, OutputWriter's D5 rule would fall back to full AnnualCost whenever
                # the netted figure clamps to exactly 0 (exact-0 reads as unset there) and
                # would supersede any co-fired Tier-2 deltas; Tier 2 keeps the netted figure
                # summed as-is (originally the RC1 convention; same reclassification as
                # 010's MDO-swap and 125's alt-stack branches).
                $rec2.Tier       = 2
            } else {
                # v0.9.159 -- see 030-NeverSignedIn.ps1's twin comment: the trailing money
                # sentence is now lifted into the euro BADGE, so the label may only render
                # when the card books something. ctx.AnnualCost sums the PRICED licences
                # only (the fact $hasPricedAnnualCostB reads at :631 for the blocked twin),
                # so an all-unpriced stack booked 0 and still printed "EUR 0.00". Omit the
                # figure instead (232:266 / 275:210 convention). Text-only; the priced shape
                # is byte-identical. KEEP BYTE-TWINNED with 030.
                $moneyLineB = if ($ctx.AnnualCost -gt 0) {
                    " Potential annual savings: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))."
                } else { "" }
                $rec2.Text = "Distribution-shape mailbox -- 0 sent / $([int]$ctx.EmailReceive) received in ${rpDays}d, $mbDisplay retained, no sign-in for ${daysSinceSignIn}d. ${mailFlowRecency040}${calLead040}May be a candidate for conversion to a shared mailbox (free under 50 GB, primary SMTP and aliases preserved).$odConversionNote$unassessedClause040$moneyLineB"
                $rec2.Savings    = $ctx.AnnualCost
                $rec2.Confidence = 'High'
                # Tier 1: Savings == full AnnualCost here, so the override is numerically neutral.
                $rec2.Tier       = 1
                # Tier-1 stamping convention -- whole AnnualCost, so the whole PAID stack. The
                # MDO fork above stays unstamped: Tier 2, a netted figure, and it keeps a
                # standalone MDO P1 add-on on the seat rather than taking the stack away.
                if ($rec2.Savings -gt 0) { $rec2.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
            }
            if ($dlpGateStays040.Blocked) {
                Set-LoaRemovalHold -Rec $rec2 -Gate $dlpGateStays040 -RemovedSkus @($ctx.SkuList) `
                    -Lead "Distribution-shape mailbox -- 0 sent / $([int]$ctx.EmailReceive) received in ${rpDays}d, $mbDisplay retained, no sign-in for ${daysSinceSignIn}d. $mailFlowRecency040".TrimEnd() `
                    -Keep "$odConversionNote"
            }
            $results.Add($rec2)
        }

        # Only add the generic DORMANT base rec if no more specific sub-tag fired
        if ($baseRec -and -not $hasSubTag -and ($dlpGate040.Phone.Blocked -or ($dlpGate040.Blocked -and -not $ctx.IsAdmin))) {
            Set-LoaRemovalHold -Rec $baseRec -Gate $dlpGate040 -RemovedSkus @($ctx.SkuList) `
                -Lead "No interactive sign-in for $daysSinceSignIn days (flagged at ${inactiveDays}+ days of inactivity).$niNote" `
                -Keep "$policyWarning$retentionNote$workloadHistoryNote$(if ($ctx.NiSignatureVerdict -eq 'UserDevice') { $ctx.NiEvidence } else { '' })$($hold.Suffix)$dataBackupNote"
        }
        if (-not $hasSubTag -and $baseRec) { $results.Add($baseRec) }

        # BF-PSTN-UNMEASURED: Test-HasPstnEvidence returns Authoritative=$false both when
        # the PSTN log was never collected and when a Direct Routing fetch was incomplete.
        # On those runs "no call evidence" is UNMEASURED, not measured silence -- so the
        # guards above cannot fire and a live phone line reaches a full-cost reclaim.
        # Narrowed to accounts that actually hold a telephony licence: one without a phone
        # plan cannot have placed a PSTN call, so missing call data changes nothing for it.
        # Hedging every unmeasured account instead would zero 45 accounts / EUR 10,638.12
        # of dormancy reclaim on the reference run; this is 3 accounts / EUR 896.40.
        # The finding STAYS VISIBLE -- money off, Confidence to Review, cause named.
        # Tier 1 -> 2 is LOAD-BEARING: OutputWriter treats a Tier-1 rec with Savings 0 as
        # the full-AnnualCost fallback, so leaving the tier alone would book MORE, not less.
        if ($pstnUnmeasured040) {
            # Authoritative=$false has FIVE distinct causes; Get-PstnUnmeasuredCause names
            # them. Never re-inline a two-way ternary here -- collapsing them is how a card
            # ends up stating something untrue about the tenant.
            $pstnCause040 = Get-PstnUnmeasuredCause -Tenant $tenant
            foreach ($hr in $results) {
                # Savings>0 OR Tier 1. A Tier-1 rec is a REMOVAL conclusion, and it can
                # carry Savings 0 on a zero-cost stack -- PHONESYSTEM_VIRTUALUSER is priced
                # 0.00 and TEAMS_PHONE_STANDARD has no price row, so a holder of either
                # reaches a full-cost removal card booking nothing. Gating on Savings alone
                # left exactly those cards advising removal with no caveat (CodeRabbit,
                # #231). No money moves: the amount was already 0. Tier 1 -> 2 also closes
                # the D5 trap, where OutputWriter re-inflates such a rec to full cost.
                # ENUMERATE WHAT CONCLUDES NOTHING, NOT WHAT DOES. This predicate was
                # widened three times (money -> +Tier 1 -> +conversion tag) and was still
                # wrong: both ADMIN AUTOMATION_ACCOUNT cards sit at Tier 2 / Savings 0 and
                # end "consider whether converting to a dedicated Workload Identity is
                # appropriate" -- a conversion conclusion that would take the phone line
                # with it. Listing the concluding shapes will always lose that race, so
                # the default is now HEDGE and the exceptions are named.
                #
                # Both exceptions conclude nothing about the licence: ONBOARDING_WATCH says
                # "provisioned recently, give it time" and STALE_SIGNIN describes an account
                # that IS working. Both are unconditionally Savings 0, so excluding them
                # withholds nothing. A NEW tag is hedged until someone decides otherwise --
                # the safe direction, since the failure mode is a withheld saving, not a
                # booked one.
                # A card already held over the telephone service says it itself, without the removal advice this note qualifies.
                if ($hr.Tag -notin @('ONBOARDING_WATCH','STALE_SIGNIN') -and -not $hr.Metadata.ContainsKey('TeamsPhoneBlockedSkus')) {
                    $hr.Savings    = 0
                    $hr.Confidence = 'Review'
                    if ($hr.Tier -eq 1) { $hr.Tier = 2 }
                    # A "Potential annual savings:" sentence is a BOOKING CLAIM -- the
                    # renderers turn it into the euro badge, so it may only render when
                    # something is booked. Strip it rather than advertise withheld money.
                    $hr.Text = $hr.Text -replace ' Potential annual savings: \S+', ''
                    # Deliberately NOT stripping other euro figures. Only a
                    # "LABEL: EUR amount" at END of body badges -- all six
                    # extractAmount patterns are end-anchored (in M365-Heatmap.ps1),
                    # so "potential net savings EUR X/yr" and "unused license spend
                    # (EUR X/yr)" never chip. Keeping the figure as conditional prose
                    # IS the repo convention (215/150/080; the pattern-6 comment calls
                    # it "what keeps a zeroed card's figure unbadged"). A broad strip
                    # was tried and reverted: it left dangling prose on real cards
                    # ("conversion would free approximately"), and [\d.,]+ can eat a
                    # sentence period, merging two bullets (the PR #107 class).
                    $hr.Text += " NOTE: this account holds a telephony license and $pstnCause040, so whether the line is in active use could not be checked. No saving is claimed until that is confirmed, and any amounts above are shown for comparison only -- review the account's call history before acting."
                    # Tier-1 stamping convention (tracker
                    # 2026-09-01-tier1-supersede-vs-partial-claim, written down at
                    # OutputWriter's Tier-1 override): a card that has just been zeroed claims
                    # nothing, so it must not leave a claim behind. This hedge runs AFTER the
                    # arms have stamped, so stripping HERE is the only place that can keep
                    # "FlaggedSkus present implies Savings > 0" true for this file -- an
                    # arm-side gate cannot see a hedge that fires later. KEEP IN LOCKSTEP with
                    # 030-NeverSignedIn.ps1's twin of this loop.
                    if ($hr.Metadata -and $hr.Metadata.ContainsKey('FlaggedSkus')) { [void]$hr.Metadata.Remove('FlaggedSkus') }
                    # Hold ruling 2026-10-09: HoldBlocked is stamped only on a card that books, so the card
                    # this hedge has just zeroed carries no hold stamp either (it claims nothing).
                    if ($hr.Metadata -and $hr.Metadata.ContainsKey('HoldBlocked')) { [void]$hr.Metadata.Remove('HoldBlocked') }
                    # Owner decision 2026-10-12 (the second one): no Dynamics 365 claim needs taking back here. Both claiming cards in this
                    # file read $pstnUnmeasured040 and do not claim on a seat this loop zeroes, so no ClaimsUnassessedCost marker and no
                    # Dynamics figure ever reaches it. KEEP IN LOCKSTEP with 030's twin.
                }
            }
        }

        return $results.ToArray()
    }
}
