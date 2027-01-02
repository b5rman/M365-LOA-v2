# 090-TeamsUnbundling.ps1 - Zero Teams activity on bundled suite (global as of Nov 2025 EC-settlement rollout)
# Source: M365-LOA.ps1 lines 4727-4767
@{
    Tag = 'TEAMS_UNBUNDLING'; Category = 'Teams Unbundling'; Tier = 2; Confidence = 'Medium'; Priority = 90
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.HasTeamsEntitlement) { return $null }
        # BF-057 -- the zero-Teams premise reads EVERY Teams signal, not just TeamsTotal.
        # This gate is a SUPPRESSION gate, so a signal it cannot see does not merely weaken
        # the finding: it fails to suppress, and the remedy below strips the Teams client the
        # user demonstrably has. Same expression as 256-ExoOnlyDowngrade.ps1:184-188, and the
        # same three holes it documents:
        #  - TeamsUsesDesktop/Web/Mobile come from the teamsDeviceUsage report
        #    (UserContext.psm1:249-280), a DIFFERENT report from the teamsActivity counters
        #    TeamsTotal sums -- a Teams lurker (reads channels, posts nothing, joins no
        #    meeting) has device flags true and TeamsTotal 0.
        #  - TeamsMeetingsOrganized is NOT one of TeamsTotal's four summands
        #    (UserContext.psm1:193 = chat + private chat + calls + meetings ATTENDED), so a
        #    user whose only Teams footprint is organizing meetings read as zero.
        #  - TeamsPlatStr is read as a STRING as a structural guard, NOT for ChromeOS. BF-060
        #    fixed that column to set TeamsUsesWeb (UserContext.psm1:273 -- Web and not Desktop,
        #    because Microsoft ships no ChromeOS Teams desktop client), so all seven platform
        #    columns now set a boolean. The string term stays LOAD-BEARING as the guard for any
        #    FUTURE platform column wired up without its boolean -- it is not dead code.
        # No token-based hard suppression here, unlike 256: a failed teamsDeviceUsage download
        # leaves the device terms unmeasured, but this scenario's PRIMARY evidence -- the
        # teamsActivity counters -- is ActivityData-gated and measured either way, so the
        # device report is corroboration. That state is disclosed in the text instead
        # ($tuDeviceCaveat below), following the PSTN-caveat pattern this file already uses
        # for the same class of gap (the $tuPstnCaveat block further down).
        # Audit log (PR 3, plan decision D2, owner-approved 2026-10-24): a Microsoft 365 Copilot interaction the CONFIRMED audit log shows hosted in Teams is Teams activity too,
        # so the gate's last term reads Helpers' Get-AuditLogCopilotHostCount for the exact host label Teams (never the aggregated Chat label, never a substring), which is 0
        # wherever the log cannot speak (an unconfirmed family, an unloaded collection), so an unread seat keeps today's gate and the term can only withdraw a card.
        if ($ctx.TeamsTotal -gt 0 -or
            $ctx.TeamsUsesDesktop -or $ctx.TeamsUsesWeb -or $ctx.TeamsUsesMobile -or
            ($ctx.TeamsPlatStr -and $ctx.TeamsPlatStr -ne '') -or
            $ctx.TeamsMeetingsOrganized -gt 0 -or
            (Get-LoaCopilotUse -Usage $ctx.CopilotUsage).TeamsNotIdle -or   # audit finding 31: the usage report's Teams date, one that cannot be placed included
            ((Get-AuditLogCopilotHostCount -Ctx $ctx -Tenant $tenant -Host 'Teams') -gt 0)) { return $null }
        if (-not $ctx.ActiveUser) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        # Suppress for non-human account types or when contradictory scenarios already fired
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        if ($priorResults.ContainsKey('NON_HUMAN_PREMIUM')) { return $null }
        # Suppress when Tier-1 removal already recommended (right-sizing is moot).
        # DORMANT_ADMIN / AUTOMATION_ACCOUNT included: 040 emits these INSTEAD OF
        # plain DORMANT for those sub-cases, so the DORMANT key alone misses them.
        #
        # BF-136 removed two terms this list should never have carried:
        #  - STALE_SIGNIN is not a removal at all. 040 books it at Savings 0 by construction
        #    (a hygiene review of an actively-working account whose interactive sign-in has
        #    gone stale behind background token refreshes), and PR #111 already narrowed it to
        #    the MARGINAL band -- some interactive signal, every workload below the tool's own
        #    Low bars. A zero-Teams user with a handful of emails sits squarely in that band,
        #    so the no-Teams saving was being deleted in favour of a card that books nothing.
        #  - DEVICE_ACCOUNT was unreachable here. 028 fires only when EVERY held SKU is
        #    device-class (INTUNE_A_D / MDATP_XPLAT), and no device-class SKU is Teams-bundled,
        #    so $tuSku below can never resolve on that population. Cited rather than tested:
        #    a test for a state that cannot exist would be vacuous.
        # ONBOARDING_WATCH / NO_ACTIVITY / BACKGROUND_SYNC stay PRESENCE-based deliberately
        # (BF-051): 050's right-size hatch REPLACES the row total in OutputWriter, so a
        # savings-aware term there would render euros the row discards. For the same reason
        # this list is NOT rewritten onto Test-FullCostRemovalClaimed / Test-AnyFullRemovalClaimed,
        # neither of which carries those three tags.
        # SHARED_MBX_CANDIDATE is a FOURTH tag 040/030 emit INSTEAD OF a parent named here,
        # and it is handled SAVINGS-AWARE immediately below rather than joining this list.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if ((Test-DormancyRemovalPresent $priorResults -HoldSafe) -or
            $priorResults.ContainsKey('ONBOARDING_WATCH') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('DISABLED_ACCOUNT')) { return $null }

        # SHARED_MBX_CANDIDATE (2026-09-03, run 20260903_135829): 040-Dormant and
        # 030-NeverSignedIn emit this tag INSTEAD OF the DORMANT / NEVER_SIGNED_IN parents
        # the list above names, so a receive-only mailbox whose conversion is booked
        # (Tier 2, MDO-netted) was ALSO offered this scenario's no-Teams swap -- two Tier-2
        # cards summed on one seat (242.28 against a 229.20 stack) with incompatible advice.
        # STAMP-aware via -IncludeHedged, not savings-aware (adversarial review):
        # the archive-/oversize-BLOCKED
        # candidate keeps the licence, and there this swap is the live alternative -- but a
        # HEDGED candidate (040/030's PSTN-unmeasured hedge zeroes the figure while the
        # conversion stays the advice) also books 0, and booking the swap beside it put a
        # 93.48 no-Teams delta on a seat the same report says to convert. So every candidate
        # rec is a claim UNLESS it carries Metadata.ConversionBlocked (stamped only on the
        # blocked arms, 040:~794 / 030:~730).
        #
        # 2026-09-03 same-seat sweep: the predicate that used to be inlined here now lives in
        # Helpers as Test-SharedMbxConversionClaimed, because the matrix found eight more
        # scenarios with the identical exposure and a private copy is the drift that hid
        # BF-008. Behaviour is unchanged -- the helper is the same block, property guard and
        # stamp check included.
        if (Test-SharedMbxConversionClaimed $priorResults -IncludeHedged) { return $null }

        # 081-BusinessToFrontline (Priority 81) proposes an F3/F1 replacement for the SAME seat
        # this scenario would swap to a no-Teams variant. They are mutually exclusive -- and the
        # targets even disagree about Teams, since F3 bundles it while the no-Teams variant
        # removes it -- but both recs are Tier 2, so OutputWriter SUMS them. On the run that
        # surfaced this (2026-07-27) that booked EUR 94.08 against a EUR 104.40 Office 365 E1
        # seat, implying it costs EUR 10.32/yr afterwards: cheaper than either target really is,
        # when the best any single action achieves is EUR 60.24. This list gained ten tags over
        # time but never gained FRONTLINE_DOWNGRADE when 081 was introduced in PR #111.
        #
        # SAVINGS-AWARE, mirroring 190-Arbitrage.ps1:56-57's guard for this exact tag: 081 also
        # emits Review/Savings=0 cards when it is BLOCKED (archive, hold, oversize mailbox,
        # price inversion, EXO unverified). Those are hedges, not claims on the seat, and must
        # not suppress a still-valid no-Teams switch. Dictionary indexer throws on a missing
        # key, so ContainsKey has to be tested first.
        $frontlineDowngradeClaimed = $priorResults.ContainsKey('FRONTLINE_DOWNGRADE') -and
            (@($priorResults['FRONTLINE_DOWNGRADE'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)
        if ($frontlineDowngradeClaimed) { return $null }

        # BF-078 (same-seat class a): 085-SuiteInversion (Priority 85, runs first) prices
        # consolidating this user's E3 + paid add-ons INTO an E5 suite, replacing the very
        # base licence this scenario would swap for its no-Teams twin. Every E3 spelling in
        # 085's E3Suites trigger is also in this scenario's $teamsBundledSkus list, both recs
        # are Tier 2, and OutputWriter SUMS them -- so one seat books an upgrade delta and an
        # unbundling delta at once, on two mutually exclusive destination SKUs.
        #
        # SKU-PRECISE since cubic PR #165, like the FRONTLINE guard further down -- and the
        # TEST therefore lives with that guard, below $tuSku, because there is nothing to
        # compare a claim against until this scenario has picked its own suite. The claimed
        # set is collected here, where the sibling tag guards live.
        #
        # 085 now stamps its BASE alongside the absorbed add-ons (085:247 carries the
        # reasoning and the measured blast radius). Before that it stamped add-ons only, and
        # the earlier tag-wide form of this guard deleted a real no-Teams saving whenever 085
        # claimed a DIFFERENT suite on the same seat -- both scenarios scan SkuList
        # independently and emit at most one rec, so on a two-suite co-hold they land on
        # different seats (085 picks the first E3Suites member, which includes no-Teams
        # spellings this scenario's trigger list does not carry at all).
        #
        # SAVINGS-AWARE, and E5_CONSOLIDATION is deliberately absent from the tag list: it is
        # 085's always-Savings=0 variant (the add-ons do not exceed E5's price, so the note
        # is about single-SKU tidiness, not money) and it must keep co-firing with a real
        # no-Teams saving -- the reference run carries exactly that pair on a live seat at
        # EUR 93.48. A blanket ContainsKey here would have deleted it. It also stamps no
        # FlaggedSkus at all, so the SKU test below would drop it regardless.
        $suiteInversionClaimedSkus090 = if ($priorResults.ContainsKey('SUITE_INVERSION')) {
            @($priorResults['SUITE_INVERSION'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }

        # MICROSOFT365_E5 added 2026-07-12 (external-review money batch): the modern E5
        # partnumber was the ONE E5 spelling missing here while 250-AudioConfShelfware and
        # 256-ExoOnlyDowngrade both recognize it -- so this scenario (the interceptor whose
        # TEAMS_UNBUNDLING claim keeps 250 and 256 apart) never engaged for it, letting an
        # email-only MICROSOFT365_E5 holder collect BOTH a 250 audio-conf swap AND a 256
        # standalone-Exchange swap with overlapping euros and contradictory targets.
        # DR-020b (PR-2 Task 17, 2026-07-19): five more Teams-bundled spellings, each verified
        # against Learn's licensing-service-plan-reference (TEAMS1 in the service-plan list):
        # SMB_BUSINESS_ESSENTIALS = Business Basic prepaid legacy; SMB_BUSINESS_PREMIUM =
        # "Microsoft 365 Business Standard - Prepaid Legacy" (Business STANDARD, not Premium --
        # its no-Teams target below follows the real product); M365_F1 = the base F1 spelling
        # (only M365_F1_COMM was covered); SPE_E5_NOPSTNCONF / SPE_E5_CALLINGMINUTES = E5
        # variants, both TEAMS1 + MCOEV. M365_BUSINESS_BASIC deliberately still absent: it is
        # NOT a Learn string ID (Business Basic = O365_BUSINESS_ESSENTIALS / SMB_BUSINESS_ESSENTIALS).
        # Microsoft_365_E3_Extra_Features REMOVED (adversarial-review fix, 2026-07-19): Learn
        # (GUID f5b15d67) shows it bundles NO TEAMS1 at all (Avatars/Bing Chat Enterprise/
        # Clipchamp/Loop/Universal Print/Autopatch only), so it never belonged in a
        # Teams-bundled trigger list -- and because this scenario evaluates only the FIRST
        # matched SkuList entry, the unpriced add-on ahead of a genuine E3 forced the
        # Savings=0 branch and suppressed the real priced no-Teams finding for exactly the
        # co-hold shape every EA "Original" customer has.
        $teamsBundledSkus = @("SPE_E3","SPE_E5","MICROSOFT365_E3","MICROSOFT365_E5",
            "ENTERPRISEPACK","ENTERPRISEPREMIUM","ENTERPRISEPREMIUM_NOPSTNCONF",
            "SPE_E5_NOPSTNCONF","SPE_E5_CALLINGMINUTES",
            "SPB","O365_BUSINESS_PREMIUM","M365_BUSINESS_STANDARD","O365_BUSINESS_ESSENTIALS","DESKLESSPACK","M365_F1_COMM",
            "SMB_BUSINESS_ESSENTIALS","SMB_BUSINESS_PREMIUM","M365_F1",
            "STANDARDPACK","SPE_F1")
        $teamsUnbundlingMap = @{
            'SPE_E3' = 'Microsoft_365_E3_(no_Teams)'; 'SPE_E5' = 'Microsoft_365_E5_(no_Teams)'
            'MICROSOFT365_E5' = 'Microsoft_365_E5_(no_Teams)'
            'MICROSOFT365_E3' = 'Microsoft_365_E3_(no_Teams)'
            'ENTERPRISEPACK' = 'O365_w/o_Teams_Bundle_E3'
            # Fix wave 1 (2026-07-25, FIX 4): the E5 no-Teams target was spelled
            # 'O365_w/o_Teams_Bundle_E5' (mirroring the E3 sibling's own 'O365_' prefix)
            # -- but Microsoft's own licensing-service-plan-reference is inconsistent
            # between the two: the E3 no-Teams spelling really is 'O365_w/o_Teams_Bundle_E3'
            # (Learn-verified, unchanged), while the E5 no-Teams spelling is
            # 'Office_365_w/o_Teams_Bundle_E5' (with the full 'Office_365' prefix --
            # Learn String ID cf50bae9-29e8-4775-b07c-56ee10e3776d, product name
            # "Office 365 E5 EEA (no Teams)", verified 2026-07-25). The old spelling was
            # never a real Microsoft String ID -- Resolve-SkuFriendlyName had nothing to
            # resolve it against, so it rendered raw on the card. Corrected to the real,
            # already Learn-verified, already-priced (same 35.71/mo row) spelling that
            # 085-SuiteInversion.ps1 and Helpers.psm1's own PbiProBearingSuites/
            # PremiumSuites sets already use -- money-neutral (M365SkuPricing.csv prices
            # both spellings identically), text-only fix.
            'ENTERPRISEPREMIUM' = 'Office_365_w/o_Teams_Bundle_E5'
            'ENTERPRISEPREMIUM_NOPSTNCONF' = 'Office_365_w/o_Teams_Bundle_E5'
            'SPB' = 'Microsoft_365_Business_Premium_(no_Teams)'; 'O365_BUSINESS_PREMIUM' = 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS'
            # Modern Business Standard partnumber (verified against Learn in the 2026-06
            # audit for 270/271); the legacy O365_BUSINESS_PREMIUM entry above only
            # covered pre-NCE tenants.
            'M365_BUSINESS_STANDARD' = 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS'
            'O365_BUSINESS_ESSENTIALS' = 'Microsoft_365_Business_Basic_EEA_(no_Teams)'
            'DESKLESSPACK' = 'Office_365_F3_EEA_(no_Teams)'; 'M365_F1_COMM' = 'Microsoft_365_F1_EEA_(no_Teams)'
            'STANDARDPACK' = 'Office_365_E1_(no_Teams)'; 'SPE_F1' = 'Microsoft_365_F3_EEA_(no_Teams)'
            'SMB_BUSINESS_ESSENTIALS' = 'Microsoft_365_Business_Basic_EEA_(no_Teams)'
            # Business STANDARD target -- Learn: SMB_BUSINESS_PREMIUM is Business Standard
            # Prepaid Legacy despite the partnumber's "PREMIUM" suffix.
            'SMB_BUSINESS_PREMIUM' = 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS'
            'M365_F1' = 'Microsoft_365_F1_EEA_(no_Teams)'
            # Variant-preserving (RC4 class): the without-Audio-Conferencing base maps to the
            # no-Teams twin that is ALSO without Audio Conferencing -- never to the plain
            # no-Teams E5, which would silently re-add Audio Conferencing to the comparison.
            'SPE_E5_NOPSTNCONF' = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing'
            # SPE_E5_CALLINGMINUTES has NO map entry on purpose: no no-Teams variant with
            # Calling Minutes exists, so it takes the savings-0 informational branch instead
            # of being pointed at a target that would drop the calling plan.
        }
        # Register item 38 (owner decision 2026-12-30): the pick is the first Teams-bundled license that 070 has NOT put forward (the claim read further down, moved into the pick), so
        # the card no longer depends on the order of the license list. With every such license claimed there is no pick.
        $tuSku = $ctx.SkuList | Where-Object { $_ -in $teamsBundledSkus -and -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $_ -HoldSafe) } | Select-Object -First 1
        if (-not $tuSku) { return $null }

        # 080-FrontlinePipeline (Priority 80, runs first) proposes a DIFFERENT mutually
        # exclusive swap (F3/F1 standard target, or an E1/Business-Basic FRONTLINE_RESCUE)
        # for the SAME premium-suite/web-mobile-only/zero-Teams seat this scenario would
        # swap to a no-Teams variant -- both Tier 2, so OutputWriter SUMS them.
        # FRONTLINE_BLOCKED is deliberately excluded: it is always Savings=0 (080 could
        # not find a viable F3/rescue target for this seat), so a blocked F3 candidate can
        # still take this no-Teams swap. SAVINGS-AWARE, mirroring the FRONTLINE_DOWNGRADE
        # guard above. ContainsKey has to be tested first (indexer throws on a missing key).
        # SKU-PRECISE (code-review follow-up, cubic PR #142): a user can hold TWO different
        # premium suites (e.g. SPB + SPE_E3) -- 080 emits at most one rec, about ITS OWN
        # matched suite, which may not be $tuSku (090 also emits at most one rec, about the
        # FIRST Teams-bundled SKU in SkuList order -- the two scans can pick different
        # SKUs). A positive 080 claim about a DIFFERENT seat must not suppress this one, so
        # match against 080's own Metadata.FlaggedSkus rather than trusting the tag alone.
        $frontlineClaimedSkus = @()
        foreach ($frontKey in @('FRONTLINE', 'FRONTLINE_RESCUE')) {
            if ($priorResults.ContainsKey($frontKey)) {
                $frontlineClaimedSkus += @($priorResults[$frontKey] | Where-Object { $_.Savings -gt 0 } |
                    ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
            }
        }
        if ($frontlineClaimedSkus -contains $tuSku) { return $null }
        # Seat sweep of register item 38 (2027-01-01): where a frontline card prices a suite that 070 removes as a duplicate, the frontline plan is
        # proposed for the person, and a no-Teams swap of the suite that stays beside it proposes a second, different plan for the same person. This card stands down there, as
        # it did before item 38 moved its pick. Savings-aware (the list above holds booked cards only) and limited to a frontline card on a license 070 put forward. TWIN: 255.
        # Since register item 70 080 no longer picks such a suite, so no card of today reaches this line: it stays for a frontline card that would.
        if (@($frontlineClaimedSkus | Where-Object { Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $_ -HoldSafe }).Count -gt 0) { return $null }

        # BF-078, SKU-precise half (see the $suiteInversionClaimedSkus090 collection block
        # above): 085-SuiteInversion prices consolidating a base + its paid add-ons INTO an
        # E5 suite. When that base IS the suite this scenario would swap for its no-Teams
        # twin, the two are mutually exclusive replacements for one licence and OutputWriter
        # would sum them; when it is a different suite on the same seat, this finding stands.
        if ($suiteInversionClaimedSkus090 -contains $tuSku) { return $null }

        # 070-DuplicateDetection (Priority 70, runs first) puts a licence forward for removal when another held licence already covers it -- Microsoft 365 E5 beside the E5 with Calling
        # Minutes, which carries everything E5 does -- and stamps it. A no-Teams swap of a licence on its way out is void advice, and both cards are Tier 2, so OutputWriter SUMS them:
        # E5 + E5 with Calling Minutes + Visio booked 825.96 on the 732.48 E5. SKU-PRECISE against the pick, the guard 180 and 250 carry on the same stamp: a claim on ANOTHER licence
        # leaves this finding live. Since register item 38 the claim is read in the pick itself (above): a claimed license is never picked, and the swap of the one that stays is
        # proposed whatever the list order. -HoldSafe as on the dormancy read above and on 180's and 250's guard for this stamp (no 070 card carries the hold stamp today).

        # RC6 ord 30: TeamsTotal (chat + private chat + 1:1 VoIP/video calls + meetings)
        # structurally excludes PSTN calling, so on Teams-Phone-bearing suites a user whose
        # only Teams usage is PSTN telephony read a false "0 Teams activity" statement and
        # was offered a no-Teams switch that would strip their working phone line. Only
        # the E5-family SKUs in this scenario's trigger list actually bundle Teams Phone
        # (PhoneSystem) -- verified against M365SkuData.json's planCapabilities, where
        # every other SKU here has PhoneSystem false or unmodeled. MICROSOFT365_E5 joined
        # the trigger list 2026-07-12 and belongs here too: planCapabilityAliases maps it
        # to SPE_E5 (PhoneSystem true) and its suiteIncludes carry MCOEV.
        # SPE_E5_NOPSTNCONF / SPE_E5_CALLINGMINUTES (DR-020b): both carry MCOEV per Learn's
        # service-plan list -- "without Audio Conferencing" removes MCOMEETADV, not Phone System.
        $teamsPhoneSkus = @('SPE_E5', 'MICROSOFT365_E5', 'ENTERPRISEPREMIUM', 'ENTERPRISEPREMIUM_NOPSTNCONF',
            'SPE_E5_NOPSTNCONF', 'SPE_E5_CALLINGMINUTES')
        # Audit finding 32: the swap takes Teams away from the suite, and a telephone service needs Teams. Asked before any
        # arm below, the ones that book nothing included: their remediation package proposes the same swap.
        $tuNoTeamsSku = if ($teamsUnbundlingMap.ContainsKey($tuSku)) { $teamsUnbundlingMap[$tuSku] } else { $null }
        $phoneGate090 = Get-LoaTeamsPhoneGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($tuSku) -TargetSkus @($tuNoTeamsSku)
        # A recorded call contradicts "0 Teams activity" (the report counts no telephone calls), so no card is written, whatever the gate's
        # state: without a voice license the gate has no telephone service to hold and answers None (owner, 2026-12-30; 256 does the same).
        if ($phoneGate090.CallsRecorded) { return $null }
        $tuPstnCaveat = ""
        if ($tuSku -in $teamsPhoneSkus -and -not (Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant).Authoritative) {
            $tuPstnCaveat = " This suite includes Teams Phone (PSTN calling) -- PSTN call records were not available to verify telephony usage separately from Teams chat/meetings; verify no active phone line is in use before switching."
        }

        # Batch 2 (co-held disclosure): the RC6 PSTN caveat above covers only suite-BUNDLED
        # Teams Phone on the E5-family SKUs -- a co-held STANDALONE Teams-dependent add-on
        # (Teams Phone / calling plan / Audio Conferencing / Teams Premium) would lose its
        # required Teams base in the no-Teams swap too, and ctx.TeamsTotal structurally
        # excludes PSTN calling (RC6 ord 30), so a desk-phone-only user gets here where the call log is missing or incomplete.
        # Cubic (PR #83, Finding 1): -ReplacedSku suppresses the note when another held
        # SKU (a co-held standalone Teams license or a second Teams-bundling suite) keeps
        # a Teams base alive after the swap -- the warning would otherwise be false.
        $tuAddonNote = Get-TeamsDependentAddonNote -SkuList $ctx.SkuList -SkuData $tenant.SkuData -ReplacedSku $tuSku

        # BF-057 text lockstep (RC2 rule -- a claim must not outrun its evidence). With the
        # gate widened above, the surviving population is genuinely silent across chats,
        # calls, meetings attended, meetings organized AND every Teams client platform --
        # but only when the teamsDeviceUsage report actually downloaded. When it did not,
        # the device half of that sentence rests on unmeasured inputs, so the card says so.
        # Report-level token, never the per-user 'TeamsDeviceUsage' missing-data token: a
        # zero-Teams user legitimately has no device row, and reading that absence as
        # missing data would hedge every card this scenario exists to produce (BF-109).
        # Savings/Tier/Confidence deliberately unchanged -- the teamsActivity evidence is
        # measured, so this is a disclosure, not a demotion.
        $tuDeviceMeasured = $tenant -and $tenant.ContainsKey('AvailableData') -and
                            (@($tenant.AvailableData) -contains 'TeamsDeviceData')
        $tuDeviceCaveat = if ($tuDeviceMeasured) { "" } else {
            " The Teams device usage report was not collected for this run, so Teams desktop, web and mobile client activity could not be corroborated -- consider confirming no Teams client is in use before switching."
        }

        # Batch 3 Item 11a: ADMIN_REVIEW (Priority 60) has already run when 090 evaluates.
        $tuAdminNote = if ($priorResults.ContainsKey('ADMIN_REVIEW')) {
            " A separate assessment reviews whether this admin account needs a productivity license at all. If the license moves to another user, re-assess that user's own Teams usage first -- this account's zero-Teams evidence does not transfer."
        } else { "" }

        $tuCurrentPrice = Get-SkuMonthlyPrice $tuSku
        $tuNoTeamsPrice = if ($tuNoTeamsSku) { Get-SkuMonthlyPrice $tuNoTeamsSku } else { [decimal]0 }
        $tuDelta = $tuCurrentPrice - $tuNoTeamsPrice
        $tuAnnualSave = [math]::Round($tuDelta * 12, 2)

        $rec = [Recommendation]::new()
        # Code-review follow-up (cubic, PR #142): downstream same-seat defers (145/190/255)
        # need to know WHICH held suite this rec is about, not just that TEAMS_UNBUNDLING
        # fired -- a user holding two different Teams-bundled suites could otherwise have
        # an unrelated seat's savings wrongly suppress a different scenario's finding.
        $rec.Metadata.FlaggedSkus = [string[]]@($tuSku)
        # 2026-11-02 (owner decision D-K3 of PR #392): the replacement this card proposes, for the one later card that
        # reads it -- 205-ExchangeKiosk, which otherwise reads the FlaggedSkus claim on a Kiosk-providing suite
        # (Microsoft 365 F3, Office 365 F3) as that Kiosk leaving the seat, although the no-Teams edition carries the same
        # Kiosk mailbox (Helpers' Get-KioskKeepingSwapTarget). ONE string, the same $tuNoTeamsSku the text and the price
        # read; absent where the map names no target (the SPE_E5_CALLINGMINUTES arm), so a reader finds no key rather
        # than an empty one. It rides beside FlaggedSkus on every arm, booked or at zero: the readers of both stamps are
        # savings-aware, so a card at 0 claims nothing with either.
        if ($tuNoTeamsSku) { $rec.Metadata.SwapTargetSku = [string]$tuNoTeamsSku }
        $rpDays =if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }

        # Activity contrast: what the user IS doing (validates the "0 Teams" finding)
        $contrastParts = [System.Collections.Generic.List[string]]::new()
        if ($ctx.EmailTotal -gt 0) { [void]$contrastParts.Add("$(Get-LoaCountPhrase -Count $ctx.EmailTotal -Singular 'email' -Plural 'emails')") }
        if ($ctx.SPTotal -gt 0) { [void]$contrastParts.Add("$(Get-LoaCountPhrase -Count $ctx.SPTotal -Singular 'SharePoint action')") }
        if ($ctx.ODTotal -gt 0) { [void]$contrastParts.Add("$(Get-LoaCountPhrase -Count $ctx.ODTotal -Singular 'OneDrive action')") }
        $contrastNote = if ($contrastParts.Count -gt 0) { " Active elsewhere: $($contrastParts -join ', ')." } else { "" }

        if ($phoneGate090.Blocked) {
            $tuPriceLabel = if ($tuCurrentPrice -gt 0) { " ($([char]0x20AC)$($tuCurrentPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo)" } else { "" }
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $tuSku)$tuPriceLabel but shows 0 Teams activity in the last $rpDays days.$contrastNote A switch to the edition without Teams is not proposed while the telephone service is open.$($phoneGate090.Note)"
            Set-LoaTeamsPhoneHold -Rec $rec -RemovedSkus @($tuSku)
            return $rec
        }

        if ($tuDelta -gt 0 -and $tuNoTeamsPrice -gt 0) {
            # Task C8 (2026-07-25) / fix wave 1 (FIX 7, 2026-07-25): $tuHasDesktopApps and
            # $copilotNote090 are only ever used inside this priced branch (the generic
            # fallback else-branch below never names a specific target SKU), so both are
            # computed here rather than unconditionally above.
            #
            # Desktop-app entitlement: every no-Teams target here only ever strips TEAMS1
            # -- desktop Office app entitlement (OFFICESUBSCRIPTION / O365_BUSINESS)
            # carries over unchanged from whatever the CURRENT suite already has
            # (verified: Microsoft 365 E3 (no Teams) still lists OFFICESUBSCRIPTION in
            # M365SkuData.json, unlike Office 365 E1 (no Teams), which never had desktop
            # apps to begin with) -- so the desktop-apps determination reads the SOURCE
            # sku's own SuiteIncludes entry (always populated for every SKU that reaches
            # this branch) rather than the target's, which is missing for some no-Teams
            # spellings (e.g. Office_365_F3_EEA_(no_Teams)).
            $tuHasDesktopApps = $false
            if ($tenant -and $tenant.SkuData -and $tenant.SkuData.ContainsKey('SuiteIncludes') -and
                $tenant.SkuData.SuiteIncludes.ContainsKey($tuSku)) {
                $tuIncludes = @($tenant.SkuData.SuiteIncludes[$tuSku])
                $tuHasDesktopApps = ($tuIncludes -contains 'OFFICESUBSCRIPTION') -or ($tuIncludes -contains 'O365_BUSINESS')
            }
            # Fix wave 2 (CRITICAL, FIX 1): fix wave 1 hardcoded -TargetKeepsTeams
            # $false unconditionally, reasoning that "this scenario's entire action IS
            # removing the Teams entitlement" -- true of the SOURCE SKU ($tuSku, always
            # a verified Teams-bundling base per $teamsBundledSkus), but the swap only
            # removes $tuSku itself. It said nothing about a co-held standalone Teams
            # SKU (e.g. Microsoft_Teams_EEA_New -- Get-TeamsDependentAddonNote's own
            # docstring names this exact configuration as its real-tenant reference
            # case, and this file's own PR history documents it as an intentional
            # 070/090 co-fire) or a second, untouched Teams-bundling suite -- both of
            # which keep the account's Teams entitlement alive regardless of what
            # $tuNoTeamsSku itself bundles. That was a USER-CAPABILITY claim computed
            # from TARGET-SUITE membership alone -- flatly false for either co-hold
            # shape. Get-TeamsContinuityForSwap checks the target's own SuiteIncludes
            # bundle (never TEAMS1 for any spelling in $teamsUnbundlingMap, verified)
            # OR any other held SKU (excluding $tuSku, which will not survive the
            # swap) via the same walk $tuAddonNote above already uses -- so this note
            # and $tuAddonNote can never disagree about whether Teams survives.
            # -RequireSourceHadTeams deliberately omitted: $tuSku is independently
            # guaranteed Teams-bundling by construction, so the result is always a
            # plain $true/$false, never $null.
            $tuTeamsKept = Get-TeamsContinuityForSwap -SkuList $ctx.SkuList -ReplacedSku $tuSku -TargetSku $tuNoTeamsSku -SkuData $tenant.SkuData
            # -TargetSku/-SkuData also passed (fix wave 1, FIX 2/3) so a held
            # Microsoft_365_Copilot_Business seat's eligibility on this specific
            # target can be confirmed rather than assumed.
            $copilotNote090 = Get-CopilotCoHeldNote -SkuList $ctx.SkuList -TargetSku $tuNoTeamsSku -TargetName (Resolve-SkuFriendlyName $tuNoTeamsSku) -TargetHasDesktopApps $tuHasDesktopApps -TargetKeepsTeams $tuTeamsKept -SkuData $tenant.SkuData
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $tuSku) ($([char]0x20AC)$($tuCurrentPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but shows 0 Teams activity in the last $rpDays days.$contrastNote Switching to $(Resolve-SkuFriendlyName $tuNoTeamsSku) ($([char]0x20AC)$($tuNoTeamsPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) is an option. Savings: $([char]0x20AC)$($tuDelta.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($tuAnnualSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$tuDeviceCaveat$tuPstnCaveat$tuAddonNote$tuAdminNote$copilotNote090$($phoneGate090.Note)"
            $rec.Savings = $tuAnnualSave
        } else {
            # SIG-75 (signal sweep 2026-08-28): "The equivalent 'Without Teams' SKU may be
            # an option" contradicted this branch's own routing -- on the deliberate
            # SPE_E5_CALLINGMINUTES no-map case the recorded decision (:182-184) is that no
            # such target exists BECAUSE it would drop the calling plan, and the other
            # arrivals here are price facts the branch already holds ($tuNoTeamsSku /
            # $tuNoTeamsPrice / $tuCurrentPrice). Four determined forms; the ROUTING and
            # Savings=0 are unchanged, only the wording stops proposing a swap the branch
            # decided not to propose.
            $tuOptionSentence = if (-not $tuNoTeamsSku) {
                if ($tuSku -eq 'SPE_E5_CALLINGMINUTES') {
                    "No 'Without Teams' variant with bundled Calling Minutes exists -- a no-Teams swap would drop the calling plan, so no swap target is proposed."
                } else {
                    "No equivalent 'Without Teams' SKU is on file for this suite, so no swap target is proposed."
                }
            } elseif ($tuNoTeamsPrice -le 0) {
                "The equivalent 'Without Teams' SKU ($(Resolve-SkuFriendlyName $tuNoTeamsSku)) is not in the price catalogue, so the delta could not be quantified -- review whether the swap is worthwhile once pricing is confirmed."
            } elseif ($tuCurrentPrice -le 0) {
                "The current suite is not in the price catalogue, so the delta to $(Resolve-SkuFriendlyName $tuNoTeamsSku) could not be quantified -- review whether the swap is worthwhile once pricing is confirmed."
            } else {
                "The equivalent 'Without Teams' SKU ($(Resolve-SkuFriendlyName $tuNoTeamsSku)) is not priced lower than the current suite, so the swap would not reduce cost."
            }
            $rec.Text = "Assigned a suite that bundles Teams but shows 0 Teams activity in the last $rpDays days.$contrastNote $tuOptionSentence$tuDeviceCaveat$tuPstnCaveat$tuAddonNote$tuAdminNote"
            $rec.Savings = 0
        }
        # Batch 2 judgment call (flagged in the PR body): a swap that would strip a paid
        # add-on's base license is not a Medium-confidence right-sizing -- demote to Review
        # so a human confirms the add-on's fate first.
        # A proven zero on an E5 (finding 32) keeps the saving at Review: a quiet period cannot show that no number is assigned.
        $rec.Confidence = if ($tuAddonNote -or $phoneGate090.State -eq 'Quiet') { 'Review' } else { 'Medium' }; $rec.Tier = 2
        return $rec
    }
}
