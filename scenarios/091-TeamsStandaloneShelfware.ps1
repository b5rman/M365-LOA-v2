# 091-TeamsStandaloneShelfware.ps1 - Standalone Microsoft Teams SKU with zero Teams activity
# Standalone Teams SKUs (Microsoft_Teams_EEA_New / Microsoft_Teams_Enterprise_New) bundle
# Exchange Online Kiosk and Office for the Web alongside Teams itself (verified against
# Microsoft Learn licensing-service-plan-reference, 2026-07-05) -- so zero Teams activity
# alone does not justify full reclaim if the bundled mailbox/web apps are still in use.
# Teams Essentials with a Microsoft Entra identity (TEAMS_ESSENTIALS_AAD) has the same plans for these purposes. Teams_Ess, the other Teams Essentials license,
# lists one plan, Teams; Microsoft's sign-up page adds the web versions of Word, Excel and PowerPoint and OneDrive storage, and no Exchange service.
@{
    Tag = 'TEAMS_STANDALONE_SHELFWARE'; Category = 'Teams Standalone Shelfware'; Tier = 1; Confidence = 'Medium'; Priority = 91
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Guards against booking savings on a user whose data wasn't actually measured
        # (e.g. a no-SignInData run) -- same position/rationale as 090-TeamsUnbundling's
        # ActiveUser guard.
        if (-not $ctx.ActiveUser) { return $null }
        if (Test-DisabledForRemoval $priorResults) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        # Defer to Tier-1 full-removal scenarios -- reclaim is moot if the whole account
        # is already flagged for removal (same suppression list as 090-TeamsUnbundling;
        # DORMANT_ADMIN and AUTOMATION_ACCOUNT are emitted by 040 INSTEAD OF plain
        # DORMANT for those sub-cases, so checking DORMANT alone misses them).
        #
        # BF-136 dropped STALE_SIGNIN and DEVICE_ACCOUNT from both lists in lockstep:
        #  - STALE_SIGNIN is not a removal. 040 books it at Savings 0 by construction, only
        #    for its MARGINAL band (some interactive signal, every workload below the Low
        #    bars), so a zero-Teams user in that band lost this SKU's reclaim to a card that
        #    books nothing.
        #  - DEVICE_ACCOUNT was unreachable: 028 fires only when EVERY held SKU is device-class
        #    (INTUNE_A_D / MDATP_XPLAT), which excludes the standalone Teams SKU $tsSku below
        #    requires. Cited rather than tested -- a test for a state that cannot exist would
        #    be vacuous.
        # The remaining terms stay PRESENCE-based deliberately (BF-051, and see 090's own note):
        # NO_ACTIVITY/BACKGROUND_SYNC cover 050's right-size hatch, which REPLACES the row total
        # in OutputWriter, so this list is not rewritten onto Test-FullCostRemovalClaimed /
        # Test-AnyFullRemovalClaimed -- neither carries those tags.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if ((Test-DormancyRemovalPresent $priorResults -HoldSafe) -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('DISABLED_ACCOUNT')) { return $null }

        $teamsStandaloneSkus = @('Microsoft_Teams_EEA_New', 'Microsoft_Teams_Enterprise_New', 'TEAMS_ESSENTIALS_AAD', 'Teams_Ess')
        # Defer when 070-DuplicateDetection already claimed this SKU's cost (a suite
        # co-hold makes the standalone Teams SKU redundant coverage, priced there
        # instead) -- single-claimant rule, same idiom as 095/100/175/240.
        # An account with two of these licenses is read on the first one no earlier card claims, whatever their order.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        $tsSku = $ctx.SkuList | Where-Object { $_ -in $teamsStandaloneSkus -and
            -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $_ -HoldSafe) } | Select-Object -First 1
        if (-not $tsSku) { return $null }
        # Without a mailbox of its own, mail and meetings on the account belong to another license: they say nothing about this one, and the card names no mailbox.
        $hasMailbox091 = $tsSku -ne 'Teams_Ess'
        # BF-057 -- the zero-Teams premise reads EVERY Teams signal, not just TeamsTotal.
        # Identical expression to 090-TeamsUnbundling.ps1 and 256-ExoOnlyDowngrade.ps1:184-188,
        # and the stakes here are higher: the branch below books TIER 1 full removal of the
        # account's ONLY Teams license, so a Teams lurker (device flags true, TeamsTotal 0), a
        # meetings organizer (TeamsMeetingsOrganized is not one of TeamsTotal's four summands,
        # UserContext.psm1:193) or a Chrome-OS-only user would lose Teams outright. BF-060 fixed
        # ChromeOS to set TeamsUsesWeb (UserContext.psm1:273 -- Web and not Desktop, because
        # Microsoft ships no ChromeOS Teams desktop client), so all seven platform columns now
        # set a boolean; the TeamsPlatStr term below stays LOAD-BEARING as the structural guard
        # for any FUTURE platform column wired up without its boolean -- it is not dead code.
        # Audit log (PR 3, plan decision D2, owner-approved 2026-10-24): a Microsoft 365 Copilot interaction the CONFIRMED audit log shows hosted in Teams is Teams activity too,
        # so the gate's last term reads Helpers' Get-AuditLogCopilotHostCount for the exact host label Teams (never the aggregated Chat label, never a substring), which is 0
        # wherever the log cannot speak (an unconfirmed family, an unloaded collection), so an unread seat keeps today's gate and the term can only withdraw a card.
        if ($ctx.TeamsTotal -gt 0 -or
            $ctx.TeamsUsesDesktop -or $ctx.TeamsUsesWeb -or $ctx.TeamsUsesMobile -or
            ($ctx.TeamsPlatStr -and $ctx.TeamsPlatStr -ne '') -or
            $ctx.TeamsMeetingsOrganized -gt 0 -or
            (Get-LoaCopilotUse -Usage $ctx.CopilotUsage).TeamsNotIdle -or   # audit finding 31: the usage report's Teams date, one that cannot be placed included
            ((Get-AuditLogCopilotHostCount -Ctx $ctx -Tenant $tenant -Host 'Teams') -gt 0)) { return $null }

        # BF-057 text lockstep (RC2 rule): every branch below asserts "0 Teams activity". That
        # is true across chats, calls, meetings attended, meetings organized AND every Teams
        # client platform -- but the client half rests on the teamsDeviceUsage report having
        # downloaded. When it did not, the card says so. Report-level token, never the per-user
        # 'TeamsDeviceUsage' missing-data token: a zero-Teams user legitimately has no device
        # row, and reading that absence as missing data would hedge every card this scenario
        # exists to produce (BF-109). No hard suppression and no Confidence change: the primary
        # evidence (the teamsActivity counters) is ActivityData-gated and measured either way.
        $tsDeviceMeasured = $tenant -and $tenant.ContainsKey('AvailableData') -and
                            (@($tenant.AvailableData) -contains 'TeamsDeviceData')
        $tsDeviceCaveat = if ($tsDeviceMeasured) { "" } else {
            " The Teams device usage report was not collected for this run, so Teams desktop, web and mobile client activity could not be corroborated -- consider confirming no Teams client is in use before reclaiming."
        }

        $tsCost = Get-SkuMonthlyPrice $tsSku
        $tsAnnual = [math]::Round($tsCost * 12, 2)
        $tsName = Resolve-SkuFriendlyName $tsSku

        # Audit finding 32: where this license is what keeps a telephone service working, it is not put forward. Asked before
        # every return below: the arms that book nothing feed the same "reclaim" package.
        $phoneGate091 = Get-LoaTeamsPhoneGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($tsSku)
        # A recorded call contradicts "zero Teams activity", whatever the gate's state: without a voice license it answers None (owner,
        # 2026-12-30; as in 090 and 256).
        if ($phoneGate091.CallsRecorded) { return $null }
        if ($phoneGate091.Blocked) {
            $tsPriceLabel = if ($tsCost -gt 0) { " ($([char]0x20AC)$($tsCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo)" } else { "" }
            $rec = [Recommendation]::new()
            $rec.Tag = 'TEAMS_STANDALONE_SHELFWARE'
            $rec.Text = "Holds $tsName$tsPriceLabel with 0 Teams activity. Reclaiming it is not proposed while the telephone service is open.$($phoneGate091.Note)"
            $rec.Tier = 2
            Set-LoaTeamsPhoneHold -Rec $rec -RemovedSkus @($tsSku)
            return $rec
        }

        # Price guard (adversarial review item 5, mirrors 275-StandaloneExoShelfware's
        # bonus-1 guard): must fire BEFORE the reclaim branch below can emit a Tier-1 rec
        # with Savings=0 for an unpriced SKU -- OutputWriter's Tier-1 override would then
        # silently inflate that Savings=0 to the user's full AnnualCost in the CSV (the
        # same RC1 bug class 275/106/026 already guard against).
        if ($tsCost -le 0) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'TEAMS_STANDALONE_SHELFWARE'
            $rec.Text = "Holds $tsName with 0 Teams activity, but a savings figure is unavailable because $tsName is not in the current price list.$tsDeviceCaveat"
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            return $rec
        }

        # The SKU bundles an Exchange Online Kiosk mailbox, Office for the Web, OneDrive for
        # Business (Basic 2), and SharePoint alongside Teams -- zero Teams activity does not by
        # itself mean the license is unused if any of the bundled apps are active. DR-001b
        # (deep-review 2026-07-19): SPTotal folded in -- SharePoint web activity is delivered by
        # the SKU's own bundled SharePoint service plan, same class of gap as email/web/OneDrive.
        #
        # cubic round-1 (item 5, 2026-07-19): SPTotal alone forcing this branch is only correct
        # when the standalone Teams SKU is the ONLY thing on the account that could be serving
        # SharePoint -- if another held SKU independently provides a SharePoint entitlement
        # (E1/E3/E5, Business Standard/Premium, standalone SharePoint, etc.), the measured
        # SharePoint activity is attributable to THAT license, not to this SKU's own bundled
        # SharePoint component, and must not by itself block reclaiming the Teams license.
        $spCoverageTokens = @('SHAREPOINTSTANDARD', 'SHAREPOINTENTERPRISE', 'SHAREPOINTDESKLESS')
        $tdaSuiteIncludes = if ($tenant -and $tenant.SkuData -and $tenant.SkuData.ContainsKey('SuiteIncludes')) { $tenant.SkuData.SuiteIncludes } else { @{} }
        $tdaAliases091 = if ($tenant -and $tenant.SkuData -and $tenant.SkuData.ContainsKey('SkuCoverageAliases')) { $tenant.SkuData.SkuCoverageAliases } else { @{} }
        $independentSpSkus = [System.Collections.Generic.List[string]]::new()
        foreach ($otherSku in @($ctx.SkuList)) {
            if ($otherSku -eq $tsSku) { continue }
            $canonicalSku = if ($tdaAliases091.ContainsKey($otherSku)) { $tdaAliases091[$otherSku] } else { $otherSku }
            $providesSp = ($canonicalSku -in $spCoverageTokens) -or
                          ($tdaSuiteIncludes.ContainsKey($otherSku) -and (@($tdaSuiteIncludes[$otherSku]) | Where-Object { $_ -in $spCoverageTokens }))
            if ($providesSp) { [void]$independentSpSkus.Add($otherSku) }
        }
        $hasIndependentSpCoverage = $independentSpSkus.Count -gt 0
        $spCountsAsBundled = ($ctx.SPTotal -gt 0) -and -not $hasIndependentSpCoverage
        # BF-073: EmailRead is a separate UserContext field, not one of EmailTotal's summands
        # (UserContext.psm1:177 vs :178), so a mailbox that is being READ but neither sends nor
        # receives read as completely idle here. The -not $bundledActive branch below states in
        # so many words that there is "no use of the bundled Exchange Online Kiosk mailbox" and
        # books the licence at Tier 1 -- a read falsifies exactly that sentence. No new branch
        # and no new wording is needed (and none is safe: OutputWriter treats a Tier-1 Savings of
        # 0 as unset and falls back to full AnnualCost): the term routes the account into the
        # existing else, which is already Tier 2 / Savings 0 / Review and already says the
        # bundled mailbox shows activity.
        # BF-164: ctx.UsesWeb is the Office-for-the-Web term above, and UserContext leaves it
        # $false for EVERY user when the m365AppDetail report did not download
        # (UserContext.psm1:126-146 sets it only inside `if ($app)`). On such a run the reclaim
        # branch below booked TIER 1 full cost -- which on a sole-paid-SKU seat REPLACES the
        # whole row total under OutputWriter's D5 rule -- while asserting "no use of the bundled
        # ... Office for the Web ... either", a sentence nothing had measured.
        #
        # REPORT-level token, never ctx.M365App or the per-user 'M365AppPlatform' token: this
        # scenario's target population is a zero-everything user, who legitimately has no
        # m365AppDetail row, so keying per-user would silence the finding for exactly the
        # people it exists for (BF-109, the regression it fixed in 256's sibling guard).
        # Same read as $tsDeviceMeasured above and as 255:292 / 256:451.
        $m365AppMeasured091 = $tenant -and $tenant.ContainsKey('AvailableData') -and
                              (@($tenant.AvailableData) -contains 'M365AppUsageData')
        # The MEASURED half is kept as its own variable because the else-branch text below
        # turns on it, not on $bundledActive: "shows activity" is TRUE only when something was
        # actually measured, and rendering it on an unread run would swap a false negative for
        # a false positive (the same RC2 rule in the opposite direction -- BF-073's precedent
        # does NOT transfer, since there the read that routed the seat WAS activity).
        $bundledMeasuredActive091 = ($hasMailbox091 -and (($ctx.EmailTotal -gt 0) -or ([int]$ctx.EmailRead -gt 0))) -or $ctx.UsesWeb -or ($ctx.ODTotal -gt 0) -or $spCountsAsBundled
        $bundledActive = $bundledMeasuredActive091 -or (-not $m365AppMeasured091)
        # Owner decision 2026-12-30: the reclaim arm below says the bundled mailbox has no use, and no term above reads the calendar. Where a
        # meeting count is positive, or a present cell cannot be read, nothing is booked (the states 275 withdraws on). The EUR 0 review
        # card of an account with other bundled use stays: it already says the bundled workloads show activity.
        if ($hasMailbox091 -and -not $bundledActive -and (Get-LoaCalendarUseReading -Ctx $ctx).State -in 'Used', 'ValueUnread') { return $null }

        # Disclosure appended to the reclaim branch when SharePoint activity exists but is
        # attributable to a co-held, independently SharePoint-providing SKU instead of this
        # SKU's own bundled SharePoint component.
        $spAttributionNote = if (-not $bundledActive -and $ctx.SPTotal -gt 0 -and $hasIndependentSpCoverage) {
            $spSkuNames = ($independentSpSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ', '
            $ownSharePoint091 = if ($hasMailbox091) { " -- not to this SKU's own bundled SharePoint" } else { '' }
            " Note: this account also shows SharePoint activity, but it is attributable to the co-held $spSkuNames license, which independently provides SharePoint access$ownSharePoint091."
        } else { "" }

        # Deliberate asymmetry (bonus 2/3, deep-review 2026-07-19): unlike most Tier-1 removal
        # scenarios in this codebase, 091 carries no IsLitigationHold guard on purpose. The
        # bundled mailbox on these standalone Teams SKUs (Teams_Ess has none) is Exchange Online Kiosk, which does NOT
        # support In-Place Hold or Litigation Hold at all (verified against Microsoft's Exchange
        # Online service description feature-availability table, 2026-07-19: "In-Place Hold,
        # Litigation Hold" = No for the Kiosk plan, unlike Plan 1/Plan 2) -- there is no hold
        # state this scenario could ever need to check.
        $rec = [Recommendation]::new()
        $rec.Tag = 'TEAMS_STANDALONE_SHELFWARE'
        $mailboxPart091 = if ($hasMailbox091) { 'the bundled Exchange Online Kiosk mailbox, ' } else { '' }
        # What a removal would take away. Teams_Ess is no duplicate of a suite (it has no alias), so it is read beside one: there the web and file use may belong to
        # the suite and stays. Microsoft's two pages differ on what it includes beside Teams, so without such a license the sentence says "may".
        $accessPart091 = if ($hasMailbox091) {
            'Full removal would also remove mailbox/web/file access'
        } elseif ($hasIndependentSpCoverage) {
            "SharePoint access also comes with $(Format-LicenseNameList -Skus $independentSpSkus), so such use may not depend on the Teams license"
        } else {
            'Removing it may also remove web/file access that no other license on the account provides'
        }
        $confirmPart091 = if ($hasMailbox091) { "${mailboxPart091}Office for the Web, SharePoint and OneDrive are unused" } else { 'that no Office for the Web, SharePoint or OneDrive use depends on it' }
        if (-not $bundledActive) {
            # cubic round-1 (item 5): when SharePoint activity exists but is attributable to a
            # co-held, independently-SharePoint-providing SKU (spAttributionNote non-empty),
            # the idle-workloads clause must not also claim "no use of ... SharePoint" --
            # that would contradict the note appended right after it.
            $idleWorkloadsList = if ($spAttributionNote) {
                "${mailboxPart091}Office for the Web, or OneDrive"
            } else {
                "${mailboxPart091}Office for the Web, SharePoint, or OneDrive"
            }
            # PR S6 (assessment-text plan, Task 7, filed from PR S5's review) -- MONEY
            # SENTENCE LAST. "Annual savings: EUR<n>." is extractAmount pattern 2/5, but the
            # renderer only lifts a money sentence that TRAILS the string, and the device
            # caveat, the SharePoint attribution note and the DR-001 co-held disclosure all
            # landed after it. The notes now precede it, and $moneyLine091 is appended once,
            # after the co-held branch below. Label, figure and Savings are untouched.
            $moneyLine091 = " Annual savings: $([char]0x20AC)$($tsAnnual.ToString('N2', [cultureinfo]::InvariantCulture))."
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $tsSku) ($([char]0x20AC)$($tsCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo) with 0 Teams activity, and no use of $idleWorkloadsList either. Reclaiming this license may be worth considering.$tsDeviceCaveat$spAttributionNote"
            $rec.Text += $phoneGate091.Note
            $rec.Savings = $tsAnnual; $rec.Confidence = if ($phoneGate091.State -eq 'Quiet') { 'Review' } else { 'Medium' }; $rec.Tier = 1
            # BF-146 producer stamp (batch-B class (b)). Inside the reclaim branch, which is
            # the only arm that books euros -- $tsAnnual is guaranteed positive here by the
            # price guard at :86. It stays correct through the DR-001 co-held demotion just
            # below (Tier 1 -> 2): that demotion narrows the FIGURE's scope to this SKU, which
            # is precisely what the stamp already names. The unpriced-SKU card (:87-91) and
            # the bundled-active else-branch both book 0 and stay unstamped.
            $rec.Metadata.FlaggedSkus = [string[]]@($tsSku)

            # DR-001 (deep-review 2026-07-19, mirrors 275-StandaloneExoShelfware's identical
            # fix): a co-held OTHER paid SKU means this rec's savings figure covers only the
            # standalone Teams license, not the whole account. Under OutputWriter's D5 rule
            # (2026-07-21) the explicit partial figure would be honored, but any Tier-1 rec
            # SUPERSEDES co-fired Tier-2 deltas -- which would silently drop other scenarios'
            # savings on the co-held SKUs. Tier 1 (override numerically neutral) only when
            # this is the user's sole paid SKU.
            #
            # "Paid" here means paid in the figure the row carries: a tenant-level or Dynamics 365 app licence is priced but is NOT in
            # AnnualCost (Build-UserContext counts it aside), so it is neither a second paid SKU for the Tier-1 test nor a licence this
            # sentence may list as one (Test-SkuIsAssessable, the class rule of 2026-10-12). It is said once, in its own words, below.
            $otherPaidSkus = @($ctx.SkuList | Where-Object { $_ -ne $tsSku -and (Test-SkuIsAssessable -Sku $_) -and (Get-SkuMonthlyPrice $_) -gt 0 })
            if ($otherPaidSkus.Count -gt 0) {
                $rec.Tier = 2
                $rec.Text += " This assessment covers only the standalone Teams license -- the account's other paid licenses ($(Format-LicenseNameList -Skus $otherPaidSkus)) are not included in this figure."
            }
            $rec.Text += Get-UnassessedLicenceClause -Ctx $ctx -PriorResults $priorResults
            # LAST, after every note -- see the $moneyLine091 comment above.
            $rec.Text += $moneyLine091
        } else {
            # BF-164 second half: this arm is now reachable for two different reasons, and only
            # one of them justifies the original sentence. Measured activity keeps it
            # byte-identical; an unread apps report gets a wording that states what actually
            # happened -- the bundled workloads could not be ruled out, rather than a claim
            # that they were seen in use. Conditional-text idiom copied from
            # $idleWorkloadsList above and $tsDeviceCaveat at :73-75.
            $bundledClause091 = if ($bundledMeasuredActive091) {
                "but ${mailboxPart091}Office for the Web, SharePoint, or OneDrive shows activity. $accessPart091 -- review whether Teams is genuinely needed before reclaiming."
            } else {
                "but Office for the Web usage could not be measured this run (the Microsoft 365 Apps usage report was not collected), so the bundled workloads cannot be confirmed idle. $accessPart091 -- confirm $confirmPart091 before reclaiming."
            }
            # PR S6 -- MONEY SENTENCE LAST (same class as the reclaim arm above): the device
            # caveat trailed the per-SKU "Annual cost:" sentence and cost this card its chip.
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $tsSku) ($([char]0x20AC)$($tsCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo) with 0 Teams activity, $bundledClause091$tsDeviceCaveat$($phoneGate091.Note) Annual cost: $([char]0x20AC)$($tsAnnual.ToString('N2', [cultureinfo]::InvariantCulture))."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        }
        return $rec
    }
}
