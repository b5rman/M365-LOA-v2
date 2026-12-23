# 285-PurviewUnderutilized.ps1 - E5 compliance entitlement vs actual Purview deployment
# Detects: E5 users where the tenant's Purview deployment does not justify the E5 premium.
#
# DLP tier logic (per Microsoft feature matrix):
#   E3 includes: DLP for Exchange, SharePoint, OneDrive (standard workloads)
#   E5 adds:     DLP for Teams Chat, Endpoint DLP (premium workloads)
#
# Per-user DLP scoping: when DLP policies target specific users/groups (not "All"),
# ComplianceCollection resolves email addresses from ExchangeLocation, TeamsLocation,
# OneDriveLocation into a DlpUserScope lookup. This scenario uses it to differentiate
# "user in DLP scope" from "user NOT in any DLP scope" -- instead of repeating the
# same tenant-level finding for every E5 user.
#
# Sub-tags:
#   PURVIEW_UNDERUTILIZED  - zero DLP + zero labels + zero retention (no Purview at all)
#   PURVIEW_DLP_OVERLAP    - tenant-wide E3 DLP, no E5-exclusive workload (Teams/Endpoint) enforced tenant-wide;
#                            or a tenant-wide premium policy in simulation mode only, for an account no policy names
#   PURVIEW_DLP_SCOPE      - DLP policies exist but narrowly scoped (not tenant-wide)
#   PURVIEW_DLP_EXCLUDED   - scoped DLP exists but user is not in any detected scope
#
# Requires: ComplianceData from ComplianceCollection.psm1 in TenantContext.
# Uses per-user activity data (email, Teams chat, external sharing, mailbox size) to
# produce a specific risk profile rather than a generic advisory.
@{
    Tag = 'PURVIEW_UNDERUTILIZED'; Category = 'Compliance Posture Review'; Tier = 3; Confidence = 'Review'; Priority = 285
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        # Gate: need compliance posture data
        if (-not $tenant.ContainsKey('ComplianceData') -or -not $tenant.ComplianceData.Loaded) { return $null }

        # Only flag licensed, enabled, non-resource users
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment -or $ctx.IsPhoneResource) { return $null }
        if ($ctx.IsGuest) { return $null }
        # 2026-10-09 route ruling: advice about using or fitting a licence that a booked whole-account route removes is void (Helpers' Test-WholeAccountRouteBooked: savings-aware, no hold-safe reading).
        if (Test-WholeAccountRouteBooked $priorResults) { return $null }

        # Only flag users with E5-level compliance capabilities
        if (-not $ctx.Capabilities) { return $null }
        $hasE5Compliance = ($ctx.Capabilities['eDiscoveryPremium'] -eq $true -and
                           $ctx.Capabilities['AuditPremium'] -eq $true -and
                           $ctx.Capabilities['InsiderRisk'] -eq $true)
        if (-not $hasE5Compliance) { return $null }

        $compData = $tenant.ComplianceData

        # -- Per-user activity profile (shared across all paths) --
        $odExtShared   = if ($ctx.OneDrive)    { ConvertTo-NumericField $ctx.OneDrive.'Shared Externally File Count' }    else { 0 }
        $spExtShared   = if ($ctx.SharePoint)  { ConvertTo-NumericField $ctx.SharePoint.'Shared Externally File Count' }  else { 0 }
        $totalExtShared = $odExtShared + $spExtShared

        $actProfile = [System.Collections.Generic.List[string]]::new()
        if ($ctx.EmailTotal -gt 0) { [void]$actProfile.Add("$(Get-LoaCountPhrase -Count $ctx.EmailTotal -Singular 'email' -Plural 'emails')") }
        if ($ctx.TeamsChatMsg -gt 0) { [void]$actProfile.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsChatMsg -Singular 'Teams Chat message')") }
        if ($totalExtShared -gt 0) { [void]$actProfile.Add("$totalExtShared files shared externally") }
        if ($ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 5120) {
            $mbGB = [math]::Round($ctx.MailboxSizeMB / 1024, 1)
            [void]$actProfile.Add("${mbGB} GB mailbox")
        }
        $profileNote = if ($actProfile.Count -gt 0) { " Activity in report period: $($actProfile -join ', ')." } else { "" }

        # Low-activity flag: minimal email, no external sharing, negligible Teams chat, non-admin
        $isLowActivity = ($ctx.EmailTotal -lt 30 -and $totalExtShared -eq 0 -and $ctx.TeamsChatMsg -lt 10 -and -not $ctx.IsAdmin -and -not (Test-LoaAdminStatusUnresolved -Ctx $ctx))

        # -- E5 workload usage detection (beyond Purview) --
        # RC6 ord 92/93: split genuine PER-USER USAGE evidence ($e5Workloads, which feeds the
        # PURVIEW_DLP_EXCLUDED suppression gate below -- a real reason THIS user's E5 is
        # justified) from pure Capabilities ENTITLEMENT flags ($e5Entitlements). The Defender
        # flags (MdeP2OrBusiness/CloudAppSecurity/DefenderForIdentity) are true for ~every E5
        # holder regardless of actual usage -- rendering them as "detected"/"in use" and
        # feeding the suppression gate was circular ("your E5 is justified because you hold
        # E5") and made PURVIEW_DLP_EXCLUDED structurally unreachable for most E5 holders.
        # Entitlements are still surfaced as informational context, never as justification.
        $e5Workloads = [System.Collections.Generic.List[string]]::new()
        $e5Entitlements = [System.Collections.Generic.List[string]]::new()
        # RC7 ordinal 91: a third bucket for signals that are real per-user context but are
        # NOT E5-exclusive (unlike $e5Workloads) and must NEVER feed the "downgrading would
        # remove this" claim or the PURVIEW_DLP_EXCLUDED suppression gate below -- an
        # E3-covered capability can't justify keeping E5.
        $e5NonExclusiveWorkloads = [System.Collections.Generic.List[string]]::new()

        # ord 93: ctx.TeamsCalls (1:1 VoIP/video call count, available on ANY Teams license)
        # is not PSTN evidence -- use the shared PSTN-authority-with-fallback helper so a
        # confirmed-zero PSTN log is never overridden by a nonzero VoIP proxy, and a proxy
        # count is always labeled as unverified.
        # BF-023 (VoIP half): ord 93 relabeled the proxy but still filed it in $e5Workloads,
        # the bucket that feeds the PURVIEW_DLP_EXCLUDED suppression gate below. So on any
        # tenant without CallRecords.Read.All -- where no PSTN log was collected at all -- a
        # bare VoIP/video call count silently deleted the finding, the same category error
        # ord 92 fixed for the entitlement flags: an unverified proxy standing in for
        # confirmed per-user usage evidence. Only the AUTHORITATIVE arm may suppress now; the
        # proxy is carried separately and disclosed as context.
        # IMPORTANT 5 (PR-A final wave): the G3 unit-noun class reaches HERE too. The earlier
        # sweeps were anchored on $ctx.<Counter> reads, so the three call counts below --
        # sourced from $pstnEvidence.CallCount and $voipProxyCalls -- were skipped, and all
        # three are -gt 0 gated and reachable at exactly 1. The first one adds to the SAME
        # $e5Workloads list that already renders "1 Risk-based CA policy" correctly, so one
        # rendered list printed "(1 calls)" beside it. All three go through Get-LoaCountPhrase.
        $pstnEvidence = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
        $voipProxyCalls = 0
        if ($pstnEvidence.HasUsage) {
            if ($pstnEvidence.Authoritative) {
                [void]$e5Workloads.Add("Teams Phone / PSTN calling ($(Get-LoaCountPhrase -Count $pstnEvidence.CallCount -Singular 'call'))")
            } else {
                $voipProxyCalls = $pstnEvidence.CallCount
            }
        }
        # ONE shared disclosure, rendered wherever the proxy would otherwise read as confirmed
        # telephony -- built in a single place so the workload note and the
        # PURVIEW_DLP_EXCLUDED negative below cannot drift apart. It states all three facts the
        # reader needs: the activity exists, it is not confirmed PSTN, and it did not suppress
        # this assessment.
        # PR S6 (assessment-text plan, Task 6): the first sentence chained four clauses into
        # 45 rendered words. Same two sentences, re-cut at the fact boundary -- what the count
        # measures and what it is not, then what follows from that. Every RC6 ord-93 fact
        # survives: the count, that it is VoIP/video available on any Teams license, that it is
        # not confirmed PSTN or Audio Conferencing dial-in, that it did not justify E5, and the
        # verify action.
        #
        # The SECOND sentence now leads NOTE:. That is not budget arithmetic -- it is what the
        # sentence is: an unmeasured-data caveat that changes what the reader should do before
        # acting (the plan's own test for a callout). Both sentences of a two-sentence note
        # must not straddle the callout boundary, so exactly one carries the token and the
        # other stays a measurement statement -- the fix-wave-2 dangling-continuation rule.
        $voipProxyNote = if ($voipProxyCalls -gt 0) {
            " Teams calling activity was recorded for this user ($(Get-LoaCountPhrase -Count $voipProxyCalls -Singular 'VoIP/video call')), but that count measures VoIP and video calls available on any Teams license -- not confirmed PSTN or Audio Conferencing dial-in usage. NOTE: this count was therefore not treated as E5 justification here -- verify actual PSTN usage before treating this user's E5 voice entitlement as in use."
        } else { "" }
        # CodeRabbit (pre-merge): organizing a Teams meeting says nothing about whether any
        # participant used Audio Conferencing (PSTN dial-in) -- it could be an all-VoIP
        # Teams-client meeting. Real dial-in usage is already captured above via
        # Test-HasPstnEvidence (getPstnCalls includes conf_in/conf_out rows), so a bare
        # TeamsMeetingsOrganized count is deliberately NOT added here as a second, weaker
        # "Audio Conferencing" signal -- doing so would reintroduce the exact category
        # error ord 92/93 fixed elsewhere in this file (an unverified proxy standing in for
        # confirmed per-user usage evidence).
        if ($ctx.PimEligibleRoles -or $ctx.PimActiveRoles) {
            $pimDetail = if ($ctx.PimActiveRoles) { $ctx.PimActiveRoles } elseif ($ctx.PimEligibleRoles) { $ctx.PimEligibleRoles } else { "" }
            [void]$e5Workloads.Add("PIM roles ($pimDetail)")
        }
        $riskView = (Get-LoaCaEvidenceView $ctx).Risk
        $riskCount = $riskView.Count
        if ($riskCount) {
            [void]$e5Workloads.Add("$riskCount Risk-based CA $(if ($riskCount -eq 1) {'policy'} else {'policies'}) (requires Entra P2)")
        }
        # RC7 ordinal 91: MDO non-built-in coverage is STALE as an "E5-exclusive workload
        # downgrading would remove" claim -- MDO P1 now ships INSIDE the E3 family (July 2026
        # packaging, documented throughout this repo), so custom Safe Links/Safe Attachments/
        # anti-phish coverage at the P1 level actually SURVIVES an E5-to-E3 downgrade.
        # ctx.MdoCoverageNonBuiltIn cannot distinguish P1-level coverage from genuinely
        # E5-exclusive MDO P2 features, so it goes in its own non-exclusive bucket: surfaced
        # as context, never claimed as something E3 removes, never counted as suppression
        # justification.
        # PR S6: MdoPolicySummary can be empty (the summary is built from policy TYPES and a
        # coverage source without one renders nothing), which printed a bare "()" on the card.
        # Omit the parenthetical rather than render an empty one -- the same price-guard
        # convention this repo applies to unpriced figures.
        if ($ctx.MdoCoverageNonBuiltIn) {
            $mdoSummaryParen285 = if ([string]::IsNullOrWhiteSpace($ctx.MdoPolicySummary)) { "" } else { " ($($ctx.MdoPolicySummary))" }
            [void]$e5NonExclusiveWorkloads.Add("custom MDO policies$mdoSummaryParen285 -- covered by MDO P1, which is included in E3 as of July 2026 packaging")
        }
        if ($ctx.Capabilities) {
            # Use the field names actually emitted by Merge-UserCapabilities (Helpers.psm1).
            # Prior code referenced 'MdeP2'/'MCAS'/'DefenderIdentity' which never exist on
            # the merged capability map, so these checks were silently dead for E5 / F5_SEC /
            # IDENTITY_THREAT_PROTECTION users since the day the code was written.
            if ($ctx.Capabilities['MdeP2OrBusiness'] -eq $true) { [void]$e5Entitlements.Add("Defender for Endpoint P2") }
            if ($ctx.Capabilities['CloudAppSecurity'] -eq $true) { [void]$e5Entitlements.Add("Defender for Cloud Apps") }
            if ($ctx.Capabilities['DefenderForIdentity'] -eq $true -and $ctx.IsAdmin) { [void]$e5Entitlements.Add("Defender for Identity (admin)") }
        }
        $e5WorkloadNote = if ($e5Workloads.Count -gt 0 -or $e5Entitlements.Count -gt 0 -or $e5NonExclusiveWorkloads.Count -gt 0) {
            # PR S6: "Downgrading to E3 would remove these capabilities." was its own
            # seven-word bullet whose whole content is a property of the list it follows.
            # Folded into the list's own lead so the claim and its subject stay one bullet;
            # the RC7 adjacency requirement (the downgrade claim must attach to $usageText,
            # never to $nonExclText) is now structural rather than order-dependent.
            $usageText = if ($e5Workloads.Count -gt 0) { " E5 workloads in use for this user (downgrading to E3 would remove these): $($e5Workloads -join '; ')." } else { "" }
            $entText = if ($e5Entitlements.Count -gt 0) { " Also entitled to (license-based, not usage-verified): $($e5Entitlements -join '; ')." } else { "" }
            # RC7 ordinal 91: this clause is deliberately NOT folded into "Downgrading to E3
            # would remove these capabilities" -- these signals are NOT E5-exclusive.
            $nonExclText = if ($e5NonExclusiveWorkloads.Count -gt 0) { " Also detected but not E5-exclusive (E3 already covers these): $($e5NonExclusiveWorkloads -join '; ')." } else { "" }
            # Folded into $usageText above (PR S6) -- kept as an empty binding so the
            # concatenation below and the RC7 self-review comment that documents its position
            # both stay readable.
            $downgradeNote = ""
            # RC7 self-review fix: $downgradeNote must directly follow $usageText (the genuine
            # E5-exclusive usage it describes) -- the original concatenation order placed it
            # right after $nonExclText, so when both buckets were non-empty the downgrade claim
            # read as applying to the just-stated "E3 already covers this" MDO caveat instead,
            # reintroducing a contradiction. $nonExclText now trails as an independent,
            # clearly-separate clarification.
            "$usageText$downgradeNote$entText$nonExclText"
        } else {
            " No E5-exclusive workload usage detected beyond compliance -- verify Power BI Pro and Security Copilot SCU usage before considering E3."
        }
        # BF-023 (VoIP half): with the proxy out of $e5Workloads, a proxy-only user would
        # otherwise land on the else-branch above and read "No E5-exclusive workload usage
        # detected" with nothing qualifying it, while their card shows calling activity. The
        # negative stays true -- nothing was CONFIRMED -- so the proxy is appended rather than
        # folded into either branch, which also keeps it out of $e5NonExclusiveWorkloads (whose
        # "E3 already covers these" label is a different claim) and out of the
        # $downgradeNote gate. Empty string when there is no proxy, so every existing card is
        # byte-identical.
        $e5WorkloadNote = "$e5WorkloadNote$voipProxyNote"

        # -- Per-user DLP scope check --
        $dlpUserScope = if ($compData.ContainsKey('DlpUserScope')) { $compData.DlpUserScope } else { @{} }
        $userInDlpScope = $dlpUserScope.ContainsKey($ctx.UPN)
        $userDlpInfo = if ($userInDlpScope) { $dlpUserScope[$ctx.UPN] } else { $null }
        $dlpGroupScopeCount = if ($compData.ContainsKey('DlpGroupScopeCount')) { $compData.DlpGroupScopeCount } else { 0 }

        # The premium workloads of the policies that name this account. Where every policy that names it FOR a workload
        # runs in simulation mode, the workload is configured there, not enforced: it justifies nothing.
        $userPremium = @(if ($userInDlpScope) { @('Teams Chat','Endpoint DLP') | Where-Object { $userDlpInfo.Workloads.Contains($_) } })
        $userSimulated = @($userPremium | Where-Object {
                # A policy that names the account for another workload says nothing about this one.
                $naming = if ($userDlpInfo.ContainsKey('WorkloadPolicies')) { $userDlpInfo.WorkloadPolicies[$_] } else { $userDlpInfo.Policies }
                Test-LoaDlpTargetSimulationOnly -ComplianceData $compData -Workload $_ -PolicyName $naming
            })
        # An enforced policy the scope lookup cannot place may still cover the account: then nothing asks for enforcement.
        $userMayBeEnforced = @($userSimulated | Where-Object { Test-LoaDlpEnforcedMayReach -ComplianceData $compData -Workload $_ })
        $userEnforced = @($userPremium | Where-Object { $userSimulated -notcontains $_ })
        $userScopeVerb = if ($userSimulated.Count) { 'targeting' } else { 'covering' }
        $userPremiumClaim = @(
            if ($userEnforced.Count) { "Includes $($userEnforced -join ' and ') (E5-exclusive) -- E5 compliance entitlement is justified for this user." }
            if ($userSimulated.Count) {
                "The DLP policies that name this user for $($userSimulated -join ' and ') run in simulation mode, which enforces nothing."
                if ($userMayBeEnforced.Count) { "A DLP policy that is not in simulation mode targets $($userMayBeEnforced -join ' and ') for some users and may cover this user." }
                elseif (-not $userEnforced.Count) { 'Enforcing premium DLP would justify the E5 Compliance premium.' }
            }
        ) -join ' '

        # PATH 1: Zero Purview deployment -- no DLP, no labels, no retention
        if (-not $compData.HasAnyPurviewConfig) {
            # 2026-07-12 real-tenant audit finding: Get-DlpCompliancePolicy/Get-Label/
            # Get-RetentionCompliancePolicy each run in their own try/catch in
            # ComplianceCollection.psm1, so any ONE can fail (e.g. a Purview RBAC role
            # gap) while $compData.Loaded stays $true overall (the gate above only checks
            # the coarse Loaded flag). A "confirmed zero across the board" claim is only
            # trustworthy when all three sub-collections actually succeeded -- name which
            # ones didn't instead of asserting a confirmed zero for them. Back-compat
            # default $true when a key is absent (mirrors 260's identical fix).
            $dlpLoaded       = (-not $compData.ContainsKey('DlpPoliciesLoaded'))       -or $compData.DlpPoliciesLoaded
            $labelsLoaded    = (-not $compData.ContainsKey('SensitivityLabelsLoaded')) -or $compData.SensitivityLabelsLoaded
            $retentionLoaded = (-not $compData.ContainsKey('RetentionPoliciesLoaded')) -or $compData.RetentionPoliciesLoaded
            # Self-review caught a self-contradiction in the first draft: asserting a
            # fixed "(0 DLP, 0 labels, 0 retention)" summary and then appending a note
            # retracting one of those exact zeros as unconfirmed. Build the summary
            # dynamically instead -- a part that failed to load is never asserted as a
            # confirmed zero in the first place (byte-identical to the old fixed string
            # when all three genuinely loaded).
            $dlpPart       = if ($dlpLoaded)       { '0 DLP' }       else { 'DLP unmeasured' }
            $labelsPart    = if ($labelsLoaded)    { '0 labels' }    else { 'labels unmeasured' }
            $retentionPart = if ($retentionLoaded) { '0 retention' } else { 'retention unmeasured' }
            $configSummary = "$dlpPart, $labelsPart, $retentionPart"
            $fullyMeasured = ($dlpLoaded -and $labelsLoaded -and $retentionLoaded)
            $measurementNote = if (-not $fullyMeasured) {
                " Verify actual deployment for the unmeasured signal(s) above before treating this account's compliance entitlement as unused."
            } else { "" }

            # E5 workload disruption warnings (downgrade blockers). RC6 ord 93: reuse the
            # same PSTN-authority evidence computed above instead of a second TeamsCalls
            # (VoIP-only) read.
            $e5UsageNotes = [System.Collections.Generic.List[string]]::new()
            # BF-061 (PATH 1 de-dup): the non-authoritative arm added a second, weaker statement
            # of the SAME proxy count this card already carries through $voipProxyNote (folded
            # into $e5WorkloadNote above), so a proxy-only user read their VoIP figure twice in
            # one card. Only the AUTHORITATIVE reading belongs here: it is genuine per-user PSTN
            # usage and has no other renderer on this path. The proxy keeps the richer of the
            # two disclosures -- what the count actually measures, that it is not PSTN evidence,
            # and that it was not treated as justification -- so dropping the thinner copy loses
            # no fact. (The PLAN-batch-E tripwire warning the BF-023 author off this block
            # predates $voipProxyNote reaching PATH 1 at all.)
            if ($pstnEvidence.HasUsage -and $pstnEvidence.Authoritative) {
                [void]$e5UsageNotes.Add("Teams Phone / PSTN calling ($(Get-LoaCountPhrase -Count $pstnEvidence.CallCount -Singular 'call'))")
            }
            $usageWarning = if ($e5UsageNotes.Count -gt 0) {
                " In use: $($e5UsageNotes -join '; ')."
            } else { "" }

            # Per-user risk signals: what activity this user generates that Purview would cover.
            # PR S6 (assessment-text plan, Task 6): the first two signals REPEATED the counts
            # $profileNote states one sentence earlier ("42 files shared externally", "200
            # Teams Chat messages"), which is the plan's canonical safe-to-drop restatement --
            # this sentence's job is WHY each signal matters, not to re-quote the evidence.
            # The counts themselves are untouched in $profileNote, so no number is lost.
            $riskSignals = [System.Collections.Generic.List[string]]::new()
            if ($totalExtShared -gt 10) {
                [void]$riskSignals.Add("external file sharing -- Information Protection labeling may be relevant")
            }
            if ($ctx.TeamsChatMsg -gt 0) {
                [void]$riskSignals.Add("Teams Chat activity -- Teams Chat DLP is an E5-exclusive workload not currently deployed")
            }
            if ($ctx.IsAdmin) {
                [void]$riskSignals.Add("admin account -- Advanced Audit and Insider Risk Management are particularly relevant for privileged accounts")
            }
            $riskNote = if ($riskSignals.Count -gt 0) {
                " Risk signals: $($riskSignals -join '; ')."
            } else { "" }

            $lowActNote = if ($isLowActivity) {
                " Low activity profile -- the E5 compliance premium may not be warranted for this user."
            } else { "" }

            $rec = [Recommendation]::new()
            $rec.Tag        = 'PURVIEW_UNDERUTILIZED'
            if ($riskView.State -eq 'Unknown' -and $riskView.Note) { $rec.Metadata.CaScopeNote = $riskView.Note }
            $rec.Category   = 'Compliance Posture Review'
            $rec.Text       = "No proactive compliance configured ($configSummary).$measurementNote$profileNote$riskNote$usageWarning$lowActNote$e5WorkloadNote"
            $rec.Savings    = 0
            $rec.Confidence = 'Review'
            $rec.Tier       = 3
            $rec.Priority   = 285
            return $rec
        }

        # PATH 2: DLP exists -- check workload tier coverage and per-user scope
        if ($compData.DlpPolicyCount -gt 0) {
            # E5 Teams/Endpoint DLP deployed tenant-wide -- E5 justified, no finding. A policy in simulation mode
            # enforces nothing: where the tenant-wide premium policies are only that, the review is written.
            $premiumSimulated = Test-LoaDlpPremiumSimulationOnly -ComplianceData $compData
            if ($compData.DlpHasE5Coverage -and -not $premiumSimulated) { return $null }

            # Audit finding 37: a policy list that was not read whole proves what it holds, never what
            # it lacks, and every arm below states an absence. Back-compat: no flag reads as loaded.
            if ($compData.ContainsKey('DlpPoliciesLoaded') -and -not $compData.DlpPoliciesLoaded) { return $null }

            # Audit finding 37: a premium All whose narrowing settings were not read may be tenant-wide, so no
            # arm below can say that it is not.
            $premiumOnAll = Get-LoaDlpPremiumAllScope -ComplianceData $compData
            if ($premiumOnAll.Values -contains 'Unread') { return $null }

            # No E5-exclusive workload enforced tenant-wide: beside tenant-wide E3-level DLP, or with the premium policy
            # on All in simulation and no policy naming this account.
            if ($compData.DlpHasE3Coverage -or ($premiumSimulated -and -not $userInDlpScope)) {
                $premiumVerb = if ($premiumSimulated) { 'enforcing' } else { 'deploying' }
                # Audit finding 37: a premium policy for some users is named, in the words 260 uses, in
                # place of the statement that premium DLP is not there.
                $limitedPremium = Get-LoaDlpLimitedPremiumNote -ComplianceData $compData
                $premiumState = if ($limitedPremium) { " tenant-wide is what would justify the E5 Compliance premium. $limitedPremium" } else { '' }
                # A policy in simulation mode enforces nothing: its workload is not called covered or active.
                $e3Workloads = if ($compData.DlpE3Workloads) { $compData.DlpE3Workloads } else { "Exchange/SharePoint/OneDrive" }
                $e3Named = @($e3Workloads -split ', ')
                $simulated = @(Get-LoaDlpSimulationOnlyWorkload -ComplianceData $compData | Where-Object { $e3Named -contains $_ })
                $enforced = @($e3Named | Where-Object { $simulated -notcontains $_ })
                # If user is directly in a scoped DLP policy, mention their specific coverage
                if ($userInDlpScope) {
                    $userPolicies = $userDlpInfo.Policies -join ', '
                    $userWorkloads = ($userDlpInfo.Workloads | Sort-Object) -join ', '
                    # Beside a simulated tenant-wide premium policy, "only E3-level" holds for what is enforced, not for what is targeted.
                    $tenantWideClaim = if ($premiumSimulated) {
                                           if ($simulated.Count -eq 0) { "Tenant-wide DLP enforces only E3-level workloads (Exchange/SharePoint/OneDrive)" }
                                           elseif ($enforced.Count -eq 0) { "Tenant-wide DLP for E3-level workloads (Exchange/SharePoint/OneDrive) runs in simulation mode only" }
                                           else { "Tenant-wide DLP targets E3-level workloads (Exchange/SharePoint/OneDrive), in simulation mode only for $($simulated -join ', ')" }
                                       }
                                       elseif ($simulated.Count -eq 0) { "Tenant-wide DLP covers only E3-level workloads (Exchange/SharePoint/OneDrive)" }
                                       elseif ($enforced.Count -eq 0) { "Tenant-wide DLP targets only E3-level workloads (Exchange/SharePoint/OneDrive), in simulation mode only" }
                                       else { "Tenant-wide DLP targets only E3-level workloads (Exchange/SharePoint/OneDrive), in simulation mode only for $($simulated -join ', ')" }
                    $tenantWideNote = "$tenantWideClaim -- $premiumVerb Teams Chat or Endpoint DLP (E5-exclusive)"
                    $scopeClaim = if ($userPremiumClaim) {
                        $userPremiumClaim
                    } elseif ($limitedPremium) {
                        "$tenantWideNote$premiumState"
                    } else {
                        "$tenantWideNote is what would justify the E5 Compliance premium; neither is currently detected."
                    }
                    $rec = [Recommendation]::new()
                    $rec.Tag        = 'PURVIEW_DLP_SCOPE'
                    $rec.Category   = 'Compliance Posture Review'
                    # RC7 ordinal 94: "these E5-exclusive workloads justify the compliance premium", read right
                    # after naming policies the user IS covered by, parses as a positive claim that the premium
                    # is justified. Each claim above states the premium scope that was read instead.
                    $rec.Text       = "User is in scope of DLP policies ($userPolicies) $userScopeVerb $userWorkloads. $scopeClaim$profileNote$e5WorkloadNote"
                    $rec.Savings    = 0
                    $rec.Confidence = 'Review'
                    $rec.Tier       = 3
                    $rec.Priority   = 285
                    return $rec
                }

                # Per-user gap signals
                $gapNotes = [System.Collections.Generic.List[string]]::new()
                if ($ctx.TeamsChatMsg -gt 0) {
                    $chatSent = "sent $(Get-LoaCountPhrase -Count $ctx.TeamsChatMsg -Singular 'Teams Chat message')"
                    [void]$gapNotes.Add($(if ($limitedPremium -match 'Teams chat') { "The user $chatSent" } else { "This user $chatSent -- Teams Chat DLP (E5-exclusive) is not deployed" }))
                }
                if ($totalExtShared -gt 5) {
                    # 2026-07-26 licensing correction: this said "Information Protection
                    # labeling (E5)". MANUAL sensitivity labelling is NOT E5-exclusive --
                    # Microsoft's Purview service description lists it under "Microsoft 365
                    # E5/A5/G5/E3/A3/G3/F1/F3/Business Premium", Office 365 E3, EMS E3 and
                    # AIP P1. Only AUTOMATIC / policy-based labelling requires E5, which is
                    # exactly how 142-ComplianceCoverageReview already words it ("auto-
                    # labeling" in its advanced list). Tagging manual labelling as E5 pushes
                    # a customer who already owns the entitlement toward an upsell they do
                    # not need -- the anti-upsell rule this repo applies elsewhere.
                    [void]$gapNotes.Add("$totalExtShared files were shared externally -- Information Protection labeling may be relevant (manual labelling is included in E3 and above; automatic labelling requires E5)")
                }
                $gapNote = if ($gapNotes.Count -gt 0) { " $($gapNotes -join '. ')." } else { "" }

                $rec = [Recommendation]::new()
                $rec.Tag        = 'PURVIEW_DLP_OVERLAP'
                $rec.Category   = 'Compliance Posture Review'
                # RC7 ordinal 94: milder echo of the same ambiguity fixed above -- reworded to
                # the explicit counterfactual form.
                $premiumClose = if ($limitedPremium) { $premiumState } else { ' tenant-wide is what would justify the E5 Compliance premium; neither is currently detected.' }
                $e3Claim = if ($simulated.Count -eq 0) {
                    "Tenant-wide DLP policies are active for $e3Workloads, but these workloads are included in E3 licenses"
                } elseif ($enforced.Count -eq 0) {
                    "Tenant-wide DLP policies for $e3Workloads run in simulation mode only. E3 licenses include these workloads"
                } else {
                    "Tenant-wide DLP policies are active for $($enforced -join ', '), and in simulation mode only for $($simulated -join ', '), but these workloads are included in E3 licenses"
                }
                $rec.Text       = if ($compData.DlpHasE3Coverage) { "$e3Claim -- $premiumVerb Teams Chat or Endpoint DLP (E5-exclusive)$premiumClose$gapNote$e5WorkloadNote" }
                                  else { "$limitedPremium Enforcing Teams Chat or Endpoint DLP (E5-exclusive) tenant-wide is what would justify the E5 Compliance premium.$gapNote$e5WorkloadNote" }
                $rec.Savings    = 0
                $rec.Confidence = 'Review'
                $rec.Tier       = 3
                $rec.Priority   = 285
                return $rec
            }

            # DLP policies exist and no E3-level workload is tenant-wide (no premium one is enforced tenant-wide either)
            if (-not $compData.DlpHasE3Coverage) {
                # User is directly in scope of a scoped DLP policy
                if ($userInDlpScope) {
                    $userPolicies = $userDlpInfo.Policies -join ', '
                    $userWorkloads = ($userDlpInfo.Workloads | Sort-Object) -join ', '
                    $scopeNote = if ($userPremiumClaim) {
                        $userPremiumClaim
                    } elseif ($premiumOnAll.Count -gt 0) {
                        # Audit finding 37: a narrowed premium All may cover this account, so its coverage is
                        # not called E3-only; the card names the policy in 260's words.
                        Get-LoaDlpLimitedPremiumNote -ComplianceData $compData
                    } else {
                        "Coverage is limited to E3-level workloads ($userWorkloads) -- E5 premium may not be warranted for this user."
                    }
                    $rec = [Recommendation]::new()
                    $rec.Tag        = 'PURVIEW_DLP_SCOPE'
                    $rec.Category   = 'Compliance Posture Review'
                    $rec.Text       = "User is in scope of DLP policies ($userPolicies) $userScopeVerb $userWorkloads. $scopeNote$profileNote$e5WorkloadNote"
                    $rec.Savings    = 0
                    $rec.Confidence = 'Review'
                    $rec.Tier       = 3
                    $rec.Priority   = 285
                    return $rec
                }

                # FIX A: Suppress when the user has any non-Purview E5 justification, based
                # on genuine PER-USER USAGE evidence only (PSTN/Teams Phone calling -- which
                # folds in Audio Conferencing dial-in per Test-HasPstnEvidence's authoritative
                # source -- Risk-CA, MDO non-builtin coverage, PIM). The DLP-exclusion
                # observation is accurate but inert in that case -- the user's E5 is justified
                # for other reasons, and emitting "you're excluded from DLP scope...but here's
                # why you can't act on it" is non-actionable noise.
                # RC6 ord 92: pure Capabilities ENTITLEMENT flags (Defender for Endpoint P2 /
                # Cloud Apps / Identity -- $e5Entitlements) are deliberately NOT part of this
                # gate. They are true for ~every E5 holder regardless of actual usage, so
                # including them made this suppression fire on a near-tautology ("your E5 is
                # justified because you hold E5") and made this branch structurally
                # unreachable for most E5 suite users.
                if ($e5Workloads.Count -gt 0 -or $ctx.RiskPolicies) { return $null }

                # Audit finding 37: the scope lookup does not read the settings that narrow an All entry. Where
                # such a policy covers or may cover this account, nothing below is shown.
                if (Test-LoaDlpAllMayReach -Ctx $ctx -Tenant $tenant) { return $null }

                # User NOT in any detected DLP scope AND no other E5 justification --
                # genuine per-user finding worth flagging with an actionable savings figure.
                # PR S6 (assessment-text plan, Task 6) -- the PR #107 class, live. The lead was
                # lowercase " note:", so the renderers' case-SENSITIVE splitter never broke
                # before it and the preceding finding sentence ("This user was not found in any
                # directly scoped policy.") was GLUED onto it -- and because isCallout is
                # case-INSENSITIVE, the merged blob then rendered as one oversized callout,
                # taking the card's own finding out of the bullet list. Capitalised so the
                # boundary splits and the caveat renders as its own bounded callout.
                # The count is of scope entries (names and addresses) that resolved to no account, not of policies.
                $groupNote = if ($dlpGroupScopeCount -eq 1) {
                    " NOTE: 1 DLP policy scope entry (such as a group name) could not be resolved to accounts -- this user may be covered through it."
                } elseif ($dlpGroupScopeCount -gt 1) {
                    " NOTE: $dlpGroupScopeCount DLP policy scope entries (such as group names) could not be resolved to accounts -- this user may be covered through one of them."
                } else { "" }

                $actContext = if ($actProfile.Count -gt 0) { " User activity: $($actProfile -join ', ')." } else { "" }

                $lowNote = if ($isLowActivity) {
                    " Low activity profile -- the E5 compliance premium may not be warranted for this user."
                } else { "" }

                # FIX C: Compute E5 -> E3 savings figure where possible so the rec is
                # actionable. Savings stays 0 to avoid bleeding into Tier 2 subtotals
                # (this is a Tier 3 advisory rec, not a right-sizing claim).
                # BF-023: three invariants a future edit must preserve here.
                # (a) FAMILY is decided by planCapabilityAliases, NOT by the 'O365_' / 'Office_365_'
                #     prefix. O365_w/o_Teams_Bundle_M5 aliases to SPE_E5 and IS Microsoft 365 E5,
                #     while the visually near-identical O365_w/o_Teams_Bundle_E3 aliases to
                #     ENTERPRISEPACK and IS Office 365 E3. Those two rows sit close together below
                #     and only the alias map tells them apart -- mapping the M5 spellings at the
                #     E3 one was a cross-family downgrade that overstated the delta about 2x.
                # (b) TEAMS POSITION comes from the HELD spelling's own suiteIncludes TEAMS1 flag,
                #     or from the (no_Teams) token when the partnumber has no suiteIncludes entry.
                #     Never from the canonical base -- every no-Teams variant resolves to a
                #     with-Teams base, so the family answer is wrong in the dangerous direction.
                # (c) NO target may be an *Unattended_License spelling. That is the unattended
                #     automation licence 255 / 256 / 270 / 271 all permanently exclude because its
                #     usage is intentionally unobservable; recommending a human user onto it is a
                #     wrong-PRODUCT error. Three entries below used to do exactly that, and the
                #     only reason no customer ever read it is that the SKU happens to be unpriced.
                #
                # The lookup at the bottom of this block is deliberately EXACT-SPELLING: do NOT
                # add a held-OR-canonical fallback. That rule exists to widen a membership TEST
                # safely; this is a swap-TARGET map, and a canonical fallback would resolve
                # DEVELOPERPACK_E5 and the M365EDU_A5_* seats onto SPE_E5 -- a live key here --
                # and advise education and developer licences to move to commercial SPE_E3,
                # manufacturing the very wrong-product class this block was fixed to remove.
                # The widening safety comes from the drift guards in Scenarios.Tests.ps1 instead.
                $_e5ToE3 = @{
                    'SPE_E5'                       = 'SPE_E3'
                    'SPE_E5_NOPSTNCONF'             = 'SPE_E3'
                    'SPE_E5_CALLINGMINUTES'         = 'SPE_E3'
                    'MICROSOFT365_E5'              = 'MICROSOFT365_E3'
                    'Microsoft_365_E5_(no_Teams)'   = 'Microsoft_365_E3_(no_Teams)'
                    'Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes' = 'Microsoft_365_E3_(no_Teams)'
                    'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing' = 'Microsoft_365_E3_(no_Teams)'
                    'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing_(500_seats_min)_HUB' = 'Microsoft_365_E3_(no_Teams)'
                    'Microsoft_365_E5_without_Audio_Conferencing' = 'MICROSOFT365_E3'
                    # Microsoft 365 E5 (alias -> SPE_E5), so the target is the Microsoft 365 E3
                    # no-Teams spelling -- NOT the Office 365 row two lines below.
                    'O365_w/o_Teams_Bundle_M5'      = 'Microsoft_365_E3_(no_Teams)'
                    'O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB' = 'Microsoft_365_E3_(no_Teams)'
                    'ENTERPRISEPREMIUM'            = 'ENTERPRISEPACK'
                    'ENTERPRISEPREMIUM_NOPSTNCONF' = 'ENTERPRISEPACK'
                    'Office_365_E5_EEA_(no_Teams)_without_Audio_Conferencing' = 'Office_365_E3_(no_Teams)'
                    # Office 365 E5 (alias -> ENTERPRISEPREMIUM), so O365 -> O365 is CORRECT here.
                    # Looks like the M5 rows above; it is not. Leave it alone.
                    'Office_365_w/o_Teams_Bundle_E5' = 'O365_w/o_Teams_Bundle_E3'
                }
                # DETERMINISTIC source pick. Filtering to priced candidates is not enough on its
                # own (cubic, PR #154): several mapped spellings are priced, and because each maps
                # to a DIFFERENT edition-preserving target, SkuList order would otherwise decide
                # both the recommended product and the quoted figure.
                #
                # Sort on the DELTA (source minus its own mapped target), NOT on the source price
                # (cubic PR #154 round 2). Those orderings genuinely diverge here: the cheapest
                # SOURCE is Office_365_w/o_Teams_Bundle_E5 (35.71 -> 19.79, delta 15.92) while the
                # smallest DELTA is SPE_E5_NOPSTNCONF (54.60 -> 39.67, delta 14.93). Sorting by
                # source price quoted a LARGER saving than the smallest available, contradicting
                # the under-commit rationale. Verified against M365SkuPricing.csv.
                # Partnumber tie-break because Sort-Object is not stable.
                $_e5Candidates = @($ctx.SkuList | Where-Object { $_e5ToE3.ContainsKey($_) })
                $_userE5Sku = @($_e5Candidates |
                    Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 } |
                    Sort-Object @{ Expression = { [decimal](Get-SkuMonthlyPrice $_) - [decimal](Get-SkuMonthlyPrice $_e5ToE3[$_]) } }, @{ Expression = { $_ } }) |
                    Select-Object -First 1
                if (-not $_userE5Sku) { $_userE5Sku = @($_e5Candidates | Sort-Object) | Select-Object -First 1 }
                $savingsNote = ''
                if ($_userE5Sku) {
                    $_e5Price = [decimal](Get-SkuMonthlyPrice $_userE5Sku)
                    $_e3Price = [decimal](Get-SkuMonthlyPrice $_e5ToE3[$_userE5Sku])
                    $_e3Friendly = Resolve-SkuFriendlyName $_e5ToE3[$_userE5Sku]
                    if ($_e5Price -gt 0 -and $_e3Price -gt 0 -and $_e5Price -gt $_e3Price) {
                        $_monthlyDelta = [math]::Round($_e5Price - $_e3Price, 2)
                        $_annualDelta  = [math]::Round($_monthlyDelta * 12, 2)
                        $savingsNote = " $_e3Friendly may be sufficient -- potential savings: $([char]0x20AC)$($_monthlyDelta.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($_annualDelta.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
                    } elseif ($_e5Price -gt 0 -and $_e3Price -le 0) {
                        # BF-023: an unpriced target used to render NOTHING, which is exactly what
                        # hid the wrong-product mapping for so long -- the bug was concealed by a
                        # missing price row, not by a guard. Name the alternative without quoting
                        # a figure we do not have, rather than vanishing (house convention
                        # 106/232/026). Savings stays 0 and Confidence stays Review either way.
                        $savingsNote = " $_e3Friendly may be sufficient -- no list price is on file for it, so no saving is quoted here."
                    }
                }

                # RC6 ord 92: the negative list must only claim absence of USAGE evidence --
                # entitlement flags (Defender for Endpoint P2 / Cloud Apps / Identity) were
                # never checked as usage here and must not be claimed absent as if they were.
                # When present, surface them as a non-usage caveat instead of silently
                # dropping them.
                $entitlementCaveat = if ($e5Entitlements.Count -gt 0) {
                    " Note: this user's license also entitles $($e5Entitlements -join '; '), but license entitlement alone does not establish per-user usage and is not counted as justification here."
                } else { "" }

                # RC7 ordinal 91: dropped "no MDO non-built-in protection" from this negative
                # list -- MDO is no longer treated as E5-exclusive (see $e5NonExclusiveWorkloads
                # above), so naming its absence here would misleadingly imply it would count as
                # E5-exclusive justification if present.
                # BF-023 (VoIP half): now that the unverified proxy no longer suppresses this
                # branch, it also fires for users who DO show calling activity -- and for them
                # the hardcoded "no PSTN/Teams Phone calling or Audio Conferencing dial-in" half
                # is simply false: on a proxy-only run no PSTN log was collected, so that
                # absence was never measured for anyone. Claim only the negative this run can
                # stand behind (Risk-based CA, which IS measured per user) and disclose the
                # proxy alongside it.
                # BF-061: BF-023 fixed only the proxy-PRESENT arm. The proxy-EMPTY arm kept
                # asserting measured absence of telephony for every user it reached -- but zero
                # proxy calls means "the VoIP proxy was empty", not "no PSTN calling happened",
                # and on a run without CallRecords.Read.All no telephony log was collected at
                # all. Split on $pstnEvidence.Authoritative, which is exactly the two states
                # that reach here: reaching this branch means $e5Workloads is empty, so an
                # authoritative reading is a genuine measured zero (the original sentence, kept
                # byte-identical) while a non-authoritative one measured nothing (name telephony
                # as unmeasured and claim only the negatives this run can actually stand
                # behind). DECLINED as out of proportion to the finding: the 180-style
                # two-state provenance split of the unmeasured arm (log never collected vs
                # collected-but-truncated) -- the reader's action is "check telephony" in both,
                # so the extra state buys no decision. Sentences start capitalised: both
                # dashboards split prose into bullets on (?<=[.!?])\s+(?=[A-Z0-9]).
                # PR #162 (cubic, two findings on the state-C arm above):
                #   (a) its opener still led with a BLANKET "No E5-exclusive workload usage
                #       detected", which the very next sentence disclaims -- the claim is now
                #       scoped to the signals this run could actually measure.
                #   (b) BF-061 assumed Risk-based CA "IS measured per user either way". It is
                #       not: on a run where the CA fetch failed, UserContext stamps the
                #       'EntraCA' missing-data token and ctx.RiskPolicies is empty for EVERY
                #       user, so "(no Risk-based CA)" would be unmeasured-as-zero -- the exact
                #       class BF-061 set out to fix. Gated on the token here.
                # BF-112: the two sibling arms carried the SAME overclaim on a CA-failed run and
                # now share this one source of truth. The fragment exists in two shapes because
                # the arms embed it differently -- $riskCaClause is the bare clause the
                # authoritative arm joins into its combined parenthetical, $riskCaNegative is the
                # parenthesised form the other two append. Both derive from one token read, so
                # they cannot drift. The token-ABSENT rendering of every arm is byte-identical to
                # the pre-BF-112 text (pinned), so a genuinely measured zero still reads as one.
                # ONE token read, hoisted into a boolean; every arm's wording AND arm 2's
                # list separator derive from it (BF-112's one-source-of-truth pin counts the
                # read and the measured literal exactly once each).
                $riskCaUnmeasured = (@($ctx.MissingDataSources) -contains 'EntraCA') -or ((Test-LoaCaScopeUnresolved -Ctx $ctx -Risk) -and [string]::IsNullOrWhiteSpace([string]$ctx.RiskPolicies))   # finding 07: an open role scope is not a measured zero
                $riskGap285 = $riskView.State -eq 'Unknown' -and $riskView.Note
                $riskCaClause = if ($riskGap285) {
                    "Risk-based CA coverage could not be confirmed"
                } elseif ($riskCaUnmeasured) {
                    "Risk-based CA was not measured on this run"
                } else {
                    "no Risk-based CA"
                }
                $riskCaNegative = " ($riskCaClause)"
                # Arm 2 joins the clause into a parenthetical LIST. The measured form is a noun
                # phrase and reads with a comma; the token-present form is a full clause, so
                # it takes a semicolon (Optibot, PR #168 -- a comma glued a sentence onto a
                # noun list). Keyed on the hoisted boolean, not on the wording (Optibot's
                # follow-up: a wording-derived switch would flip if the clause were ever
                # recapitalised); the token-absent rendering is byte-identical to before.
                $riskCaListSep = if ($riskCaUnmeasured -or $riskGap285) { '; ' } else { ', ' }
                $callingNegative = if ($voipProxyCalls -gt 0) {
                    " No confirmed E5-exclusive workload usage was found for this user$riskCaNegative.$voipProxyNote"
                } elseif ($pstnEvidence.Authoritative) {
                    " No E5-exclusive workload usage detected (no PSTN/Teams Phone calling or Audio Conferencing dial-in$riskCaListSep$riskCaClause)."
                } else {
                    " No E5-exclusive workload usage was found among the signals this run could measure$riskCaNegative. PSTN/Teams Phone calling and Audio Conferencing dial-in could not be measured on this run, so telephony is neither confirmed nor excluded as an E5 justification."
                }

                $rec = [Recommendation]::new()
                $rec.Tag        = 'PURVIEW_DLP_EXCLUDED'
                $rec.Category   = 'Compliance Posture Review'
                # A policy that is turned off is not scoped to anyone: it is not counted as one.
                $offCount = @($compData.DlpPolicies | Where-Object { $_ -and "$($_.Mode)" -in 'Disable', 'PendingDeletion' }).Count
                $scopeLead = if ($offCount -eq 0) {
                    "The tenant has $($compData.DlpPolicyCount) DLP policies but all are scoped to specific users or groups. This user was not found in any directly scoped policy."
                } elseif ($offCount -lt $compData.DlpPolicyCount) {
                    "The DLP policies that are turned on are all scoped to specific users or groups. This user was not found in any directly scoped policy."
                } else {
                    "No DLP policy in the tenant is turned on."
                }
                $rec.Text       = "$scopeLead$groupNote$actContext$lowNote$callingNegative$entitlementCaveat$savingsNote"
                $rec.Savings    = 0
                $rec.Confidence = 'Review'
                $rec.Tier       = 3
                $rec.Priority   = 285
                return $rec
            }
        }

        # DLP count is 0 but labels or retention exist -- partial Purview deployment
        # This is an edge case: has labels/retention but zero DLP. Not necessarily a problem.
        return $null
    }
}
