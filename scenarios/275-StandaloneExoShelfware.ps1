# 275-StandaloneExoShelfware.ps1 - Standalone Exchange Online with zero email activity
# Matrix: Standalone EXO Plan 1/2 (not part of suite) with no email usage
@{
    Tag = 'EXO_SHELFWARE'; Category = 'Exchange Shelfware'; Tier = 1; Confidence = 'High'; Priority = 275
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        if ($ctx.IsLitigationHold) { return $null }

        # GUEST_REVIEW (2026-09-03 same-seat sweep, fix round): 125-GuestReview books the
        # guest's residual whole stack and runs at Priority 125, BEFORE this scenario, so
        # its Get-PriorClaimedSkus netting cannot reach this card and it emits no tag the
        # chain above sees. On a guest the standalone Exchange plan this card reclaims is
        # inside the stack 125 already books -- measured at EUR 82.80 booked here beside
        # EUR 40.80 there on an EUR 82.80 licence, and on a co-held stack 125's own card
        # nets out the very Exchange plan it tells the customer to keep paying for.
        #
        # SAVINGS-AWARE (class-(a) rule): 125's free-SKU and unpriced-dependency arms book
        # 0, and there this card's own finding stands.
        if ($priorResults.ContainsKey('GUEST_REVIEW') -and
            (@($priorResults['GUEST_REVIEW'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135 runs before
        # this card and puts the same mailbox forward for conversion to a free Mail Contact, which frees
        # the standalone Exchange plan this card reclaims, so both booked it. Savings-aware: an internal
        # forward or activity beyond the forward leaves 135 at 0, and there this card's finding stands.
        if (Test-ForwardingReclaimBooked $priorResults) { return $null }

        # Only standalone Exchange Online (not part of a suite)
        $exoStandalone = @('EXCHANGESTANDARD','EXCHANGEENTERPRISE')
        $userExo = $ctx.SkuList | Where-Object { $_ -in $exoStandalone } | Select-Object -First 1
        if (-not $userExo) { return $null }

        # Check user doesn't also have a suite that already bundles Exchange Online (which makes
        # the standalone EXO SKU redundant -- handled by 070-DuplicateDetection). Data-driven via
        # tenant.SkuData.SuiteIncludes (same lookup 120-ExoRightSizing uses) instead of a hardcoded
        # SKU allowlist -- the old list was missing STANDARDPACK (O365 E1, which DOES bundle
        # EXCHANGESTANDARD per M365SkuData.json), ENTERPRISEPREMIUM_NOPSTNCONF, and the no-Teams
        # E3/E5 bundle IDs, so an E1 + standalone EXO Plan 1 user fell through this guard and got
        # double-flagged by both 070 (DUPLICATE) and this scenario (EXO_SHELFWARE) for the same SKU.
        $suiteIncludes = if ($tenant -and $tenant.SkuData) { $tenant.SkuData.SuiteIncludes } else { @{} }
        # HashSet fallback via New-Object, not [Type]::new() -- see 100-CopilotAdoption.ps1's
        # CopilotQualifyingSkus fallback for the PowerShell 7.6.2 quirk this avoids.
        $addOnBundles  = if ($tenant -and $tenant.SkuData -and $tenant.SkuData.ContainsKey('AddOnBundles')) { $tenant.SkuData.AddOnBundles } else { New-Object -TypeName 'System.Collections.Generic.HashSet[string]' }
        $hasSuiteWithExo = @($ctx.SkuList | Where-Object {
            $_ -notin $exoStandalone -and $suiteIncludes.ContainsKey($_) -and -not $addOnBundles.Contains($_) -and
            $suiteIncludes[$_] -contains $userExo
        }).Count -gt 0
        if ($hasSuiteWithExo) { return $null }

        # Zero email activity. RC6 ord 88: EmailTotal is Send+Receive only -- the rec text
        # below asserts "zero email activity (no sends, receives, or reads)", so a mailbox
        # actively READ during the window (Read Count > 0, sends/receives = 0) must not be
        # told it has "no reads" and flagged for full-cost removal.
        if ($ctx.EmailTotal -gt 0 -or $ctx.EmailRead -gt 0) { return $null }

        # Suppress if already flagged for Tier 1
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }

        # BF-100 (same-seat class a): 120-ExoRightSizing (Priority 120, runs first) proposes
        # downgrading this very standalone Exchange licence from Plan 2 to Plan 1, while this
        # card proposes removing it outright. One licence, two mutually exclusive routes --
        # and both are Tier 2 whenever this card is not the sole-paid-SKU Tier-1 shape, so
        # OutputWriter SUMS them. Measured on a standalone EXCHANGEENTERPRISE seat with a
        # co-held paid SKU: EUR 40.80 (120) + EUR 82.80 (this) = EUR 123.60 booked against an
        # EUR 82.80 licence.
        #
        # SKU-PRECISE since cubic PR #165, which found the hole the earlier tag-keyed form
        # left: a seat holding standalone Plan 1 AND standalone Plan 2 reaches BOTH scenarios
        # (EXCHANGESTANDARD has no suiteIncludes entry, so it does not trip 120's
        # "no suite bundling Exchange" gate, and Plan 2 is excluded from this scenario's own
        # $hasSuiteWithExo test for the same reason), and with Plan 1 first in SkuList this
        # card is about the Plan 1 while 120's is about the Plan 2 -- two different licences.
        # 120 now stamps the Plan 2 spelling(s) it priced (120:74), so the claim is tested
        # against the SKU selected above rather than assumed to cover it.
        #
        # SAVINGS-AWARE per cross-cutting rule 1: 120's data-absent EXO PLAN 2 REVIEW branch
        # and its EXO-unverified branch both book 0 and claim nothing, so the removal question
        # stays live for those seats.
        #
        # Direction: this defers to the SMALLER figure, which is the single-claimant
        # convention's under-commit direction and is also forced by priority order (120 runs
        # first and cannot see a finding this scenario has not produced yet).
        $exoRightsizeClaimedSkus275 = if ($priorResults.ContainsKey('EXO_RIGHTSIZE')) {
            @($priorResults['EXO_RIGHTSIZE'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }
        if ($exoRightsizeClaimedSkus275 -contains $userExo) { return $null }

        # Defer to 070-DuplicateDetection when it already claimed this user's standalone EXO SKU
        # via its single-claimant Metadata.FlaggedSkus mechanism (mirrors 205-ExchangeKiosk's
        # deference check) -- prevents the same SKU being double-counted as both DUPLICATE
        # (partial overlap savings) and EXO_SHELFWARE (full-cost removal) with contradictory
        # guidance ("suite already covers this" vs "unused license, remove it").
        # BF-041: consolidated onto Test-SkuClaimedByPrior (was a verbatim re-implementation
        # of that helper's body -- same two tags, same SKU-precise match).
        if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE','DUPLICATE_REVIEW') -Sku $userExo) { return $null }
        # Register item 74: 070 withdrew its claim because 080 moves the suite; this license stays with the new plan.
        if (Test-SkuKeptWithMovedPlan -PriorResults $priorResults -Sku $userExo) { return $null }

        # Policy dependency note
        $policyNotes = @()
        if ((Get-LoaCaEvidenceView $ctx).General.Count -or ((Get-LoaCaEvidenceView $ctx).ScopedGeneral.State -eq 'Covered')) { $policyNotes += "Conditional Access policies" }
        if ($ctx.MdoCoverageNonBuiltIn) { $policyNotes += "Defender for Office 365 policies" }
        $policyWarning = if ($policyNotes.Count -gt 0) { " Note: this user is covered by $($policyNotes -join ' and '). Review policy dependencies before acting." } else { "" }

        $exoPrice = Get-SkuMonthlyPrice $userExo
        $exoAnnual = [math]::Round($exoPrice * 12, 2)
        $exoName = Resolve-SkuFriendlyName $userExo
        $eur = [char]0x20AC

        $tier = 1
        $confidence = 'High'

        # DR-001a (deep-review 2026-07-19): a co-held OTHER paid SKU means this rec's savings
        # figure covers only the standalone Exchange license, not the whole account. Under
        # OutputWriter's D5 rule (2026-07-21) the explicit partial figure would be honored, but
        # any Tier-1 rec SUPERSEDES co-fired Tier-2 deltas -- which would silently drop other
        # scenarios' savings on the co-held SKUs. Tier 1 (override numerically neutral) only
        # when this is the user's sole paid SKU.
        #
        # "Paid" here means paid in the figure the row carries: a tenant-level or Dynamics 365 app licence is priced but is NOT in
        # AnnualCost (Build-UserContext counts it aside), so it is neither a second paid SKU for the Tier-1 test nor a licence this
        # sentence may list as one (Test-SkuIsAssessable, the class rule of 2026-10-12). It is said once, in its own words, after it.
        $otherPaidSkus = @($ctx.SkuList | Where-Object { $_ -ne $userExo -and (Test-SkuIsAssessable -Sku $_) -and (Get-SkuMonthlyPrice $_) -gt 0 })
        $otherSkuNote = ""
        if ($otherPaidSkus.Count -gt 0) {
            $tier = 2
            $otherSkuNote = " This assessment covers only the standalone Exchange license -- the account's other paid licenses ($(Format-LicenseNameList -Skus $otherPaidSkus)) are not included in this figure."
        }
        $otherSkuNote += Get-UnassessedLicenceClause -Ctx $ctx -PriorResults $priorResults

        # Bonus 1: price guard (106/026 idiom) -- never assert a Tier-1 rec with an invented
        # savings figure for a SKU that has no price on file.
        $priceGuardNote = ""
        if ($exoPrice -le 0) {
            $tier = 2
            $confidence = 'Review'
            $priceGuardNote = " A savings figure is unavailable because $exoName is not in the current price list."
        }

        # Task B3 parity review (2026-07-20): NOT consolidated onto the shared
        # Get-HoldDisclosure helper. Two behavioral divergences from the helper's
        # contract, both load-bearing here: (1) this note fires unconditionally on
        # `-not $exoVerified` with NO Test-HasMailboxEvidence gate -- unlike the helper,
        # which stays silent for an unverified-EXO account with no mailbox evidence at
        # all. This scenario's own SkuList gate already requires a standalone
        # EXCHANGESTANDARD/EXCHANGEENTERPRISE SKU to reach this point, so a mailbox is
        # always structurally implied even on fixtures that leave EffectiveSkuSet/
        # MailboxSizeMB unset (a real test in this file's own Describe block exercises
        # exactly that shape and expects the disclosure to still fire); gating on the
        # helper's Test-HasMailboxEvidence check would silently suppress it there. (2)
        # this block also demotes Tier (1->2) alongside Confidence on an unverified EXO
        # connection, which the helper's contract never does (030/040/050/205/155 all
        # leave Tier untouched) -- a real Tier/Confidence divergence, not a wording-only
        # one, so this site stays local per the task's explicit rule.
        # DR-002: on a -SkipEXO/failed-EXO run, IsLitigationHold/ArchiveStatus/HasArchiveMailbox
        # silently read as "not blocked" (UserContext.psm1 defaults), not "unmeasured". The
        # zero-email-activity premise is Graph-measured and independent of EXO, so the savings
        # stay booked -- but demote to Review and disclose the gap so the finding is not read as
        # a confirmed-clear hold/archive check.
        $exoVerified = Test-ExoDataVerified -Tenant $tenant -Ctx $ctx
        $crossPremisesArchive = [bool]$ctx.HasCrossPremisesArchive
        $exoUnverifiedNote = ""
        if (-not $exoVerified) {
            $tier = 2
            $confidence = 'Review'
            $exoUnverifiedNote = if ($crossPremisesArchive) {
                " NOTE: Exchange Online primary-mailbox data is not available for this account. The cross-premises archive is known to be active, but hold status and any additional archive state could not be verified."
            } else {
                " NOTE: Exchange Online mailbox data is not available for this account, so hold and archive status could not be verified -- confirm no hold, retention policy or active archive applies before removing the license."
            }
        }

        # DR-002 compound: an active archive requires the license (or Exchange Online Plan 2) to
        # be retained. This is a retention assessment, not a current removal claim: Tier 2 keeps
        # OutputWriter from applying its Tier-1 full-cost fallback, and Savings stays at zero.
        # The held plan's annual price is disclosed only as a conditional later-stage amount,
        # after archive migration and a separate confirmation that the licence is unnecessary.
        $ordinaryArchiveActive = $ctx.HasArchiveMailbox -or ($ctx.ArchiveStatus -eq 'Active') -or $ctx.AutoExpandingArchive
        $archiveRetentionRequired = $crossPremisesArchive -or ($exoVerified -and $ordinaryArchiveActive)
        $archiveNote = ""
        # BF-099: the '(under 50 GB)' qualifier was asserted with NO size gate anywhere in this
        # file -- an 87.9 GB mailbox and a mailbox whose size was never measured both got the
        # free-conversion claim as fact. Microsoft's shared-mailbox ceiling is 50 GB without a
        # licence, so above it the conversion is not free at all and needs Exchange Online
        # Plan 2 (or an E3/E5 suite): 020-SharedMailbox:113-125 carries the Learn citation and
        # the reason Business Basic/Standard/Premium do NOT raise it for a SHARED mailbox.
        #
        # TEXT AND CONFIDENCE ONLY -- Savings is deliberately NOT touched, and this is the
        # opposite of the blocked-variant idiom 030/040 use for the same claim. This rec is
        # Tier 1 whenever the Exchange SKU is the sole paid SKU (:97 above), and
        # OutputWriter.psm1:120-131 reads a Tier-1 Savings of 0 as UNSET and falls back to the
        # full AnnualCost -- so zeroing here would INCREASE the booked figure on exactly the
        # rows it meant to hedge. 030/040's idiom is safe there only because those recs are
        # Tier 2. Oversize primary-mailbox data still leaves removal as an available option,
        # unlike the active-archive branch below, which requires retention and therefore
        # demotes to Tier 2 with no booked savings.
        #
        # RC2 token-form predicate for the unmeasured arm (081:158's shape, twin at 256:405): a
        # null size WITHOUT the MailboxUsage token is a measured absence, not an unmeasured
        # one, and must keep today's wording -- that is the shape of every pre-existing fixture
        # in this file. On the reference run 3346 of 3420 rows carry that token against 4 rows
        # at or above 50 GB, so the unmeasured arm is the load-bearing half of this fix.
        #
        # Confidence demotes on the OVERSIZE arm only, matching the archive branch below: there
        # a stated option is contradicted by a measured fact. The unmeasured arm changes only
        # what is claimed about a secondary option -- the finding's own premise (zero email
        # activity) is Graph-measured and unchanged -- so per the repo's evidence-strength
        # definition of Confidence it is reworded, not demoted.
        $mbxSizeMeasured275 = ($null -ne $ctx.MailboxSizeMB) -or -not (@($ctx.MissingDataSources) -contains 'MailboxUsage')
        $mbxOversize275 = ($null -ne $ctx.MailboxSizeMB) -and ([decimal]$ctx.MailboxSizeMB -ge 51200)
        # Statement-form if/elseif/else, not an if used as a tail expression: the oversize arm
        # also has to move $confidence, and mixing an assignment into an expression-position
        # branch is the shape Helpers.psm1's Test-IdentityOnlyLicenseStack documents as a
        # pipeline-capture trap.
        # "at or above", not "over": the gate is -ge 51200, so a mailbox sitting exactly on
        # 51200 MB renders "At 50 GB" and "over the 50 GB ceiling" in the same sentence, which
        # contradicts itself. The BF-029 exceeds/approaches class -- the displayed measurement
        # and the threshold word must agree at the boundary, and 50 GB exactly is still not a
        # free conversion (Microsoft's cap is the ceiling, not the first megabyte past it).
        if ($mbxOversize275) {
            $considerSentence = "Consider whether this mailbox serves a purpose (e.g., forwarding, shared access) before acting. At $([math]::Round([decimal]$ctx.MailboxSizeMB / 1024, 1)) GB it is at or above the 50 GB ceiling for an unlicensed shared mailbox, so conversion would still require Exchange Online Plan 2 (or an E3/E5 suite) rather than being free."
            $confidence = 'Review'
        } elseif (-not $mbxSizeMeasured275) {
            $considerSentence = "Consider whether this mailbox serves a purpose (e.g., forwarding, shared access) before acting -- it may be a candidate for conversion to a shared mailbox rather than outright removal, preserving the primary SMTP address and aliases. Mailbox size could not be measured this run, so confirm it is under the 50 GB ceiling before treating that conversion as free."
        } else {
            $considerSentence = "Consider whether this mailbox serves a purpose (e.g., forwarding, shared access) before acting -- it may be a candidate for conversion to a free shared mailbox (under 50 GB) rather than outright removal, preserving the primary SMTP address and aliases."
        }
        if ($archiveRetentionRequired) {
            $tier = 2
            $confidence = 'Review'
            $considerSentence = "Consider whether this mailbox serves a purpose (e.g., forwarding, shared access) before acting."
            $archiveNote = " An active archive mailbox requires continued licensed archive coverage -- do not remove this license outright while the archive depends on it."
            if ($exoPrice -gt 0) {
                $archiveNote += " After the active archive is migrated, if this license is confirmed to be no longer required, its removal would reduce annual spend by about $eur$($exoAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr; this conditional amount is not booked in this assessment."
            }
        }

        # Audit finding 37: removing a standalone Plan 2 removes its Purview DLP right. A standalone
        # Plan 1 carries none, so the gate is asked about Plan 2 alone. A blocked card is Tier 2:
        # a Tier-1 zero would be read as unset and booked at the whole account cost.
        # Owner rulings 2026-12-14: 265 runs first. Where it keeps the mailbox on this license (ReliedUponSkus), holds the downgrade because the
        # mailbox may still be needed (MailboxHeldSkus), or holds it over the open DLP question of a guest, a second card does not take the license.
        $frontline275 = @(if ($priorResults.ContainsKey('F3_TO_F1')) {
            $priorResults['F3_TO_F1'] | Where-Object { $_.Metadata -and (
                $_.Metadata.ContainsKey('ExchangeDlpBlockedSkus') -or
                ($_.Metadata.ContainsKey('ReliedUponSkus') -and @($_.Metadata['ReliedUponSkus']) -contains $userExo) -or
                ($_.Metadata.ContainsKey('MailboxHeldSkus') -and @($_.Metadata['MailboxHeldSkus']) -contains $userExo)) }
        })
        if ($frontline275.Count -gt 0) {
            $archive275 = if ($archiveRetentionRequired) { " An active archive mailbox also depends on licensed archive coverage." } else { "" }
            $days275 = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
            # The counters read 0 for an account with no report row too, so the zero is claimed only where the row measured it.
            $email275 = if ((Get-LoaMailboxNeed -Ctx $ctx -Tenant $tenant).EmailMeasuredZero) { "with zero email activity (no sends, receives, or reads) in the last $days275 days." }
                        else { "whose email activity was not measured in the last $days275 days." }
            $guestDlp275 = @($frontline275 | Where-Object { $_.Metadata.ContainsKey('ExchangeDlpBlockedSkus') }).Count -gt 0
            $why275 = if ($guestDlp275) { "This account's guest review is held over the Exchange data loss prevention right, and the Frontline F1 plan provides no mailbox entitlement." }
                      else { "The account's mailbox may still be needed, and the Frontline F1 plan provides no mailbox entitlement." }
            $rec = [Recommendation]::new()
            $rec.Text = "Standalone $exoName $email275 $why275 Removing this license is not proposed and no saving is booked.$archive275"
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $rec.Metadata['RemediationIneligible'] = $true
            if ($guestDlp275) { $rec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($userExo) }
            return $rec
        }

        # Audit finding 29: a mailbox that forwards is proposed for removal only on measured zeros for sends, receives and reads: the
        # counters above read a missing count as 0. 135 holds its conversion on a missing send or read count, which releases this card.
        if ($ctx.ForwardingTarget -and -not (Get-LoaMailCountReading -Ctx $ctx).AllZero) { return $null }

        # Audit finding 28: the email report also counts meetings created and meetings interacted with, which EmailTotal and EmailRead
        # do not hold, so a mailbox used through its calendar alone reads as unused above. A positive count is use. A count that is
        # blank or invalid on a column this report holds leaves this seat's use unread, so the claim is withheld for it. A column
        # the report lacks (it lacks it for every account) keeps the booking above and says so on every arm of the removal card below:
        # the arms that book nothing (an archive that holds the license, a held Exchange DLP right) print the same unused-mailbox text
        # and a conditional figure, so they carry the sentence too. The frontline-held card above returns before this reading; it
        # proposes no removal and makes no unused-mailbox claim to qualify.
        $calendar275 = Get-LoaCalendarUseReading -Ctx $ctx
        if ($calendar275.State -in 'Used', 'ValueUnread') { return $null }
        $calendarNote275 = if ($calendar275.State -eq 'ColumnAbsent') { " Calendar use of this mailbox could not be checked: the email activity report lacks a meeting count column." } else { "" }

        $dlpGate275 = if ($userExo -eq 'EXCHANGEENTERPRISE') {
            Get-LoaExchangeDlpGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userExo)
        } else { @{ Blocked = $false; Note = '' } }
        if ($dlpGate275.Blocked) { $tier = 2; $confidence = 'Review' }

        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        $savingsLine = if ($exoPrice -le 0 -or $archiveRetentionRequired) { "" }
            elseif ($dlpGate275.Blocked) { " Removal would otherwise reduce annual spend by about $eur$($exoAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr; no savings are booked now." }
            else { " Potential annual savings: $eur$($exoAnnual.ToString('N2', [cultureinfo]::InvariantCulture))" }
        # BF-046: the /mo parenthetical was unconditional, so an unpriced SKU opened the card
        # with a fabricated "(EUR 0.00/mo)" and then said, in the same sentence, that the SKU is
        # "not in the current price list" ($priceGuardNote). Omit the figure when there is none
        # -- 091:76's idiom, and the same convention $savingsLine above already follows.
        $exoPriceParen = if ($exoPrice -gt 0) { " ($eur$($exoPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo)" } else { "" }
        $rec = [Recommendation]::new()
        # Single-claimant metadata (cubic PR #165): this scenario prices the FIRST standalone
        # Exchange plan in SkuList order, so a seat holding both Plan 1 and Plan 2 gets a card
        # about one of them only. Name it, so 278-BundleOpportunity's Plan 1 consolidation can
        # test the SKU rather than the bare EXO_SHELFWARE tag. Stamped on the single rec exit
        # -- only a positive final saving carries the claim; retention and price-guarded zero
        # variants leave the SKU available to downstream scenarios.
        $rec.Text = "Standalone $exoName$exoPriceParen with zero email activity (no sends, receives, or reads) in the last $rpDays days. As this is a standalone email license with no other workloads, the license may no longer be needed. $considerSentence Removing the license outright starts Microsoft's 30-day grace period, after which the mailbox content is permanently deleted and cannot be recovered.$policyWarning$otherSkuNote$priceGuardNote$exoUnverifiedNote$calendarNote275$archiveNote$($dlpGate275.Note)$savingsLine"
        $rec.Savings = if ($archiveRetentionRequired -or $dlpGate275.Blocked) { 0 } else { $exoAnnual }
        if ($rec.Savings -gt 0) { $rec.Metadata.FlaggedSkus = [string[]]@($userExo) }
        if ($dlpGate275.Blocked) { $rec.Metadata['RemediationIneligible'] = $true }
        $rec.Confidence = $confidence; $rec.Tier = $tier
        return $rec
    }
}
