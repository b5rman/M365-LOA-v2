# 030-NeverSignedIn.ps1 - Licensed user with no sign-in record
# Source: M365-LOA.ps1 lines 6002-6025
# Detects: users with no interactive sign-in on record (sign-in data loaded).

@{
    Tag        = 'NEVER_SIGNED_IN'
    Category   = 'Never Signed In'
    Tier       = 1
    Confidence = 'High'
    Priority   = 30
    DependsOn  = @('SignInData')
    Evaluate   = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if (-not $ctx.SignInDataLoaded) { return $null }
        if ($ctx.IsDormant) { return $null }         # Dormant handles this
        if ($ctx.LastSignIn -ne "") { return $null }  # Has a sign-in record
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox) { return $null }
        if ($ctx.IsRoomOrEquipment) { return $null }
        if (-not $ctx.IsLicensed) { return $null }
        # Kiosk-shape accounts (covered by 028-DeviceAccount) auth via the device,
        # so a missing interactive sign-in record is by design, not a license-waste signal.
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }

        # New-account grace period (Bruno, 2026-07-16): an account under 60 days old with
        # no sign-in yet is normal onboarding lag, not license waste -- the triggering
        # real-tenant case was a 31-account bulk-provisioning batch (all created the same
        # day, all Entra ID P1 only, 33 days before the run) flagged at full reclaim.
        # Three bands, applying to every branch incl. the AUTOMATION_ACCOUNT pattern (a
        # weeks-old service account may still be mid-deployment):
        #   - under 30 days: fully suppressed -- provisioning lag is expected, any finding
        #     is noise (sibling precedent: 271-NeverActivated's 14-day grace)
        #   - 30-59 days: ONBOARDING_WATCH, a savings-0 informational finding -- a month
        #     of provisioned-but-untouched licenses is worth a "is the rollout on track?"
        #     conversation while there is still time to true down, and pure suppression
        #     would make the account invisible ('No Findings') between audit runs
        #   - 60+ days: normal Never Signed In assessment below
        # Only applies when the creation date is actually known -- an unknown date keeps
        # the existing ambiguous-wording treatment.
        #
        # Real-tenant finding (2026-07-19): a profiled NI-log 'Automation' verdict (steady
        # traffic, one app, 0% device-bound) is also exactly what a human's Teams client on
        # an unregistered device produces -- gates the verdict-Automation branch below on
        # the absence of direct human-interaction evidence (see Test-HasHumanTeamsSignal).
        $hasHumanTeamsSignal = Test-HasHumanTeamsSignal -TeamsCalls $ctx.TeamsCalls -TeamsPrivateMsg $ctx.TeamsPrivateMsg -TeamsMeetingsOrganized $ctx.TeamsMeetingsOrganized
        # B5 (run 20260903_100239): the Power BI activity log is the third human signal, with
        # the same standing as a Teams call -- a person opened or built reports through the
        # Authentication Broker traffic the NI profiler reads as automation. 040-Dormant's
        # twin gates carry the identical term. Fails CLOSED to $false on unmeasured data, so
        # a seat the log never measured takes exactly the arm it took before.
        $hasHumanPbiSignal = Test-HasHumanPbiSignal -Ctx $ctx
        # BF-110: this file read no Teams CLIENT signal at all -- TeamsUsesDesktop/Web/Mobile
        # come from the teamsDeviceUsage report, a DIFFERENT report from the teamsActivity
        # counters TeamsTotal sums, so a Teams lurker (client open, reads channels, posts
        # nothing, joins no meeting) has every device flag true and TeamsTotal 0. 030 was out
        # of step with its own context object here: UserContext.psm1's HasAnyActivity already
        # reads those three booleans. PR #161 widened rather than narrowed the gap by routing
        # ChromeOS onto TeamsUsesWeb -- the Uses* booleans below cover only the five Office
        # desktop/web/mobile apps and never Teams.
        #
        # Same expression as 090:10 / 091:45-48 (PR #160), TeamsPlatStr included: it is the
        # structural guard for any future platform column wired up without its own boolean,
        # not dead code. TeamsTotal and TeamsMeetingsOrganized are deliberately NOT folded in
        # here -- each consumer below already handles them (via $hasHumanTeamsSignal or its
        # own TeamsTotal term), and keeping this flag to the client axis alone is what makes
        # each call site readable as 'the axis 030 could not see'.
        $hasTeamsClientUse030 = ($ctx.TeamsUsesDesktop -or $ctx.TeamsUsesWeb -or $ctx.TeamsUsesMobile -or
                                 ($ctx.TeamsPlatStr -and $ctx.TeamsPlatStr -ne ''))
        # THE activity signal, computed ONCE and read by three gates: the onboarding band
        # immediately below, the service-name arm, and the "activity detected despite no
        # sign-in" elseif behind that arm. The first and the last were two hand-maintained copies for one PR and immediately
        # drifted -- the band mirrored only the six numeric counters and silently dropped the
        # continuation line's five (UsesDesktop/UsesWeb/UsesMobile + the two Teams flags), so
        # an in-band account whose only evidence was desktop-app or Teams-client usage was
        # still told "onboarding lag" while the tool held evidence it was in use. Three
        # reviewers read the two gates as equal because the first line of each matched.
        #
        # One variable, three readers: the equality is now STRUCTURAL, not a claim a reader has
        # to verify by eye. The two flags above are hoisted here for it -- both are pure reads
        # of ctx (Test-HasHumanTeamsSignal is a single boolean expression over three ints),
        # nothing between here and their old position consumed them, and no other ordering
        # depends on it.
        # BF-PSTN: hoisted to here, beside the other two branch-selecting flags, because it
        # has to reach EVERY money-bearing exit in this file -- not just the receive-only
        # conversion shape. A desk phone, reception line or conference-room account places
        # real PSTN calls and produces no interactive sign-in and, very often, NO MAIL AT
        # ALL, so it looks completely inactive to every counter above. Left only on the
        # conversion shape (which requires EmailReceive -gt 0), the guard never even
        # evaluated for that account and three Tier-1 full-cost exits stayed open:
        # the Automation-verdict branch, the service-account-PATTERN branch (whose regex
        # matches room_ and conf_ -- exactly how such an account is named), and the flat
        # "genuinely never signed in" branch, which books full AnnualCost at High on the
        # strongest claim this file makes. Authoritative AND HasUsage: HasUsage alone is
        # also true on the VoIP-proxy fallback (Helpers.psm1's Test-HasPstnEvidence), and a proxy must never
        # delete a finding.
        $pstn030 = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
        $hasLivePstn030 = ($pstn030.Authoritative -and $pstn030.HasUsage)
        # BF-PSTN-UNMEASURED: Authoritative=$false covers BOTH "the PSTN log was never
        # collected" and "the Direct Routing fetch was incomplete". On those runs the guards
        # above cannot fire, so a live phone line still reaches a full-cost reclaim. Narrowed
        # to accounts that actually hold a telephony licence -- one without a phone plan
        # cannot have placed a PSTN call, so missing call data changes nothing for it.
        # Hedging every unmeasured account instead would zero 45 accounts / EUR 10,638.12 of
        # dormancy reclaim on the reference run; this is 3 accounts / EUR 896.40.
        # Defined once and invoked before EACH of this file's four result returns -- unlike
        # 040 there is no single exit, and an exit that skipped the hedge would be exactly
        # the partial-coverage defect this whole change exists to close.
        # Tier 1 -> 2 is LOAD-BEARING: OutputWriter treats a Tier-1 rec with Savings 0 as the
        # full-AnnualCost fallback, so leaving the tier alone would book MORE, not less.
        $pstnUnmeasured030 = ((-not $pstn030.Authoritative) -and (Test-HoldsTelephonyLicence -SkuList $ctx.SkuList -EffectiveSkuSet $ctx.EffectiveSkuSet))
        # Authoritative=$false has FIVE distinct causes; Get-PstnUnmeasuredCause names them
        # and mirrors Test-HasPstnEvidence's gate expression for expression. Never re-inline
        # a two-way ternary here -- collapsing the causes is how a card ends up stating
        # something untrue about the tenant.
        $pstnCause030 = Get-PstnUnmeasuredCause -Tenant $tenant
        $applyPstnHedge030 = {
            param($recs)
            if (-not $pstnUnmeasured030) { return }
            foreach ($hr in $recs) {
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
                if ($hr.Tag -notin @('ONBOARDING_WATCH','STALE_SIGNIN')) {
                    $hr.Savings    = 0
                    $hr.Confidence = 'Review'
                    if ($hr.Tier -eq 1) { $hr.Tier = 2 }
                    # A "Potential annual savings:" sentence is a BOOKING CLAIM -- the
                    # renderers turn it into the euro badge, and this file's own money-line
                    # rule at :722-731 says it may only render when something is booked.
                    # Zeroing Savings while leaving the sentence would advertise money the
                    # card no longer claims.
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
                    # Where the telephone gate blocks, Invoke-Scenarios adds its sentence, which names the license; one note is enough.
                    if (-not $dlpGate030.Phone.Blocked) { $hr.Text += " NOTE: this account holds a telephony license and $pstnCause030, so whether the line is in active use could not be checked. No saving is claimed until that is confirmed, and any amounts above are shown for comparison only -- review the account's call history before acting." }
                    # Tier-1 stamping convention (tracker
                    # 2026-09-01-tier1-supersede-vs-partial-claim, written down at
                    # OutputWriter's Tier-1 override): a card that has just been zeroed
                    # claims nothing, so it must not leave a claim behind. This hedge runs
                    # AFTER the arms below have stamped, so stripping HERE is the only place
                    # that can keep "FlaggedSkus present implies Savings > 0" true for this
                    # file -- an arm-side gate cannot see a hedge that fires later.
                    if ($hr.Metadata -and $hr.Metadata.ContainsKey('FlaggedSkus')) { [void]$hr.Metadata.Remove('FlaggedSkus') }
                    # Hold ruling 2026-10-09: HoldBlocked is stamped only on a card that books, so the card
                    # this hedge has just zeroed carries no hold stamp either (it claims nothing).
                    if ($hr.Metadata -and $hr.Metadata.ContainsKey('HoldBlocked')) { [void]$hr.Metadata.Remove('HoldBlocked') }
                    # Calls could not be checked here and recorded calls keep the marker off, so the marker goes too.
                    if ($hr.Metadata -and $hr.Metadata.ContainsKey('AccountInUse')) { [void]$hr.Metadata.Remove('AccountInUse') }
                    # Owner decision 2026-10-12 (the second one): no Dynamics 365 claim needs taking back here. The flat arm, the only
                    # claiming arm in this file, reads $pstnUnmeasured030 and does not claim on a seat this loop zeroes, so no
                    # ClaimsUnassessedCost marker and no Dynamics figure ever reaches it.
                }
            }
        }
        $hasWorkloadSignal030 = ($ctx.EmailSend -gt 0 -or $ctx.EmailReceive -gt 0 -or [int]$ctx.EmailRead -gt 0 -or $ctx.TeamsTotal -gt 0 -or $ctx.ODTotal -gt 0 -or $ctx.SPTotal -gt 0 -or
                                 $ctx.UsesDesktop -or $ctx.UsesWeb -or $ctx.UsesMobile -or $hasHumanTeamsSignal -or $hasTeamsClientUse030 -or $hasLivePstn030 -or $hasHumanPbiSignal)
        # Audit finding 28: a meeting created or interacted with in the email report is use of the mailbox that none of the counters above
        # holds. ONLY a positive count is a signal here: a measured zero, a blank or invalid cell and a missing column open no branch of
        # this file. (A blank or invalid cell does hold a card this file books: Set-LoaCalendarUnreadHold, in the scenario engine.)
        # The card of the activity branch below is an advisory a remediation package may not act on (Metadata.RemediationIneligible,
        # the 01 routing contract), whichever signal opens the branch. The one exception is the onboarding window: there the card
        # becomes ONBOARDING_WATCH, which has its own package, and only a calendar-only card is marked.
        $calendar030 = Get-LoaCalendarUseReading -Ctx $ctx
        $calendarOnly030 = $calendar030.Used -and -not $hasWorkloadSignal030
        $hasWorkloadSignal030 = $hasWorkloadSignal030 -or $calendar030.Used
        # Stage 2: the conversion cards below KEEP their routing, tier, price and package beside a calendar (a shared mailbox keeps its calendar).
        # They name the counts and ask for the delegates to be confirmed first. $calLead030 splices before a sentence: it ends in a space.
        $calAdvice030 = Get-LoaCalendarConversionAdvice -Reading $calendar030
        $calLead030 = if ($calAdvice030) { "$calAdvice030 " } else { '' }

        # A2 (PR-B): the watch is a NARRATIVE -- "provisioned, not touched yet, give it time"
        # -- and measured workload activity falsifies it outright. On the 20260825 reference
        # run 1 of 3 watch rows carried 173 sent / 2,932 received / 3,617 read and was still
        # told "This is likely onboarding lag rather than license waste". So the watch is now
        # emitted only for a genuinely untouched account; an in-band account WITH activity
        # falls through to the "activity detected despite no sign-in" branch, which describes
        # what was actually observed.
        #
        # $hasWorkloadSignal030 is the SAME VARIABLE the "activity detected despite no
        # sign-in" elseif reads -- not a mirror of it, so the two can no longer disagree, and
        # a true value here structurally guarantees that gate is satisfied: such an account
        # can never reach the flat "genuinely never signed in" else, which books the full
        # annual cost. (cubic PR #204 P1: this used to be a SIX-term copy of an ELEVEN-term
        # gate, which left desktop-app and Teams-client evidence unhonoured in band.)
        #
        # The band's early return suppressed EVERY other emission in this file today,
        # deliberately, per this same comment's "applying to every branch incl. the
        # AUTOMATION_ACCOUNT pattern". Of those, four can actually be
        # reached once the return is gone -- the two Tier-1 AUTOMATION_ACCOUNT branches and the
        # two SHARED_MBX_CANDIDATE exits -- so $onboardingBand030 guards exactly those four,
        # and the ONLY change for an in-band account is watch -> activity rec: same Tier 2,
        # same Savings 0, same Review, and the emitted rec is re-stamped back to the watch's
        # own Tag / Category / Priority by the block at the FOOT of this Evaluate, so every
        # downstream guard sees exactly what it sees today. Read that block before changing
        # anything here: leaving the rec tagged NEVER_SIGNED_IN is NOT safe. Six guards
        # (081/085/095/100/130/150) key on ONBOARDING_WATCH and nothing else; their
        # NEVER_SIGNED_IN coverage comes from the SAVINGS-AWARE Test-FullCostRemovalClaimed
        # (130 from its own savings-aware tag loop at 130:51-54, which carries no
        # ONBOARDING_WATCH term at all), and a Savings-0 activity rec satisfies neither --
        # measured, that drop newly books EUR 104-352 of 095 and EUR 32-60 of 081 on a
        # 30-59-day-old account.
        $onboardingBand030 = $false
        if ("$($ctx.DaysSinceAccountCreated)" -match '^\d+$') {
            $createdDays = [int]$ctx.DaysSinceAccountCreated
            if ($createdDays -lt 30) { return $null }
            if ($createdDays -lt 60 -and $hasWorkloadSignal030) {
                $onboardingBand030 = $true
            }
            elseif ($createdDays -lt 60) {
                $watch = [Recommendation]::new()
                $watch.Tag        = 'ONBOARDING_WATCH'
                $watch.Category   = 'Onboarding Watch'
                # 9999, NOT the 270-285 informational band (cubic P2): at 274 the watch
                # outranked co-fired findings in the 275-285 band for the primary-category
                # slot (e.g. a hypothetical EXO_SHELFWARE at 275 -- now also suppressed via
                # the mirrored deference guards, but the priority must not rely on that).
                $watch.Priority   = 9999
                $watch.Text       = "Account was created $createdDays days ago (created $($ctx.AccountCreatedDate)) and has not signed in yet. This is likely onboarding lag rather than license waste -- review whether the rollout for this account is on track. The account will be assessed for reclaim once it is 60+ days old."
                $watch.Savings    = 0
                $watch.Confidence = 'Review'
                $watch.Tier       = 2
                return @($watch)
            }
        }

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # The Dynamics 365 sentence (owner decision 2026-10-12, the class rule of 2026-10-12 applied to every card that books).
        # A priced Dynamics app licence the account holds is counted in spend and never assessed, so it is in none of the figures
        # below (AnnualCost leaves it out). Get-UnassessedLicenceClause is the one sentence that says so. It is built ONCE here and
        # spliced into every card of this file that books (Savings above 0) or is Tier 1, so a card that quotes the account's cost
        # never reads as covering the whole stack. WHERE: immediately BEFORE the card's money sentence when it has one (the money
        # sentence stays last, so the euro badge still lifts the card's own figure); otherwise after the card's last descriptive
        # sentence and ahead of the hold, data-backup and OneDrive callouts. Empty, and the card byte-identical to before, on an
        # account that holds no such licence. The Savings-0 review cards (ONBOARDING_WATCH, the activity card) book nothing and
        # stay as they were; the zero-cost flat leg below carries it in its cost sentence, and the blocked conversion card in its
        # mixed-price note.
        # THE ONE EXCEPTION (owner decision 2026-10-12, the second one): the flat NEVER_SIGNED_IN removal, both legs, rests on sign-in
        # evidence alone -- the account has never signed in, so it is dead on every channel -- and CLAIMS the Dynamics 365 licence
        # through Add-UnassessedLicenceClaim instead (the claimed sentence takes this one's place on that card). The automation
        # cards, the conversion cards and the review cards above never claim it: an automation account may drive Dynamics through
        # its API, and the others rest on activity or keep the licence question open.
        # The route's own evidence, for the claimed sentence ("included in this figure because <this>"). RECORD-BASED on purpose, never "has never
        # signed in": this card's own sign-in qualifier (below) calls a missing record AMBIGUOUS on an account created before April 2020 or with no
        # creation date (a sign-in before Entra recorded them would not show), so the claim states only what is true in every branch of this file --
        # the account shows no sign-in on record. -PriorResults: a card of this file that does not claim, beside an earlier assessment that books
        # the claim, says the licence is already included there.
        $claimReason030 = 'the account shows no sign-in on record'
        $unassessedClause030 = Get-UnassessedLicenceClause -Ctx $ctx -PriorResults $priorResults

        # Bruno ask (2026-07-21): full-removal advice on a never-signed-in account must
        # warn when the account still holds OneDrive or mailbox data. Gating idiom reused
        # verbatim from 050-NoActivity.ps1:89-97 (null-guarded, >100 MB threshold on
        # either store, GB display via [math]::Round(x/1024, 1)); OneDrive retention fact
        # reused from 155-UnlicensedData.ps1:83 (unlicensed OneDrive read-only at 60 days,
        # archived at 93 days). A never-signed-in account with OneDrive data is unusual
        # (OneDrive provisions on first use) but possible via delegated/migration writes --
        # this note only renders when data exists, so it is self-gating. "IMPORTANT:"
        # is the lead-in (not "Note:") so this text can never collide with
        # Get-HoldDisclosure's own NOTE/CAUTION keywords, which several existing pinned
        # tests in this file assert the ABSENCE of on the clean (no-hold, EXO-verified) path.
        # A valid reading belongs to this mailbox even when a later statistics request left
        # the collection stage incomplete. Zero confirms a provisioned archive.
        $archiveReading030 = Get-ArchiveSizeReading -Ctx $ctx
        $archiveProvisioned030 = ($archiveReading030.Measured -or $ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active' -or $ctx.HasCrossPremisesArchive)
        $archiveDisplay030 = ''
        if ($archiveReading030.Measured) {
            if ($archiveReading030.Mb -eq 0) { $archiveDisplay030 = '0 MB (provisioned)' }
            elseif ($archiveReading030.Mb -ge 1024) { $archiveDisplay030 = "$([math]::Round($archiveReading030.Mb / 1024, 1)) GB" }
            else { $archiveDisplay030 = "$([math]::Round($archiveReading030.Mb, 1)) MB" }
        }
        $archiveRetentionFact030 = if ($archiveReading030.Measured) { " Archive: $archiveDisplay030." } elseif ($archiveProvisioned030) { ' A provisioned archive was detected, but its used size was not measured.' } else { '' }
        $hasMbBackupData = ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 100)
        $hasOdBackupData = ($null -ne $ctx.ODStorageMB -and $ctx.ODStorageMB -gt 100)
        $dataBackupNote = ""
        $archiveHasContent030 = ($archiveReading030.Measured -and $archiveReading030.Mb -gt 0)
        if ($hasMbBackupData -or $hasOdBackupData -or $archiveHasContent030) {
            $backupParts = @()
            if ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 0) { $backupParts += "mailbox: $([math]::Round($ctx.MailboxSizeMB / 1024, 1)) GB" }
            if ($null -ne $ctx.ODStorageMB -and $ctx.ODStorageMB -gt 0) { $backupParts += "OneDrive: $([math]::Round($ctx.ODStorageMB / 1024, 1)) GB" }
            if ($archiveHasContent030) { $backupParts += "archive: $archiveDisplay030" }
            if ($backupParts.Count -gt 0) {
                $odSuffix = if ($hasOdBackupData) { "; $(Get-UnlicensedOneDriveRetentionFact)." } else { "." }
                $dataBackupNote = " IMPORTANT: this account has data ($($backupParts -join ', ')) -- back up or migrate this content before removing the license$odSuffix"
                if ($archiveReading030.Measured -and -not $archiveHasContent030) {
                    $dataBackupNote += $archiveRetentionFact030
                }
            }
        } elseif ($archiveReading030.Measured) {
            $dataBackupNote = " IMPORTANT: this account has a provisioned archive measured at $archiveDisplay030. Verify its archive entitlement before removing the license."
        }
        if ($archiveProvisioned030 -and -not $archiveReading030.Measured) {
            $dataBackupNote += ' IMPORTANT: a provisioned archive was detected, but its used size was not measured. Verify the archive contents before removing the license.'
        }

        # Policy dependency note (CA/MDO) -- compact form. Only include the "(Entra P1 /
        # MDO P1 required)" suffix for capabilities the user does NOT already have via
        # their current license stack; otherwise the note misleadingly implies missing
        # entitlement (e.g., F3 + F5 Security Add-on already includes Entra P2 + MDO P2).
        # Audit finding 37: asked once for the arms below that remove the licenses, and once for the arms whose proposal keeps
        # the mailbox or its work running (a conversion, an automation account): those are never dead.
        $dlpGate030     = Get-LoaRemovalGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($ctx.SkuList)
        $dlpGateStays030 = Get-LoaRemovalGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($ctx.SkuList) -StaysInUse
        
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

        # Service account pattern detection
        $isServiceAccountByPattern = Test-LoaServiceAccount -Ctx $ctx

        # BF-110 (cubic r1, P1): $hasTeamsClientUse030 (hoisted above the grace band) is a
        # NEGATION at every site that matters -- the
        # receive-only shape gate requires -not $hasTeamsClientUse030, and the flat
        # never-signed-in branch is reached only when it is false. Read from a run where the
        # teamsDeviceUsage report was never collected, that negation is not a measured "no
        # Teams client", it is silence: all three booleans default false and TeamsPlatStr is
        # empty whether the user is a heavy Teams user or not.
        #
        # REPORT-LEVEL ONLY, which is the whole of the BF-109 lesson: a user's absence from a
        # report that DID load is a measured zero and must keep today's wording. Only the token
        # being missing from tenant.AvailableData means the axis was never measured. Same
        # source, same shape and the same sentence spirit as 090:248-252 / 091 (PR #160).
        #
        # A CAVEAT, never a suppression: the findings this file produces rest on Graph-measured
        # sign-in and mail evidence that is unaffected, so Savings/Tier/Confidence are
        # deliberately untouched -- what is disclosed is that one corroborating axis is blank.
        # Gated on HasTeamsEntitlement (EffectiveSkuSet TEAMS1, so it also honours a disabled
        # Teams service plan): an account that cannot run a Teams client at all has nothing to
        # corroborate, and printing the caveat for an identity-only or Exchange-only seat would
        # be noise about a client it could never have.
        $teamsDeviceMeasured030 = $tenant -and $tenant.ContainsKey('AvailableData') -and
                                  (@($tenant.AvailableData) -contains 'TeamsDeviceData')
        $teamsClientCaveat030 = if ($teamsDeviceMeasured030 -or -not $ctx.HasTeamsEntitlement) { "" } else {
            " The Teams device usage report was not collected for this run, so Teams desktop, web and mobile client activity could not be corroborated -- consider confirming no Teams client is in use before acting."
        }

        # Task C10 (PR C, 2026-07-24, item 29): identity-class SKUs (Entra P1/P2, EMS, ITP
        # -- Helpers.psm1 Test-IdentityOnlyLicenseStack, single source of truth extracted
        # from 050-NoActivity's identical guard) grant no Exchange/Teams/OneDrive/SharePoint
        # workload, so a "0 sent, 0 received, Teams 0, ..." activity line just restates what
        # the license already guarantees. Computed once here (identity-ness depends only on
        # ctx.SkuList/tenant SkuData, not on which branch below fires); consumed by the
        # "genuinely never signed in" branch's $activityLine below only -- fix wave 1
        # (2026-07-25) REMOVED the equivalent override from the "activity detected despite
        # no sign-in" branch, since that branch's own gate guarantees some activity was
        # found, so an identity-only zero-workloads sentence could never be honest there
        # (see the removed-override comment further down for the full analysis). Deliberately
        # a STATEMENT-form if/else for $freeSkuSet030, not a tail-expression assignment --
        # verified during this task that PowerShell's pipeline unrolls an IEnumerable
        # returned from an if/else used as a tail expression (a by-design, version-
        # independent semantic, not a bug that might be fixed upstream): an empty HashSet
        # collapses the assignment to $null, a non-empty one silently degrades to Object[].
        # The statement form avoids that capture entirely.
        # Trial ruling (owner, 2026-10-09: an unpriced trial counts as $0 / free and cannot justify a
        # paid claim): the helper reads "free" through Test-SkuRecognisedFree when it is handed the
        # catalogue, so an Entra ID P1 beside a trial is identity-only exactly as it is beside an
        # explicit 0.00 licence, and the licences the sentence names are Get-PaidSkuStack's -- the
        # same paid stack this file stamps as FlaggedSkus -- so a trial is never named as an
        # identity-class licence. No catalogue (the else side) keeps the raw-set reading.
        if ($tenant -and $tenant.SkuData) {
            $freeSkuSet030 = $tenant.SkuData.FreeSkuSet
            $skuData030 = $tenant.SkuData
        } else {
            $freeSkuSet030 = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
            $skuData030 = $null
        }
        $identityOnly030 = Test-IdentityOnlyLicenseStack -SkuList $ctx.SkuList -FreeSkuSet $freeSkuSet030 -SkuData $skuData030
        if ($identityOnly030) {
            # ASSIGN first: Get-PaidSkuStack returns a leading-comma array, and piping the call nests it.
            $paidStack030 = Get-PaidSkuStack -Ctx $ctx -Tenant $tenant
            $idNames030 = ($paidStack030 | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ', '
        } else {
            $idNames030 = ''
        }

        # -- Shared-mailbox-candidate shape (2026-07-16, real-tenant "Apple ID" finding) --
        # A never-signed-in account whose ONLY activity is receiving mail (0 sent, N
        # received, zero Teams/OneDrive/SharePoint, no app usage) behaves like a
        # receive-only endpoint: the realistic action is conversion to a shared mailbox
        # (free under 50 GB, SMTP preserved), not just "review account usage".
        # MailboxType is EXO-sourced (SkuInventory populates LkpMailboxType only when
        # EXO connected), so 'UserMailbox' here also guarantees IsLitigationHold /
        # ArchiveStatus reflect real data, not -SkipEXO defaults.
        # Blockers (same guard classes as 010/020/040): litigation hold (license removal
        # starts the 30-day destruction timer), active/provisioned archive (archive
        # requires the license), mailbox at/over the 50 GB unlicensed cap.
        # Shape first, blockers second (mirrors 040's structure after cubic's P1 on the
        # first draft): archive / 50 GB-cap blockers get a named blocked variant at the
        # full-threshold tier rather than a silent fallback.
        # cubic r2: hoisted above the verdict-Automation branch (previously computed only
        # in the activity branch below) so the Automation branch's $rcvEligible and this
        # branch's checks below share one computation instead of two hand-maintained copies.
        # BF-110: the Teams-client axis belongs in this shape gate. The shape asserts a
        # mailbox that only RECEIVES and has no other workload use, and every consumer says so
        # in prose (:393 renders "no other workload activity" verbatim) -- an open Teams client
        # falsifies that, and :351 books it at Tier 1 / full AnnualCost. Unlike EmailRead (which
        # a delegate-read shared mailbox produces BY DESIGN, so it must stay out of this gate),
        # a Teams client session means a human signed into THIS account: converting it to an
        # unlicensed shared mailbox would take that Teams client away.
        # BF-PSTN (twin of 040's guard): a desk phone or reception line places real PSTN
        # calls and generates no interactive sign-in at all, so it looks never-signed-in.
        # Test-HasPstnEvidence folds Direct Routing into its combined count, catching
        # DR-only tenants where getPstnCalls returns zero rows. Authoritative AND HasUsage:
        # HasUsage is also true on the VoIP-proxy branch (Helpers.psm1's Test-HasPstnEvidence), and a proxy
        # must never delete a finding. Conjuncted into the SHAPE so it covers all three
        # exits (blocked, money, prose) with one change.
        # A real Teams call, private chat or ORGANIZED meeting is direct human activity
        # (TeamsMeetingsOrganized is not a TeamsTotal summand -- the cubic P1 class at the
        # activity gate below), so it breaks the receive-only shape on all three exits.
        $isReceiveOnlyShape = ($ctx.EmailSend -eq 0 -and [int]$ctx.EmailReceive -gt 0 -and
                               -not $hasLivePstn030 -and
                               -not $hasHumanTeamsSignal -and
                               $ctx.TeamsTotal -eq 0 -and $ctx.ODTotal -eq 0 -and $ctx.SPTotal -eq 0 -and
                               -not $ctx.UsesDesktop -and -not $ctx.UsesWeb -and -not $ctx.UsesMobile -and
                               -not $hasTeamsClientUse030 -and
                               -not $hasHumanPbiSignal -and
                               $ctx.MailboxType -eq 'UserMailbox' -and
                               -not $ctx.IsAdmin -and
                               -not $ctx.IsLitigationHold)
        # BF-039: twin of 040:114-118. SHARED_MBX_CANDIDATE preserves the MAILBOX via conversion,
        # so the blanket $dataBackupNote would wrongly imply the mailbox is at risk too -- but the
        # OneDrive is NOT preserved when the licence is removed, and this branch's own shape gate
        # (:160) requires ODTotal -eq 0, which is OneDrive ACTIVITY. Storage is independent, so the
        # population this branch selects is precisely the one most likely to be sitting on
        # untouched OneDrive content. 040 already warned; 030's two conversion texts did not.
        $odConversionNote030 = ""
        if ($hasOdBackupData) {
            $odGB030 = [math]::Round($ctx.ODStorageMB / 1024, 1)
            $odConversionNote030 = " IMPORTANT: the mailbox is preserved by conversion, but this account's OneDrive has data ($odGB030 GB) -- back up or migrate this content before removing the license; $(Get-UnlicensedOneDriveRetentionFact)."
        }
        $rcvArchiveBlocked = ($ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active')
        $rcvOversize = [decimal]$ctx.MailboxSizeMB -ge 51200

        # Task L (owner request 2026-08-28): every distribution-shape / receive-only card
        # states how recently ANYONE sent or read from this mailbox, or names why that could
        # not be determined. The owner's literal question -- "what if most of those receives
        # landed in the past week?" -- is NOT computable (the email report carries aggregate
        # period counts, no within-window distribution), and receives do not set Exchange's
        # last-activity date at all; see Get-MailboxFlowRecencyNote's own block comment for
        # the Learn citations. Computed ONCE here so the blocked / MDO-two-path / free
        # conversion exits and the below-thresholds prose option all render the identical
        # sentence, which is also what makes 030 and 040 byte-twins here BY CONSTRUCTION
        # rather than by hand-maintained copies.
        # SPLICE FORM: "<headline>. ${mailFlowRecency030}<next sentence>" -- the helper returns
        # a trailing space and no leading one (its SPLICE CONTRACT), so the static source keeps
        # a real sentence boundary for the AssessmentTextBudget leg (b) ratchet.
        $mailFlowRecency030 = Get-MailboxFlowRecencyNote -Ctx $ctx -Tenant $tenant

        # NI-signature verdict (SignInLogCollection, Stage 3g): a profiled Automation
        # verdict is direct evidence -- it fires AUTOMATION_ACCOUNT regardless of UPN
        # pattern, and outranks the shared-mailbox conversion route (Bruno 2026-07-18:
        # converting a service account's mailbox to shared while automation still
        # authenticates against it would break the automation). The conversion option
        # stays visible in prose as the secondary route when the receive-only shape holds.
        # Gated on -not $hasHumanTeamsSignal (2026-07-19): a real Teams call, private chat,
        # or organized meeting is direct evidence the automation verdict cannot explain
        # away -- falls through to the pattern-match/activity branches below instead.
        # BF-110 (cubic r1, P1): the Teams-client term belongs in this gate too. This branch
        # returns early at Tier 1 / full AnnualCost, so BF-110's addition of
        # $hasTeamsClientUse030 to the activity branch further down was unreachable for any
        # account the automation verdict claimed first -- the fix covered the second consumer
        # and not the first. Same shape as PR #92's fix in 040-Dormant, which gated the verdict
        # branch and the activity gate together.
        # The justification is BF-110's own, stated at the receive-only shape gate above: a
        # Teams client session means a human signed into THIS account, which is direct evidence
        # the automation reading cannot explain away -- exactly the standing of a real Teams
        # call, chat or organized meeting in $hasHumanTeamsSignal.
        # Reads are deliberately NOT added alongside it, and that asymmetry is not an oversight:
        # this file's receive-only population is delegate-served and read BY DESIGN (see the
        # BF-073 note on the shape gate), and the recorded owner decision (Bruno 2026-07-18)
        # is that the verdict outranks the shared-mailbox conversion route because converting
        # a mailbox automation still authenticates against would break the automation.
        # 040-Dormant's twin gate DOES read them, because its population is not that one.
        # A2 (PR-B): $onboardingBand030 -- an in-band account never reached this branch before
        # (the band returned its watch first) and must not start reaching it now: this arm
        # books the full annual cost at Tier 1, and the grace band's own rationale explicitly
        # covers it ("a weeks-old service account may still be mid-deployment").
        # BF-PSTN: -not $hasLivePstn030 is LOAD-BEARING here. This branch runs independently
        # of $hasWorkloadSignal030, so folding PSTN into that flag alone does not reach it,
        # and its non-admin arm books full AnnualCost at Tier 1. An account with confirmed
        # call traffic is not an unused licence whatever the sign-in profiler concluded.
        # B5: -not $hasHumanPbiSignal, the twin of 040's term -- this arm books the full
        # AnnualCost at Tier 1, and a measured report view is exactly the human evidence
        # the verdict cannot explain away. The seat falls through to the activity branch
        # below, which names the views and books nothing.
        # Audit finding 28: -not $calendar030.Used, as for a mail read in 040: the verdict cannot explain away a person's meetings.
        if ($ctx.NiSignatureVerdict -eq 'Automation' -and -not $hasHumanTeamsSignal -and -not $hasTeamsClientUse030 -and -not $onboardingBand030 -and -not $hasLivePstn030 -and -not $calendar030.Used -and -not $hasHumanPbiSignal) {
            # RC-F7 (cubic r1): mirror the file's existing $patternSignal idiom below -- a
            # role match (Directory Synchronization Accounts) is not a "naming pattern", so
            # the corroboration sentence must not claim one when the role is what matched.
            $patternNote = if (-not $isServiceAccountByPattern) {
                ""
            } elseif ($ctx.AdminRoles -match 'Directory Synchronization Accounts') {
                " The account also holds the Directory Synchronization Accounts role."
            } else {
                " The account also matches a service-account naming pattern."
            }
            # RC-F3 (cubic r1): this gate was far looser than the established receive-only
            # eligibility shape used elsewhere in this file and in 040 -- it could suggest a
            # free shared-mailbox conversion for accounts with Teams/OneDrive/SharePoint/app
            # activity, non-UserMailbox types, admins, archived mailboxes, or mailboxes at/over
            # the 50 GB unlicensed cap, none of which actually qualify. Reuse the receive-only
            # shape + blockers computed above (cubic r2: this gate used to hand-duplicate that
            # shape inline; both branches now share one computation).
            $rcvEligible = ($isReceiveOnlyShape -and -not $rcvArchiveBlocked -and -not $rcvOversize)
            $rcvNote = if ($rcvEligible) {
                " If the mail flow itself must continue after the automation is migrated, conversion to a shared mailbox (free under 50 GB) is the secondary option to consider."
            } else { "" }
            # Hold-safety disclosure (adversarial review item 3, 2026-07-19): this branch
            # previously gated hold handling on $ctx.IsLitigationHold alone, the same
            # unverified-EXO gap DR-003/bonus 3 fixed on the flat branch below and Task 4
            # fixed across every 040-Dormant Tier-1 branch. Migrated onto the shared
            # Get-HoldDisclosure helper (money/hold policy: Savings stays at AnnualCost,
            # Confidence demotes to Review on either a confirmed hold or an unverified EXO
            # connection -- money is conditional/future, not zeroed).
            $hold030Verdict = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
            $rec = [Recommendation]::new()
            $rec.Tag      = 'AUTOMATION_ACCOUNT'
            $rec.Category = 'Automation Account'
            $rec.Priority = 28
            # cubic r2 (PR #167): this gate reads -not $hasTeamsClientUse030, which is false by
            # DEFAULT when the Teams device report was not collected -- so the Tier-1 verdict
            # card must carry the same unmeasured-axis caveat the flat branches (:624/:627)
            # already print. Caveat, NOT demotion: PR #160's convention for this axis -- the
            # primary evidence (the NI sign-in signature) is measured; the device report only
            # corroborates. $rcvNote (the receive-only conversion option) rides on this rec,
            # so the same append discloses it for that option too.
            $rec.Text = "No interactive sign-in on record, but the non-interactive sign-in log shows active unattended use.$($ctx.NiEvidence)$patternNote Review the account's purpose and consider converting to a dedicated Workload Identity (no user license needed).$rcvNote$teamsClientCaveat030$unassessedClause030$($hold030Verdict.Suffix)$dataBackupNote"
            $rec.Savings    = $ctx.AnnualCost
            $rec.Confidence = if ($hold030Verdict.Demote) { 'Review' } elseif ($isServiceAccountByPattern) { 'High' } else { 'Medium' }
            if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ VerifyHold=$hold030Verdict.Demote } }
            $rec.Tier       = 1
            # Tier-1 stamping convention (tracker 2026-09-01-tier1-supersede-vs-partial-claim,
            # written down at OutputWriter's Tier-1 override): Savings is the whole AnnualCost,
            # so the claim is the whole PAID stack. The `-gt 0` gate is the invariant that a
            # stamp implies a booked figure -- see 010:441-455 for why it is reachable. The
            # PSTN hedge above strips the stamp again when it zeroes this card.
            if ($rec.Savings -gt 0) { $rec.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
            # Hold ruling 2026-10-09: on a CONFIRMED litigation hold (Get-HoldDisclosure's Confirmed) this
            # card still books its figure but the removal waits on the hold, so it is stamped HoldBlocked.
            # Helpers' claim helpers (-HoldSafe) and Test-DormancyRemovalPresent -HoldSafe read the stamp
            # for the later cards that stay actionable under the hold. An unverified hold never stamps.
            if ($rec.Savings -gt 0 -and $hold030Verdict.Confirmed) { $rec.Metadata['HoldBlocked'] = $true }
            if ($dlpGateStays030.Blocked) {
                Set-LoaRemovalHold -Rec $rec -Gate $dlpGateStays030 -RemovedSkus @($ctx.SkuList) `
                    -Lead "No interactive sign-in on record, but the non-interactive sign-in log shows active unattended use.$($ctx.NiEvidence)$patternNote Review the account's purpose." `
                    -Keep "$rcvNote$teamsClientCaveat030$($hold030Verdict.Suffix)$dataBackupNote"
            }
            $results.Add($rec)
            & $applyPstnHedge030 $results; return $results.ToArray()
        }

        # A2 (PR-B): same reason as the verdict branch above -- Tier 1, full annual cost, and
        # the band suppressed it today. See $onboardingBand030's own comment at the top.
        # A name does not explain measured activity away: this arm books only an account that shows
        # none, like 040's pattern arm. $hasWorkloadSignal030 holds positives alone (mail, calendar,
        # Teams, files, apps, Power BI, recorded calls), so a blank cell or a missing report withholds
        # nothing. BF-PSTN: recorded calls are the likeliest real-world hit, because the pattern matches
        # room_ and conf_ (as well as fax@, printer@, scanner@), which is how a conference-room or
        # reception phone account is named.
        $nameArm030 = $isServiceAccountByPattern -and $ctx.NiSignatureVerdict -ne 'UserDevice' -and -not $onboardingBand030
        # Where activity withholds the arm, no package acts on the review card.
        $nameArmHeld030 = $nameArm030 -and $hasWorkloadSignal030
        # A profiled automation reading that the verdict branch above did not book keeps the conversion exits closed, whatever
        # the account is called (owner ruling 2026-07-18: converting a mailbox automation still signs in to would break it).
        # On the receive-only shape those exits need, the one thing that stands the verdict branch down is calendar use.
        # Not in the onboarding window, where those exits are closed already and the card keeps its own wording.
        $heldAutomation030 = $ctx.NiSignatureVerdict -eq 'Automation' -and -not $onboardingBand030
        if ($nameArm030 -and -not $nameArmHeld030) {
            $patternSignal = if ($ctx.AdminRoles -match 'Directory Synchronization Accounts') { "Directory Synchronization Accounts role" } else { "service account UPN pattern" }
            # Hold-safety disclosure (adversarial review item 3, 2026-07-19): mirrors the
            # verdict branch above -- migrated onto the shared Get-HoldDisclosure helper
            # instead of gating solely on $ctx.IsLitigationHold, so an unverified-EXO run
            # also demotes Confidence and discloses the gap (Savings stays conditional/future,
            # not zeroed, same as every other Tier-1 hold-guarded branch in this codebase).
            $hold030Pattern = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
            $rec = [Recommendation]::new()
            $rec.Tag      = 'AUTOMATION_ACCOUNT'
            $rec.Category = 'Automation Account'
            $rec.Priority = 28  # wins over base NEVER_SIGNED_IN (30) for primary category
            $rec.Text = "Possible automation account -- $patternSignal detected. No interactive sign-in on record. Review the account's purpose and consider converting to a dedicated Workload Identity (no user license needed).$unassessedClause030$($hold030Pattern.Suffix)$dataBackupNote"
            $rec.Savings    = $ctx.AnnualCost
            $rec.Confidence = if ($hold030Pattern.Demote) { 'Review' } else { 'Medium' }
            if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ VerifyHold=$hold030Pattern.Demote } }
            $rec.Tier       = 1
            # Tier-1 stamping convention -- whole AnnualCost, so the whole PAID stack.
            if ($rec.Savings -gt 0) { $rec.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
            # Hold ruling 2026-10-09: on a CONFIRMED litigation hold (Get-HoldDisclosure's Confirmed) this
            # card still books its figure but the removal waits on the hold, so it is stamped HoldBlocked.
            # Helpers' claim helpers (-HoldSafe) and Test-DormancyRemovalPresent -HoldSafe read the stamp
            # for the later cards that stay actionable under the hold. An unverified hold never stamps.
            if ($rec.Savings -gt 0 -and $hold030Pattern.Confirmed) { $rec.Metadata['HoldBlocked'] = $true }
            if ($dlpGateStays030.Blocked) {
                Set-LoaRemovalHold -Rec $rec -Gate $dlpGateStays030 -RemovedSkus @($ctx.SkuList) `
                    -Lead "Possible automation account -- $patternSignal detected. No interactive sign-in on record. Review the account's purpose." `
                    -Keep "$($hold030Pattern.Suffix)$dataBackupNote"
            }
            $results.Add($rec)
        } elseif ($hasWorkloadSignal030) {
            # BF-073: EmailRead is added on the same reasoning, and ONLY here. It is a separate
            # field from EmailTotal's Send + Receive sum (UserContext.psm1:177 vs :178), so an
            # account whose mailbox is demonstrably being opened -- but which neither sent nor
            # received in the window -- fell through to the else branch's "genuinely never signed
            # in" claim at Tier 1 / full AnnualCost / High. The receive-only shape gate above
            # deliberately does NOT read it: that gate decides whether this is a delegate-served
            # endpoint, and such a mailbox is read BY DESIGN, so a read there is evidence FOR the
            # conversion rather than against it (a real reference-run account reads 1,972 of its
            # 1,982 received messages and is a correct SHARED_MBX_CANDIDATE).
            # BF-110: $hasTeamsClientUse030 is added for the same reason $hasHumanTeamsSignal
            # was -- without it, an account whose only signal is a Teams client fell through to
            # the final else branch, which asserts "genuinely never signed in" and books the
            # full AnnualCost at Tier 1 / High against evidence of a live Teams session.
            # cubic P1: $hasHumanTeamsSignal is added because TeamsMeetingsOrganized is NOT
            # one of TeamsTotal's summands (UserContext.psm1) -- without it, an account whose
            # ONLY signal is an organized-but-unattended meeting fell through to the final
            # else branch's full-cost "genuinely never signed in" claim, contradicting the
            # real evidence on record.
            # RC7 self-review fix: EmailReceive was missing from this gate, so a genuinely
            # receive-only account (the exact real-tenant sample this ordinal-17 fix targets --
            # 9 sent/248 received -- ALSO has EmailSend>0, but a pure receive-only account with
            # EmailSend=0 would fall through to the else branch's stronger, unqualified
            # "genuinely never signed in" claim instead of this branch's accurate non-
            # interactive-access explanation. Receiving mail requires no sign-in either.
            # Interactive activity detected despite no sign-in record.
            $reportPeriod = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod } else { 'D90' }
            $rpd = $reportPeriod -replace '\D',''
            $activityDetails = [System.Collections.Generic.List[string]]::new()
            # RC7 ordinal 17 (bundled live-bug fix): this branch's own gate above admits
            # EmailSend/TeamsTotal/ODTotal/SPTotal as qualifying signals, but the list below
            # previously only ever populated from Uses*/app-platform flags -- a user who
            # qualified purely on workload counters (the real-tenant sample this was caught
            # on: 9 emails sent, 248 received, Teams/OneDrive/SharePoint all 0) rendered a
            # literal empty "()" here instead of naming what was actually observed.
            if ($ctx.EmailSend -gt 0 -or $ctx.EmailReceive -gt 0) {
                [void]$activityDetails.Add("email activity")
            } elseif ([int]$ctx.EmailRead -gt 0) {
                # BF-073: an account admitted by the read term alone has nothing to say in this
                # list otherwise, and an empty list renders a literal "()" (the RC7 ordinal-17
                # defect this list was rebuilt to fix). elseif, not a second entry: when mail was
                # also sent or received, "email activity" already covers the reads.
                [void]$activityDetails.Add("mailbox read activity")
            }
            # Audit finding 28: the calendar can be the only signal that brought the account here, and an empty list renders a literal "()".
            # No ',' inside the entry: the list is comma-joined, so a nested comma would read as another finding.
            if ($calendar030.Used) { [void]$activityDetails.Add("calendar activity: $(Get-LoaCalendarUsePhrase -Reading $calendar030)") }
            if ($ctx.TeamsTotal -gt 0) { [void]$activityDetails.Add("Teams activity") }
            if ($ctx.ODTotal -gt 0) { [void]$activityDetails.Add("OneDrive activity") }
            if ($ctx.SPTotal -gt 0) { [void]$activityDetails.Add("SharePoint activity") }
            if ($ctx.UsesDesktop) { [void]$activityDetails.Add("desktop app usage") }
            if ($ctx.UsesWeb) { [void]$activityDetails.Add("web app usage") }
            if ($ctx.UsesMobile) { [void]$activityDetails.Add("mobile app usage") }
            # BF-110: name the Teams client too. Uses*/UsesDesktop above cover only the five
            # Office apps, so an account admitted by the Teams-client term in this branch's own
            # gate would otherwise render an activity list that never mentions why it is here.
            # Sourced from the platform string when it has one (it names the actual platforms),
            # falling back to the booleans -- 040:495's $staleChannels carries the same
            # per-channel-source convention.
            if ($hasTeamsClientUse030) {
                $teamsClientDetail030 = if ($ctx.TeamsPlatStr -and $ctx.TeamsPlatStr -ne '') {
                    "Teams client usage: $($ctx.TeamsPlatStr)"
                } else {
                    $tcPlats030 = [System.Collections.Generic.List[string]]::new()
                    if ($ctx.TeamsUsesDesktop) { [void]$tcPlats030.Add('desktop') }
                    if ($ctx.TeamsUsesWeb)     { [void]$tcPlats030.Add('web') }
                    if ($ctx.TeamsUsesMobile)  { [void]$tcPlats030.Add('mobile') }
                    # '/' not ', ' -- this string is itself spliced into the comma-joined
                    # $activityStr below, so a nested comma would read as another finding.
                    "Teams client usage: $($tcPlats030 -join '/')"
                }
                [void]$activityDetails.Add($teamsClientDetail030)
            }
            # TeamsMeetingsOrganized isn't part of TeamsTotal (cubic P1) -- name it
            # explicitly, since it can be the ONLY activity signal an account has.
            if ($ctx.TeamsMeetingsOrganized -gt 0) { [void]$activityDetails.Add("organized Teams meetings") }
            # BF-PSTN: PSTN is now one of the signals that routes an account into this
            # branch, and for a phone-only line it is the ONLY one -- so without this the
            # card would report activity it never identifies, on an account whose every
            # other counter reads zero.
            if ($hasLivePstn030) { [void]$activityDetails.Add("PSTN call activity ($(Get-LoaCountPhrase -Count ([int]$pstn030.CallCount) -Singular 'call' -Plural 'calls') recorded)") }
            # B5: same reasoning -- the Power BI signal can be the only reason the account is
            # in this branch, so the list names it (shared phrase builder, 040 reads the same).
            if ($hasHumanPbiSignal) { [void]$activityDetails.Add((Get-HumanPbiSignalPhrase -Ctx $ctx -Tenant $tenant)) }
            $activityStr = $activityDetails -join ', '
            # Full workload summary for consultant reference. Fix wave 1 (2026-07-25): the
            # identity-only override that used to sit here was REMOVED, not merely
            # re-guarded. This elseif's own gate (above) requires at least one of
            # EmailSend/EmailReceive/TeamsTotal/ODTotal/SPTotal/UsesDesktop/UsesWeb/
            # UsesMobile/$hasHumanTeamsSignal to be true, and every one of those terms
            # except $hasHumanTeamsSignal directly forces ctx.HasAnyActivity=true
            # (UserContext.psm1's HasAnyActivity sums EmailTotal/TeamsTotal/ODTotal/SPTotal/
            # Uses*/TeamsUses*). $hasHumanTeamsSignal itself is true via TeamsCalls or
            # TeamsPrivateMsg only when TeamsTotal>0 (both are TeamsTotal summands), which
            # also forces HasAnyActivity=true. The ways to reach this branch with
            # HasAnyActivity still false are all signals HasAnyActivity structurally cannot see:
            # BF-073's EmailRead (a separate field from EmailTotal's Send+Receive sum), BF-110's
            # Teams platform STRING with no matching boolean, and TeamsMeetingsOrganized>0 alone (deliberately NOT
            # a TeamsTotal summand) -- and that is exactly the case the old
            # "-not HasAnyActivity" guard let through: $activityStr above would already be
            # naming "organized Teams meetings" as the detected activity, so "no M365
            # workloads to measure" always contradicted this same rec's own headline. The
            # guard could only ever fire in the one case that breaks it, so it is removed
            # rather than tightened further. The identity-only zeros-avoidance sentence is
            # still correct, with no guard needed, in the "genuinely never signed in" else
            # branch below, which by construction of this same elseif chain has zero
            # activity signal of any kind. (040-Dormant.ps1's sibling override never had this
            # gap -- it folds $hasHumanTeamsSignal into its own branch-selecting flag before
            # either branch runs.)
            $wlSummary = " Workload activity (last ${rpd}d): $(Get-LoaCountPhrase -Count ([int]$ctx.EmailSend) -Singular 'email' -Plural 'emails') sent, $([int]$ctx.EmailReceive) received; Teams $([int]$ctx.TeamsTotal); OneDrive $([int]$ctx.ODTotal); SharePoint $([int]$ctx.SPTotal)."

            # Receive-only shape + blockers ($isReceiveOnlyShape, $rcvArchiveBlocked,
            # $rcvOversize) are computed once, above, before the verdict-Automation branch --
            # this branch and that one now share the same computation (cubic r2 dedupe).
            $mdoP1Cost   = [decimal](Get-SkuMonthlyPrice 'ATP_ENTERPRISE')
            $mdoP1Annual = [math]::Round($mdoP1Cost * 12, 2)

            # A2 (PR-B): $onboardingBand030 keeps an in-band account out of BOTH
            # SHARED_MBX_CANDIDATE exits. This one books 0, but it returns a rec tagged
            # SHARED_MBX_CANDIDATE and nothing else, dropping NEVER_SIGNED_IN from
            # priorResults -- which would stop the ~30 downstream deference guards firing and
            # let a Tier-1 money card surface on a 30-59-day-old account. The sibling exit
            # below books real money outright. Both stay suppressed exactly as the band
            # suppressed them today; the generic activity rec at the foot of this branch still
            # names the conversion option in prose whenever the shape is clean.
            if ($isReceiveOnlyShape -and [int]$ctx.EmailReceive -gt 100 -and [decimal]$ctx.MailboxSizeMB -gt 100 -and
                ($rcvArchiveBlocked -or $rcvOversize) -and -not $onboardingBand030 -and -not $heldAutomation030) {
                # Blocked variant (twin of 040's): the conversion opportunity exists but the
                # free path does not -- name the blocker, keep money in prose (RC1).
                # cubic P2 x2 (2026-07-16, twins of 040's fix): the retained license is
                # blocker-specific (Plan 1 + Archiving does not raise the 50 GB primary cap;
                # oversize gets Plan 2 only), and an MDO-scoped mailbox gets the MDO-aware
                # reclaim alternatives instead of an overstated full-cost figure.
                $mbDisplay = if ([decimal]$ctx.MailboxSizeMB -ge 1024) { "$([math]::Round([decimal]$ctx.MailboxSizeMB / 1024, 1)) GB" } else { "$([int]$ctx.MailboxSizeMB) MB" }
                $blockerParts = [System.Collections.Generic.List[string]]::new()
                if ($rcvArchiveBlocked) { [void]$blockerParts.Add("the mailbox has an in-place archive (an unlicensed shared mailbox cannot keep an archive)") }
                if ($rcvOversize) { [void]$blockerParts.Add("the mailbox is at or over the 50 GB unlicensed shared-mailbox cap") }
                $retainedLicense = if ($rcvOversize -and $rcvArchiveBlocked) {
                    "an Exchange Online Plan 2 license to keep both the archive and the primary-mailbox capacity entitlement (Plan 1 plus the Archiving add-on does not raise the 50 GB primary cap)"
                } elseif ($rcvOversize) {
                    "an Exchange Online Plan 2 license to keep the primary-mailbox capacity entitlement (Plan 1 plus the Archiving add-on does not raise the 50 GB primary cap)"
                } else {
                    "an Exchange Online Plan 2$(if (-not $dlpGateStays030.DlpBlocked) { ' (or Plan 1 + Archiving add-on)' }) license to keep the archive entitlement"
                }
                # PR S3 (Task 3, filed item (b) from S2's Fable review): this block is the
                # BYTE TWIN of 040-Dormant.ps1's blocked-variant reclaim clause, and it was
                # missing 040's "final whole-branch review FIX 4" guard -- an unpriced held
                # SKU (Get-SkuMonthlyPrice returns 0; SkuInventory's own pricing-coverage
                # warning confirms this happens on real tenants) made it render a false
                # "would free approximately EUR 0,00/yr". S2's "KEEP BYTE-TWINNED" comment
                # covered the reshaped Option template only, not this feeder. Prose only: the
                # branch hard-sets Savings = 0 below, so no booked figure moves either way.
                $hasPricedAnnualCost030 = $ctx.AnnualCost -gt 0
                if ($ctx.MdoCoverageNonBuiltIn -and $mdoP1Annual -gt 0) {
                    if ($hasPricedAnnualCost030) {
                        $rawNetB = [math]::Round($ctx.AnnualCost - $mdoP1Annual, 2)
                        $netB = if ($rawNetB -lt [decimal]0) { [decimal]0 } else { $rawNetB }
                        # PR S3 (Task 3): compressed from 35 to 27 rendered words so the
                        # enclosing "Option 1: ... (...)" sentence fits the 40-word budget
                        # (it measured 45). Every fact survives -- MDO scope, the standalone
                        # MDO P1 option with its price, the netted figure, the
                        # excluded-from-scope figure. KEEP BYTE-TWINNED with 040.
                        $reclaimOption = "if not, conversion frees about $([char]0x20AC)$($netB.ToString('N2', [cultureinfo]::InvariantCulture))/yr with a standalone Defender for O365 P1 add-on ($([char]0x20AC)$($mdoP1Annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr) retaining MDO policy scope, or $([char]0x20AC)$($ctx.AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr if the mailbox leaves that scope"
                    } else {
                        # PR S3 cubic round: the old fallback said no cost could be quoted
                        # "for either path" while this block's own guard proves the add-on
                        # price IS known ($mdoP1Annual -gt 0) -- and it rendered a 50-word
                        # Option sentence. Now names the known add-on price and hedges only
                        # the genuinely unpriced held license; 39 rendered words in the
                        # Option wrapper. KEEP BYTE-TWINNED with 040.
                        $reclaimOption = "if not, the options are a standalone Defender for O365 P1 add-on ($([char]0x20AC)$($mdoP1Annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr) or leaving MDO policy scope -- the held license is unpriced, so no savings figure is quoted"
                    }
                    $mdoRetainNote = " Note: the retain-an-Exchange-license path also requires a standalone Defender for O365 P1 add-on while the mailbox remains in MDO policy scope."
                } else {
                    $reclaimOption = if ($hasPricedAnnualCost030) {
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
                # unpriced. WHAT COUNTS AS UNPRICED (S6 verify round, MEDIUM, then the trial
                # ruling): Get-SkuMonthlyPrice returns 0 for a missing row AND for an explicit
                # 0.00 row -- a deliberately free product (TEAMS_EXPLORATORY, FLOW_FREE, ...) HAS
                # a price on record and costs nothing, so counting it here told the reader
                # unaccounted spend exists. Owner ruling 2026-10-09: an unpriced TRIAL counts as
                # $0 / free too, so it is no spend the quoted figure leaves out. Only a licence
                # that is paid at an unknown price counts: Get-LoaUnpricedPaidSkus, the helper
                # this file's never-signed-in leg reads for the same question (price not above
                # zero and not Test-SkuRecognisedFree). KEEP BYTE-TWINNED with the sibling file.
                # The same card says what its figure leaves out whenever something is left out: the priced licenses only when an
                # unpriced one is held, and in every case the Dynamics 365 license the audit counts and does not assess. ONE carrier --
                # the note, or its else side -- so the clause is on the card exactly once. KEEP BYTE-TWINNED with the sibling file.
                $unpricedHeld030 = @(Get-LoaUnpricedPaidSkus -SkuList $ctx.SkuList -SkuData $tenant.SkuData)
                $mixedPriceNote030 = if ($hasPricedAnnualCost030 -and $unpricedHeld030.Count -gt 0) {
                    " The quoted figure covers this account's priced licenses only; $($unpricedHeld030.Count) held license(s) have no price on record.$unassessedClause030"
                } else { $unassessedClause030 }
                $rec = [Recommendation]::new()
                $rec.Tag      = 'SHARED_MBX_CANDIDATE'
                $rec.Category = 'Shared Mailbox Candidate'
                $rec.Priority = 42
                # PR S2 (assessment-text plan, Task 2): the trailing "Options: X, or Y."
                # was one sentence the dashboards' splitter cannot break, so both remedies
                # rendered as a single oversized bullet. Each is now its own sentence.
                # KEEP BYTE-TWINNED with 040-Dormant.ps1's blocked SHARED_MBX_CANDIDATE
                # card from the blocker clause onward (a test pins the two substrings
                # equal). Text-only -- Savings/Tier/Confidence unchanged.
                $rec.Text = "Distribution-shape mailbox -- 0 sent / $([int]$ctx.EmailReceive) received in ${rpd}d, $mbDisplay retained, and no interactive sign-in on record. ${mailFlowRecency030}$($archiveRetentionFact030.TrimStart()) Conversion to an unlicensed shared mailbox is blocked: $($blockerParts -join '; and '). Option 1: review whether the retained content is still required ($reclaimOption). Option 2: convert while retaining $retainedLicense.$mdoRetainNote$mixedPriceNote030"
                $rec.Savings    = 0
                $rec.Confidence = 'Review'
                $rec.Tier       = 2
                # ConversionBlocked (review round on PR #249): the BLOCKED variant keeps the licence, so a
                # same-seat right-sizer (090/260) may still propose its swap; a HEDGED candidate (Savings
                # withheld, conversion still the advice -- the PSTN-unmeasured hedge below) must NOT be read
                # that way. The Savings axis cannot tell the two apart; this stamp can.
                $rec.Metadata['ConversionBlocked'] = $true
                # Audit finding 32: while the telephone service is open the card keeps its facts and drops both options and their amounts.
                if ($dlpGateStays030.Phone.Blocked) {
                    Set-LoaRemovalHold -Rec $rec -Gate $dlpGateStays030 -RemovedSkus @($ctx.SkuList) -Proposal 'A conversion to a shared mailbox' `
                        -Lead "Distribution-shape mailbox -- 0 sent / $([int]$ctx.EmailReceive) received in ${rpd}d, $mbDisplay retained, and no interactive sign-in on record. ${mailFlowRecency030}$($archiveRetentionFact030.TrimStart())".TrimEnd() `
                        -Keep " The conversion is also blocked: $($blockerParts -join '; and ')."
                }
                $results.Add($rec)
                & $applyPstnHedge030 $results; return $results.ToArray()
            }

            # A2 (PR-B): the money-bearing twin of the blocked exit above -- see its comment.
            if ($isReceiveOnlyShape -and [int]$ctx.EmailReceive -gt 100 -and [decimal]$ctx.MailboxSizeMB -gt 100 -and -not $onboardingBand030 -and -not $heldAutomation030) {
                # Full conversion thresholds met (mirrors 040-Dormant's SHARED_MBX_CANDIDATE
                # gates: meaningful inbound flow + retained content) -- emit the specific
                # conversion rec INSTEAD of the generic activity rec, exactly as 040's
                # sub-tag replaces its base DORMANT rec. 030 and 040 are mutually exclusive
                # (no sign-in record vs. dormant-with-record), so the shared Priority 42 and
                # tag never collide on one user.
                $mbDisplay = if ([decimal]$ctx.MailboxSizeMB -ge 1024) { "$([math]::Round([decimal]$ctx.MailboxSizeMB / 1024, 1)) GB" } else { "$([int]$ctx.MailboxSizeMB) MB" }
                $rec = [Recommendation]::new()
                $rec.Tag      = 'SHARED_MBX_CANDIDATE'
                $rec.Category = 'Shared Mailbox Candidate'
                $rec.Priority = 42
                if ($ctx.MdoCoverageNonBuiltIn -and $mdoP1Annual -gt 0) {
                    # [decimal] floor-at-zero rather than [math]::Max(0, ...) -- the int 0
                    # literal would bind Math.Max(Int32,Int32) and truncate the decimal.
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
                    # BF-110 (cubic r1): the conversion offers carry the Teams-client caveat --
                    # the shape they rest on asserts no other workload use, and acting on them
                    # removes the licence and any Teams client with it.
                    # The opener and both paths are ONE sentence (a colon, then a semicolon between the paths), so the dashboard shows them as one
                    # bullet and the card stays within seven (owner, 2026-12-19).
                    # The Dynamics 365 sentence follows Path B: the two paths are ONE unit with two inline figures and no labelled
                    # money sentence, so the clause qualifies both and comes before the caveat and the OneDrive callout.
                    $rec.Text = "Distribution-shape mailbox -- 0 sent / $([int]$ctx.EmailReceive) received in ${rpd}d, $mbDisplay retained, and no interactive sign-in on record -- currently in MDO policy scope. ${mailFlowRecency030}${calLead030}Two paths worth considering: Path A: converting to a shared mailbox while keeping a standalone Defender for O365 P1 add-on ($([char]0x20AC)$($mdoP1Annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr) so the MDO policy remains enforceable -- $pathANet; Path B: excluding this mailbox from MDO policy scope and removing the license -- $pathBNet.$unassessedClause030$teamsClientCaveat030$odConversionNote030"
                    $rec.Savings    = $netSavings
                    if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Alternative=$ctx.AnnualCost } }
                    $rec.Confidence = 'High'
                    # Tier 2: NETTED figure -- at Tier 1, OutputWriter's D5 rule would fall
                    # back to full AnnualCost whenever the netted figure clamps to exactly 0
                    # (exact-0 reads as unset there) and would supersede any co-fired Tier-2
                    # deltas; Tier 2 keeps the netted figure summed as-is (originally the RC1
                    # convention; 040's twin branch fixed the same way 2026-07-16).
                    $rec.Tier       = 2
                } else {
                    # v0.9.159: the money sentence trails this string whenever neither
                    # optional note renders, and since the renderers learned the "Potential
                    # annual savings:" label a trailing one becomes the euro BADGE. A badge is
                    # a booking claim, so it may only render when something is booked.
                    # ctx.AnnualCost sums the licences that HAVE a price row (the same fact
                    # $hasPricedAnnualCost030 reads at :453 for the blocked twin's wording), so
                    # a stack whose every spelling is missing from M365SkuPricing.csv books 0
                    # and used to print "Potential annual savings: EUR 0.00" beside that zero.
                    # Omitting the figure rather than relabelling it follows 232:266 and
                    # 275:210: present the same finding without a savings figure rather than
                    # claim EUR 0.00. Text-only; the priced shape is byte-identical.
                    # KEEP BYTE-TWINNED with 040-Dormant.ps1's twin of this card.
                    $moneyLine030 = if ($ctx.AnnualCost -gt 0) {
                        " Potential annual savings: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))."
                    } else { "" }
                    $rec.Text = "Distribution-shape mailbox -- 0 sent / $([int]$ctx.EmailReceive) received in ${rpd}d, $mbDisplay retained, and no interactive sign-in on record. ${mailFlowRecency030}${calLead030}May be a candidate for conversion to a shared mailbox (free under 50 GB, primary SMTP and aliases preserved).$teamsClientCaveat030$odConversionNote030$unassessedClause030$moneyLine030"
                    $rec.Savings    = $ctx.AnnualCost
                    $rec.Confidence = 'High'
                    # Tier 1: Savings == full AnnualCost, so the override is numerically neutral.
                    $rec.Tier       = 1
                    # Tier-1 stamping convention -- whole AnnualCost, so the whole PAID stack.
                    # The MDO fork above stays unstamped: it is Tier 2, keeps a standalone MDO
                    # P1 add-on on the seat, and its figure is netted rather than whole-stack.
                    if ($rec.Savings -gt 0) { $rec.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
                }
                if ($dlpGateStays030.Blocked) {
                    Set-LoaRemovalHold -Rec $rec -Gate $dlpGateStays030 -RemovedSkus @($ctx.SkuList) `
                        -Lead "Distribution-shape mailbox -- 0 sent / $([int]$ctx.EmailReceive) received in ${rpd}d, $mbDisplay retained, and no interactive sign-in on record. $mailFlowRecency030".TrimEnd() `
                        -Keep "$teamsClientCaveat030$odConversionNote030"
                }
                $results.Add($rec)
                & $applyPstnHedge030 $results; return $results.ToArray()
            }

            # Below the conversion thresholds (or shape not fully confirmed): keep the
            # hedged generic rec, but when the receive-only shape holds, name the
            # conversion option in prose -- figures stay OUT of the savings column
            # (RC1 house pattern: an unconfirmed premise is prose money, not booked money).
            $sharedMbxNote = ""
            if ($isReceiveOnlyShape -and -not $rcvArchiveBlocked -and -not $rcvOversize -and $ctx.AnnualCost -gt 0 -and -not $heldAutomation030) {
                # BF-110 (cubic r1): "no other workload activity" is the exact claim the
                # unmeasured Teams-client axis cannot support, so the prose conversion option
                # carries the caveat too.
                # PR S3 (assessment-text plan, Task 3): this was ONE 46-word rendered
                # sentence -- the evidence and the option joined by " -- ", which cleanBody
                # turns into a comma rather than a sentence boundary, so the dashboards
                # rendered it as a single oversized bullet (the two flagged NEVER_SIGNED_IN
                # segments on the 20260824 reference run). Split into evidence (19 words)
                # and option (27 words); every fact is unchanged. The option now leads
                # "Consider ", which is in the renderers' CLOSED isAdvisory set
                # (M365-Heatmap.ps1's isAdvisory), so it floats to the end of the bullet list where
                # an action belongs -- do not reword that lead without updating both
                # renderer copies. Text-only -- Savings/Tier/Confidence unchanged.
                #
                # B6 (run 20260903_100239): IN BAND the profile sentence and the recency fact
                # stay and the conversion OFFER goes -- together with the MDO netting note
                # (it explains the offer's netting and nothing else) and the OneDrive warning
                # (it travels with the offer, see G1 below). A 30-59-day-old mailbox that has
                # received a handful of messages is not a conversion candidate, which is the
                # same reason both SHARED_MBX_CANDIDATE exits above are closed in band. The
                # OUT-OF-BAND form is byte-identical to before. TrimEnd: the recency helper's
                # SPLICE CONTRACT returns a trailing space for a following sentence to sit on;
                # in band the offer that sat there is gone, and the caveat (when present)
                # brings its own leading space -- so the profile is trimmed BEFORE the caveat
                # is appended, or the two spaces meet (the first draft's own test caught it).
                $rcvProfile030 = " The receive-only profile (0 sent, $([int]$ctx.EmailReceive) received, no other workload activity) matches a mailbox used only to receive mail. ${mailFlowRecency030}"
                # Audit finding 28: "no other workload activity" is false beside a measured calendar use, so the profile says what the mail did and no more.
                if ($calendar030.Used) { $rcvProfile030 = " The mail profile is receive-only (0 sent, $([int]$ctx.EmailReceive) received). ${mailFlowRecency030}" }
                # A card held for Exchange DLP or the telephone service proposes no conversion now, so its suggestion asks for no delegates.
                $calLeadSec030 = if ($dlpGate030.Blocked) { '' } else { $calLead030 }
                if ($onboardingBand030) {
                    $sharedMbxNote = $rcvProfile030.TrimEnd() + $teamsClientCaveat030
                } else {
                $sharedMbxNote = "${rcvProfile030}${calLeadSec030}Consider whether conversion to a shared mailbox (free under 50 GB, primary SMTP and aliases preserved) would keep the mail flowing and free the license (approximately $([char]0x20AC)$($ctx.AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$teamsClientCaveat030"
                if ($ctx.MdoCoverageNonBuiltIn -and $mdoP1Annual -gt 0) {
                    $rawNet = [math]::Round($ctx.AnnualCost - $mdoP1Annual, 2)
                    $netProse = if ($rawNet -lt [decimal]0) { [decimal]0 } else { $rawNet }
                    $sharedMbxNote += " Note: the mailbox is in MDO policy scope -- a converted shared mailbox keeps that protection only with a standalone Defender for O365 P1 add-on ($([char]0x20AC)$($mdoP1Cost.ToString('N2', [cultureinfo]::InvariantCulture))/mo, $([char]0x20AC)$($mdoP1Annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr), netting approximately $([char]0x20AC)$($netProse.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
                }
                # G1 (Grok cross-vendor review, 2026-08-26): the >=60-day twin of this same
                # conversion offer (:641) carries $odConversionNote030; this fall-through is where
                # a below-threshold receive-only account lands instead. Identical offer, identical
                # OneDrive destruction risk -- the warning has to travel with the offer. (B6: the
                # in-band population no longer receives the offer, so it no longer receives the
                # warning either; the >=60-day fall-through keeps both.) Appended LAST: both
                # preceding forms end with a terminal period (the caveat's "before acting." / the
                # MDO note's "/yr."), so the " IMPORTANT:" sentence renders as its own callout
                # instead of merging into the previous one (the callout join rule). No money
                # moves -- this branch is Savings=0 / Tier 2 / Review and stays so.
                $sharedMbxNote += $odConversionNote030
                }
            }

            # The NI log itself read as automation (steady traffic, one app, no device), but
            # this account also shows direct evidence of live human interaction -- name both
            # so the reader sees why the automation reading is not asserted here despite the
            # same evidence that flags it elsewhere. B5 moved the sentence into Helpers'
            # Get-AutomationOverrideNote (the Teams wording byte for byte) so 040-Dormant's
            # STALE_SIGNIN card carries the same note for the Power BI signal.
            $automationOverrideNote = Get-AutomationOverrideNote -Ctx $ctx -Tenant $tenant -HasHumanTeamsSignal $hasHumanTeamsSignal -HasHumanPbiSignal $hasHumanPbiSignal
            # A held automation reading gets no conversion offer above. The card quotes the reading as the sign-in log gave it and claims
            # nothing about a conversion. Not beside Teams client use or recorded calls, which the reading cannot explain.
            if ($heldAutomation030 -and -not $hasTeamsClientUse030 -and -not $hasLivePstn030 -and $automationOverrideNote -eq '') {
                $automationOverrideNote = $ctx.NiEvidence
            }
            $rec = [Recommendation]::new()
            # RC7 ordinal 17: signInActivity does NOT age out on any retention clock (per
            # Microsoft Learn, and per this same file's own corrected comment on the flat
            # no-activity branch below) -- the truthful explanations for activity without a
            # sign-in record are non-interactive access (SMTP AUTH, delegated or app-only
            # access) or receive-only mail flow, neither of which requires an interactive
            # sign-in at all.
            #
            # B6 (run 20260903_100239): an IN-BAND card leads with the account's age -- the
            # reason the band exists is that a missing interactive sign-in is expected on an
            # account this young, and the card never said so (163 words on the reference
            # rows, no age anywhere). It says "no interactive SIGN-IN is expected", not "no
            # activity": the very next clause states that activity WAS detected, and the two
            # must not contradict each other on one card. Count phrase via Get-LoaCountPhrase
            # (a 30-59-day figure is never 1, but the house rule is the helper, not a hope).
            # Out of band the lead is empty and the text is byte-identical to before.
            $bandLead030 = if ($onboardingBand030) {
                "This account is $(Get-LoaCountPhrase -Count ([int]$ctx.DaysSinceAccountCreated) -Singular 'day') old (the 30-59-day onboarding window), so no interactive sign-in is expected yet. "
            } else { "" }
            # v0.9.205 (card-wording round, owner examples from run 20260902_201750): on the
            # RECEIVE-ONLY shape the cause is already known -- mail arrived, nothing else
            # happened -- so the lead and the cause fold into one sentence, the generic
            # non-interactive-access hedge and the "Review account usage." closer are
            # dropped, and the card reads finding -> profile -> recency -> offer -> workload
            # line (five bullets plus the MDO callout). $automationOverrideNote and
            # $sharedMbxNote splice in the same order on both shapes. Every OTHER shape keeps
            # the pre-existing text byte-identically. Text-only: Savings/Tier/Confidence
            # are set below, outside this fork.
            # The fold rides on the conversion offer: a receive-only sub-shape whose offer is
            # empty (archive-blocked, over the 50 GB cap, unpriced stack) keeps the generic text,
            # or the card would shrink to the lead and the workload line alone.
            # In the onboarding band the card keeps its generic shape behind the age lead (T4's
            # pins); the receive-only fold applies only out of band, when the offer is present.
            $rec.Text = if ($onboardingBand030) {
                "${bandLead030}No interactive sign-in on record -- yet activity was detected in the last $rpd days ($activityStr). This may reflect non-interactive access (SMTP AUTH, delegated, or app-only access) or receive-only mail flow -- none of which requires an interactive sign-in.$automationOverrideNote$sharedMbxNote Review account usage.$wlSummary"
            } elseif ($isReceiveOnlyShape -and $sharedMbxNote -ne '') {
                "No interactive sign-in on record, but this mailbox received mail in the last $rpd days, which needs no sign-in.$automationOverrideNote$sharedMbxNote$wlSummary"
            } else {
                "No interactive sign-in on record -- yet activity was detected in the last $rpd days ($activityStr). This may reflect non-interactive access (SMTP AUTH, delegated, or app-only access) or receive-only mail flow -- none of which requires an interactive sign-in.$automationOverrideNote$sharedMbxNote Review account usage.$wlSummary"
            }
            $rec.Savings    = 0
            $rec.Confidence = 'Review'
            # Real-tenant audit finding (2026-07-12): this branch deliberately books
            # Savings=0 -- the text explicitly hedges that the account may have
            # legitimate non-interactive access, not a confirmed removal candidate.
            # OutputWriter's Tier-1 override treats a Savings of 0 as "unset" and books
            # the full-removal fallback of the user's AnnualCost (still true under the D5
            # MAX/supersede rule, 2026-07-21 -- exact-0 is ambiguous there) -- this branch
            # was still Tier 1, silently inflating Savings=0 to the full annual cost for
            # every user who hits it (confirmed on a live tenant: 4 users, EUR770.40
            # falsely booked).
            # Tier 2 lets the scenario's own Savings=0 actually reach the CSV.
            $rec.Tier       = 2
            # This card says the account is in use, so no remediation package may act on it: left unmarked, the plan filed the
            # account under the removal of never-used licenses. In the onboarding window the card is re-stamped as the watch,
            # which has its own package; there only a calendar-only card is marked, as before.
            if (-not $onboardingBand030 -or $calendarOnly030) { $rec.Metadata['RemediationIneligible'] = $true }
            # Owner decision 2026-12-30: this card keeps the account and its licenses, so it is no removal and a smaller saving on the same
            # account may book beside it (Test-DormancyRemovalPresent -HoldSafe reads the marker). Not marked where a smaller saving would
            # contradict the card or rest on too little: the card itself suggests a shared mailbox, calls were recorded (whatever other use
            # there is), or the account is in the onboarding window. A later hold on this card takes the marker off again.
            if (-not $onboardingBand030 -and -not $hasLivePstn030 -and $sharedMbxNote -eq '') { $rec.Metadata['AccountInUse'] = $true }
            $results.Add($rec)
        } else {
            $rpd = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
            # NEVER_SIGNED_IN only declares 'SignInData' as a dependency, so it can fire even
            # when ActivityData is unavailable -- in that case the per-workload counts are all
            # 0 because the source reports were never loaded, NOT because there's no activity.
            # Emitting "0 sent, 0 received, Teams 0..." in that case would be misleading.
            $hasActivityData = $tenant -and $tenant.ContainsKey('AvailableData') -and ($tenant.AvailableData -contains 'ActivityData')
            # Task C10: identity-only takes precedence over both other states -- it is
            # derived purely from ctx.SkuList/tenant SkuData (not from whether the activity
            # reports loaded), and this branch is only reached when NO activity signal fired
            # the "activity detected" branch above, so the license-carries-no-workload
            # premise holds regardless of $hasActivityData.
            $activityLine = if ($identityOnly030) {
                "Holds only identity-class paid licenses ($idNames030) -- these carry no Exchange, Teams, OneDrive or SharePoint services, so no workload activity is expected."
            } elseif ($hasActivityData) {
                "Last ${rpd}d -- emails: $([int]$ctx.EmailSend) sent, $([int]$ctx.EmailReceive) received, Teams $([int]$ctx.TeamsTotal), OneDrive $([int]$ctx.ODTotal), SharePoint $([int]$ctx.SPTotal)."
            } else {
                "No interactive sign-in on record (workload activity reports not loaded -- counts unavailable)."
            }

            # Disambiguate "truly never signed in" from "sign-in not recorded" using the
            # account's createdDateTime. Per Microsoft Learn (signInActivity resource type),
            # Entra ID stores signInActivity for as long as the user object exists -- it does
            # NOT age out on any retention clock (that ~180-day framing was wrong and has been
            # removed; see 040-Dormant.ps1's $retentionNote for the accurate model on sign-in
            # LOG retention vs. the signInActivity PROPERTY). The one genuine blind spot:
            # interactive sign-ins have only been recorded into signInActivity since April
            # 2020, so an account created before that date could have a real early sign-in
            # that was simply never captured. Three buckets:
            #   - createdDateTime null (pre-June-2018 / on-prem-synced before then): cannot tell
            #   - account created on/after 1 Apr 2020: definitive -- signInActivity has covered
            #     this account's entire lifetime, so a blank lastSignInDateTime is trustworthy
            #   - account created before 1 Apr 2020: genuinely ambiguous -- a pre-April-2020
            #     sign-in would not have been recorded
            $april2020 = [datetime]::new(2020, 4, 1)
            $createdAge = $ctx.DaysSinceAccountCreated
            $_signInConfidence = 'High'
            $signInQualifier = if ($createdAge -eq "" -or $null -eq $createdAge -or [string]::IsNullOrEmpty($ctx.AccountCreatedDate)) {
                " Account creation date is not reported (account predates June 2018 or was on-prem-synced before then) -- cannot confirm whether a pre-April-2020 sign-in went unrecorded, so treat this as ambiguous."
            } else {
                $createdDt = [datetime]::ParseExact($ctx.AccountCreatedDate, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
                if ($createdDt -ge $april2020) {
                    # Wording note (applies to BOTH tiers below): must not read as "there IS
                    # sign-in activity on record" -- the point is that the TRACKING WINDOW
                    # (since April 2020) covers the account's whole life, so the blank
                    # last-sign-in is trustworthy. Keep the "never signed in" clause adjacent
                    # to the coverage claim in both tiers.
                    if ($createdDt -le [datetime]::new(2020, 12, 31)) {
                        # Near the April-2020 boundary the tracking-window explainer is
                        # load-bearing -- "complete history" genuinely hinges on it.
                        " Account is $createdAge days old (created $($ctx.AccountCreatedDate)) -- created after Entra began tracking sign-ins (April 2020), so its sign-in history is complete: this account has genuinely never signed in."
                    } else {
                        # Created 2021+: the April-2020 milestone is confusing filler for
                        # clearly-modern accounts; state the coverage fact without it.
                        " Account was created $($ctx.AccountCreatedDate) ($createdAge days old); sign-in records cover its entire lifetime and none exists: this account has genuinely never signed in."
                    }
                } else {
                    $_signInConfidence = 'Review'
                    " Account is $createdAge days old (created $($ctx.AccountCreatedDate), before Entra began recording interactive sign-ins in April 2020) -- a sign-in prior to April 2020 would not have been captured, so the absence is genuinely ambiguous."
                }
            }

            # Hold-safety disclosure (deep-review DR-003/bonus 3, 2026-07-19): this branch
            # books full AnnualCost as a whole-account removal, but neither an unverified
            # EXO connection nor a confirmed litigation hold was ever surfaced here -- both
            # are safety-check gaps on this Graph-measured premise (money/hold policy),
            # not premise gaps, so Savings stays and Confidence demotes to Review instead.
            # Single source of truth shared with 040-Dormant/050-NoActivity.
            $hold030 = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant

            # BF-110 (cubic r1): this branch is reached ONLY when every activity term is false,
            # $hasTeamsClientUse030 among them, and it books the full AnnualCost at Tier 1 on
            # the strongest claim this file makes. When the Teams device report never loaded,
            # that "no client activity either" half of the premise was never measured -- say so.
            # Empty for an identity-only or otherwise Teams-less seat by construction of the
            # caveat's own entitlement gate, so the $activityLine that names no Teams service
            # is never contradicted.
            $rec = [Recommendation]::new()
            # Owner decision 2026-10-12 (the second one): this card rests on sign-in evidence alone, so it CLAIMS a Dynamics 365 licence the
            # account holds (Add-UnassessedLicenceClaim, below) instead of saying the licence is outside its figure. The figure, the claim
            # stamp and the sentence are decided together, and the Text is written last.
            $costSentence030 = ''
            if ($ctx.AnnualCost -gt 0) {
                $rec.Savings = $ctx.AnnualCost
            } else {
                # A cost of 0 is not a finding that nothing is paid: a licence with no price row
                # adds nothing to AnnualCost and is PAID at an unknown price (a Dynamics 365 app, say).
                # "No financial impact" is true only when every held licence is recognised free
                # (Get-LoaUnpricedPaidSkus is empty -- 010's and 125's reading of the same question);
                # otherwise the card names what has no price. Text only: the leg books 0 either way.
                #
                # The same holds for a Dynamics 365 app licence that HAS a price: AnnualCost leaves it out (Build-UserContext counts it
                # aside), so a Dynamics-only account reads 0 here and "No financial impact" would be false of it. That card says there is
                # no Microsoft 365 license cost and, in the words of Get-UnassessedLicenceClause, that the Dynamics license is held, is
                # counted in spend and is not assessed (class rule of 2026-10-12). Since the second decision of that day this leg CLAIMS the
                # licence: the Dynamics-only account books the licence's price, and the sentence that follows says it is in the figure.
                $unpricedPaid030 = @(Get-LoaUnpricedPaidSkus -SkuList $ctx.SkuList -SkuData $tenant.SkuData)
                $costSentence030 = if ($unpricedPaid030.Count -gt 0) {
                    Get-UnpricedLicenseClause -Skus $unpricedPaid030 -NothingPriced $true
                } elseif ($unassessedClause030 -ne '') {
                    ' No Microsoft 365 license cost is involved -- cleanup candidate.'
                } else {
                    ' No financial impact -- cleanup candidate.'
                }
                $rec.Savings = 0
            }
            $rec.Confidence = if ($hold030.Demote) { 'Review' } else { $_signInConfidence }
            if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ VerifyHold=$hold030.Demote } }
            $rec.Tier       = 1
            # Tier-1 stamping convention -- whole AnnualCost, so the whole PAID stack. Only
            # the priced leg above books, and the `-gt 0` gate is what keeps the zero-cost leg
            # (Savings 0: a free stack, or licences with no list price) from carrying a claim
            # it does not make -- unless the claim below gives it a figure.
            if ($rec.Savings -gt 0) { $rec.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
            # THE CLAIM: adds the Dynamics licence's yearly price to the figure (an explicit one -- a Tier-1 rec at Savings 0 would be re-inflated
            # to the assessable cost alone by the row builder), appends the licence to the stamp above (or stamps the whole paid stack plus it
            # on the zero-cost leg) and returns the sentence that says it is in the figure. '' when the account holds no priced Dynamics
            # licence, in which case the not-claimed sentence is empty too and the card is byte-identical to before.
            # A card the PSTN hedge is going to zero (a telephony licence while the call log is unmeasured: $pstnUnmeasured030, decided at the
            # top of this file) does not claim at all. The hedge sets its figure to 0 whatever the claim added, so the claim would be taken
            # straight back -- and the card would say the licence is "included in this figure" beside a NOTE that says no saving is claimed.
            # Such a card keeps the not-assessed sentence, byte for byte what it said before the claim existed.
            $claim030 = if ($pstnUnmeasured030) { '' } else { Add-UnassessedLicenceClaim -Rec $rec -Ctx $ctx -SkuData $tenant.SkuData -Reason $claimReason030 }
            $dynamics030 = if ($claim030 -ne '') { $claim030 } else { $unassessedClause030 }
            # Hold ruling 2026-10-09: on a CONFIRMED litigation hold (Get-HoldDisclosure's Confirmed) this
            # card still books its figure but the removal waits on the hold, so it is stamped HoldBlocked.
            # Helpers' claim helpers (-HoldSafe) and Test-DormancyRemovalPresent -HoldSafe read the stamp
            # for the later cards that stay actionable under the hold. An unverified hold never stamps.
            # After the claim: the Dynamics-only account books its figure only through it.
            if ($rec.Savings -gt 0 -and $hold030.Confirmed) { $rec.Metadata['HoldBlocked'] = $true }
            $rec.Text = if ($ctx.AnnualCost -gt 0) {
                "$activityLine$signInQualifier$policyWarning$teamsClientCaveat030$dynamics030$($hold030.Suffix)$dataBackupNote"
            } else {
                "$activityLine$signInQualifier$costSentence030$dynamics030$teamsClientCaveat030$($hold030.Suffix)$dataBackupNote"
            }
            if ($dlpGate030.Blocked) {
                Set-LoaRemovalHold -Rec $rec -Gate $dlpGate030 -RemovedSkus @($ctx.SkuList) -Lead "$activityLine$signInQualifier" `
                    -Keep "$policyWarning$teamsClientCaveat030$($hold030.Suffix)$dataBackupNote"
            }
            $results.Add($rec)
        }

        # A2 (PR-B), the second half of the in-band change -- and it is LOAD-BEARING, not
        # tidying. MEASURED (whole-scenario-set sweep over 13 licence stacks at 45d vs 90d):
        # dropping the ONBOARDING_WATCH tag for this population newly books EUR 104-352 of
        # 095-Shelfware INACTIVE_ADDON and EUR 32-60 of 081-BusinessToFrontline
        # FRONTLINE_DOWNGRADE on 30-59-day-old accounts. The grace band's contract with its
        # ~34 downstream deference guards rides on THIS TAG ALONE: six of them
        # (081/085/095/100/130/150) key on nothing else, and their NEVER_SIGNED_IN coverage is
        # the SAVINGS-AWARE Test-FullCostRemovalClaimed (130's is its own savings-aware tag
        # loop at 130:51-54, which carries no ONBOARDING_WATCH term at all) -- which a
        # Savings-0 activity rec does not satisfy. Every other guard pairs the two keys.
        #
        # The account is still 30-59 days old, so the band genuinely still applies to every
        # OTHER scenario. What was wrong was only the NARRATIVE this card told about it. So
        # the rec keeps the activity branch's text -- that is the whole of A2 -- and every
        # other field is re-stamped to exactly what the watch emits today: same Tag, Category
        # and Priority, with Tier 2 / Savings 0 / Review already matching.
        #
        # SCOPE OF THAT CLAIM, and it matters: no downstream consumer can tell the difference
        # in any FIELD it branches on. The TEXT is deliberately different -- that is the whole
        # of A2 -- and both dashboards plus the remediation per-user detail render rec.Text,
        # so CATEGORY-LEVEL COPY about this tag has to describe both shapes. It was reworded
        # with this change (M365-Heatmap.ps1's Onboarding Watch guide entry and
        # remediation/RemediationActions.json's ONBOARDING_WATCH prerequisite and steps); a
        # future edit to either must keep covering an account that DOES show activity.
        #
        # Safe by construction: the four $onboardingBand030 guards above leave the generic
        # activity rec as the ONLY reachable emission for an in-band account, and that rec is
        # Savings 0 / Tier 2 / Review. The single-rec shape is pinned by test.
        if ($onboardingBand030) {
            foreach ($_bandRec in $results) {
                $_bandRec.Tag      = 'ONBOARDING_WATCH'
                $_bandRec.Category = 'Onboarding Watch'
                $_bandRec.Priority = 9999
            }
        }

        & $applyPstnHedge030 $results; return $results.ToArray()
    }
}
