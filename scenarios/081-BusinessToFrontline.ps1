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
        if ($ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active' -or $ctx.IsLitigationHold) {
            $blocker = if ($ctx.IsLitigationHold) { 'a litigation hold' } else { 'an active archive mailbox' }
            $rec = [Recommendation]::new()
            $rec.Text = "Holds $sourceName ($([char]0x20AC)$($sourcePrice.ToString('N2'))/mo) and uses web/mobile apps only, which would otherwise suit a Frontline (F3/F1) plan -- but this account has $blocker, and Frontline plans provide only a 2 GB kiosk mailbox with no archive or hold rights. A Frontline downgrade is not a safe target here; review whether the hold or archive is still required before considering any change."
            $rec.Savings = [decimal]0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $rec.Metadata = @{ FlaggedSkus = [string[]]@($sourceSku) }
            return $rec
        }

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
        $isF1 = ($ctx.EmailTotal -eq 0 -and [int]$ctx.EmailRead -eq 0 -and $ctx.ODTotal -eq 0 -and $ctx.SPTotal -eq 0 -and
                 $null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -lt 5 -and $ctx.Email -and $ctx.OneDrive)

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

        # -- Benign activity context (SPTotal deliberately excluded -- when >0 it is the BLOCKING
        #    signal for the hedge below and must not double-present as benign context; mirrors 265). --
        $activityParts = [System.Collections.Generic.List[string]]::new()
        if ($ctx.EmailTotal -gt 0) { [void]$activityParts.Add("$($ctx.EmailTotal) emails") }
        if ($ctx.TeamsTotal -gt 0) { [void]$activityParts.Add("$($ctx.TeamsTotal) Teams actions") }
        if ($ctx.ODTotal -gt 0)    { [void]$activityParts.Add("$($ctx.ODTotal) OneDrive actions") }
        $activityNote = if ($activityParts.Count -gt 0) { " Activity in the last $rpDays days: $($activityParts -join ', ')." } else { "" }

        # -- SharePoint-activity hedge (F3 path only; F1 requires SPTotal=0). F3 web and mobile
        #    apps DO support editing (Microsoft Learn: F3 users have full access to Microsoft 365
        #    for the web and mobile apps; only F1 is read-only), so "view-only" is NOT the correct
        #    rationale here. F3's SharePoint/OneDrive are Kiosk-tier (no personal site, no site
        #    mailbox, 2 GB OneDrive cap), so a user with real SharePoint activity may depend on
        #    capabilities the Frontline plan does not carry -- demote to Review/Savings=0 and keep
        #    the figure as advisory context (mirrors 265:70-72). --
        if (-not $isF1 -and $ctx.SPTotal -gt 0) {
            $rec = [Recommendation]::new()
            $rec.Text = "Holds $sourceName ($([char]0x20AC)$($sourcePrice.ToString('N2'))/mo) and uses web/mobile apps only, otherwise a candidate for $targetName ($([char]0x20AC)$($targetPrice.ToString('N2'))/mo).$activityNote The $($ctx.SPTotal) SharePoint actions in the period suggest the user is working with content. Frontline (F3) web and mobile apps do support editing, but F3 provides only Kiosk-tier SharePoint and OneDrive (no personal site, no site mailbox, 2 GB OneDrive cap), so the user may rely on capabilities the Frontline plan does not carry -- review that activity before treating this as a savings candidate. A confirmed downgrade would reduce spend by $([char]0x20AC)$($delta.ToString('N2'))/yr."
            $rec.Savings = [decimal]0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $rec.Metadata = @{ FlaggedSkus = [string[]]@($sourceSku) }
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
        #    must not intercept the determined leg below. Cross-premises-archive holders keep
        #    hedging (Test-HoldQuestionAnswered is false for them -- F3 carries no archive at
        #    all, so their question stays genuinely live). --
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
        $holdAnswered081 = Test-HoldQuestionAnswered -Ctx $ctx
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
            $rec.Text = "Holds $sourceName ($([char]0x20AC)$($sourcePrice.ToString('N2'))/mo) and uses web/mobile apps only, otherwise a candidate for $targetName ($([char]0x20AC)$($targetPrice.ToString('N2'))/mo).$activityNote The $unmeasuredList081 could not be measured this run, so the 2 GB Frontline kiosk ceiling cannot be verified -- $confirmClause081 before considering any change. A confirmed downgrade would reduce spend by $([char]0x20AC)$($delta.ToString('N2'))/yr."
            $rec.Savings = [decimal]0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $rec.Metadata = @{ FlaggedSkus = [string[]]@($sourceSku) }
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
        # execution reaches here, EXO-unverified is the ONLY thing left withholding Savings,
        # exactly the same gap the five siblings already closed, so a determined account takes
        # the same confident leg an EXO-verified account would, not a text-only treatment.
        # ($holdAnswered081 is computed once, above the unmeasured-mailbox hedge.)

        $rec = [Recommendation]::new()
        if ($exoDataVerified -or $holdAnswered081) {
            # Determined and EXO-verified fold their clause into the same lead sentence (mirrors
            # 255's $holdNote255 idiom) -- $holdNote081 is empty for the plain EXO-verified case,
            # so that shape is byte-identical to before this fix.
            $holdNote081 = if ($holdAnswered081) { Get-NoCloudMailboxHoldNote } else { "" }
            if ($isF1) {
                $rec.Text = "Holds $sourceName ($([char]0x20AC)$($sourcePrice.ToString('N2'))/mo) with no mailbox, OneDrive or SharePoint activity in the last $rpDays days.$holdNote081 $targetName ($([char]0x20AC)$($targetPrice.ToString('N2'))/mo) provides calendar-only Exchange access (no mailbox), a 2 GB OneDrive kiosk, and view-only Office web apps -- it may match the actual usage profile at a lower cost. Note: F1 has NO mailbox rights and no Power Apps or Power Automate for Microsoft 365 -- confirm the user does not rely on these before considering a downgrade. Potential annual savings: $([char]0x20AC)$($delta.ToString('N2'))."
            } else {
                $rec.Text = "Holds $sourceName ($([char]0x20AC)$($sourcePrice.ToString('N2'))/mo) but uses web/mobile apps only (no desktop Office or Teams desktop usage in the last $rpDays days).$activityNote$holdNote081 $targetName ($([char]0x20AC)$($targetPrice.ToString('N2'))/mo) provides the same web/mobile access with a 2 GB kiosk mailbox and OneDrive -- it may be worth considering. Note: Frontline plans include no desktop Office apps and no archive; confirm the user does not need these before any change. Potential annual savings: $([char]0x20AC)$($delta.ToString('N2'))."
            }
            $rec.Savings = $delta; $rec.Confidence = 'Medium'; $rec.Tier = 2
        } else {
            # $holdAnswered081 is always false whenever this branch runs (the outer condition
            # above already routes a determined-inapplicable account to the confident leg), so
            # the unverified wording is a fixed literal rather than a live ternary -- mirrors
            # 255-E3ToE1Downgrade's hardcoded else branch. Only a genuinely unmeasured account
            # keeps this ask, including the "If clear, ..." conditional lead-in (the determined
            # branch above starts its follow-on sentence directly with the target plan, so it
            # never dangles a "clear of what?" off a sentence that already closed the question).
            $holdClause081 = " Litigation hold and archive state could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm neither applies before considering a downgrade."
            $followOn081 = 'If clear, '
            if ($isF1) {
                $rec.Text = "Holds $sourceName ($([char]0x20AC)$($sourcePrice.ToString('N2'))/mo) with no mailbox, OneDrive or SharePoint activity in the last $rpDays days.$holdClause081 $followOn081$targetName ($([char]0x20AC)$($targetPrice.ToString('N2'))/mo) would provide calendar-only Exchange access (no mailbox), a 2 GB OneDrive kiosk, and view-only Office web apps, freeing approximately $([char]0x20AC)$($delta.ToString('N2'))/yr. Note: F1 has NO mailbox rights and no Power Apps or Power Automate for Microsoft 365 -- confirm the user does not rely on these before any change."
            } else {
                $rec.Text = "Holds $sourceName ($([char]0x20AC)$($sourcePrice.ToString('N2'))/mo) but uses web/mobile apps only (no desktop Office or Teams desktop usage in the last $rpDays days).$activityNote$holdClause081 $followOn081$targetName ($([char]0x20AC)$($targetPrice.ToString('N2'))/mo) would provide the same web/mobile access with a 2 GB kiosk mailbox and OneDrive, freeing approximately $([char]0x20AC)$($delta.ToString('N2'))/yr. Frontline plans include no desktop Office apps and no archive; confirm the user does not need these before any change."
            }
            $rec.Savings = [decimal]0; $rec.Confidence = 'Review'; $rec.Tier = 2
        }
        $rec.Metadata = @{ FlaggedSkus = [string[]]@($sourceSku) }
        return $rec
    }
}
