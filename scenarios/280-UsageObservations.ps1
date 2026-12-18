# 280-UsageObservations.ps1 - Per-workload usage observations for non-suite users
# Source: M365-LOA.ps1 lines 6040-6111
# Informational notes for standalone license users with low usage or unusual patterns.
# Only emits for non-suite users where the observation leads to a concrete standalone action.
# Suite users are excluded because you cannot remove a single workload from a suite.
@{
    Tag = 'USAGE_OBSERVATION'; Category = 'Usage Observation'; Tier = 2; Confidence = 'Review'; Priority = 280
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        # Admin identities don't fit any of this scenario's productivity-user heuristics:
        # NO_APP_CLIENT (admins use admin portals, not Outlook desktop), LOW_EXCHANGE /
        # LOW_TEAMS (admin accounts aren't used for normal email/Teams volume), and
        # WEB_MOBILE_ONLY (admin licensing isn't right-sized on a "web vs desktop"
        # axis). The earlier identity-only guard only caught admins with zero paid
        # non-identity SKUs; admins on EXCHANGESTANDARD etc. slipped through.
        # Audit finding 07: an account whose admin status this run could not confirm is not shown to be a non-admin, so the card stands down for it too.
        if ($ctx.IsAdmin -or (Test-LoaAdminStatusUnresolved -Ctx $ctx)) { return $null }
        # Kiosk-shape accounts (covered by 028-DeviceAccount) have no productivity
        # workload entitlement; per-workload usage observations do not apply.
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }
        # Suppress when a higher-priority sign-in / activity rec already classifies
        # the user. Workload observations like LOW_EXCHANGE / NO_APP_CLIENT become
        # tautological when the headline rec already says 'never signed in / dormant /
        # no activity / disabled' -- the absence of activity is the reason the
        # headline rec fires. Stacking three more recs on top is noise for the
        # consultant.
        # DORMANT_ADMIN / AUTOMATION_ACCOUNT included: 040 emits these INSTEAD OF
        # plain DORMANT for those sub-cases, so the DORMANT key alone misses them.
        if ($priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('DISABLED_ACCOUNT') -or
            $priorResults.ContainsKey('STALE_SIGNIN')) { return $null }
        # 2026-10-09 route ruling: advice about using or fitting a licence that a booked whole-account route removes is void (Helpers' Test-WholeAccountRouteBooked: savings-aware, no hold-safe reading).
        if (Test-WholeAccountRouteBooked $priorResults) { return $null }

        # Only fire for non-suite (standalone) licenses where per-workload notes are actionable
        $suiteIncludes = if ($tenant -and $tenant.SkuData) { $tenant.SkuData.SuiteIncludes } else { @{} }
        $isSuiteLicense = @($ctx.SkuList | Where-Object { $suiteIncludes.ContainsKey($_) }).Count -gt 0
        if ($isSuiteLicense) { return $null }

        # Identity-only license suppression.
        # BF-046: the 8-literal identity-class list here was a verbatim second copy of the one
        # inside Helpers.psm1's Test-IdentityOnlyLicenseStack (already the single source of
        # truth for 030/040/050) -- sourced from the helper now so the two cannot drift. The
        # consolidation is DRY-ONLY: the resulting population is identical to the inline
        # version's, with one dead disjunct dropped:
        #   The `$ctx.IsAdmin` disjunct in the old condition was DEAD -- the IsAdmin guard
        #   near the top of this scenario already returned $null for every admin before
        #   execution could reach here. Dropped rather than carried forward.
        # The suppression stays PIM-GATED, which a first draft of this change removed on the
        # 030/040/050 rationale ("an identity license grants no workloads, so zero activity is
        # the expected state"). That rationale does NOT transfer here (cubic, PR #162): those
        # three scenarios fire on the ABSENCE of activity, where an identity-only stack
        # explains the zeros; 280 fires on the PRESENCE of measured workload activity, and a
        # user showing real Exchange/Teams/OneDrive/SharePoint traffic while holding only
        # identity licenses is precisely the shape worth observing -- the paid-identity +
        # free-SKU stack 040:132-134 documents. Suppressing it deleted the one population this
        # scenario exists for. (The BF-046 tracker's sub-item (a) -- "050 dropped that admin
        # gate", read as an instruction to drop the role gate here -- is REFUTED by that
        # analysis and annotated as such in BUGS/DEEP-REVIEW.md.)
        # TRIAL RULING (owner, 2026-10-09: an unpriced trial counts as $0 / free and cannot
        # justify a paid claim): "free" in BOTH arms is the run's one predicate,
        # Test-SkuRecognisedFree -- the helper reads it when it is handed the catalogue
        # (-SkuData), and the all-free arm asks Get-PaidSkuStack (the SkuList minus the
        # recognised-free licences) for nothing. So Entra ID P1 beside a trial is identity-only
        # exactly as it is beside an explicit 0.00 licence, and a stack of nothing but trials and
        # free sign-ups is all free. Get-PaidSkuStack fails OPEN to the whole SkuList when the
        # free set cannot be read: nothing is then free, as with the raw-set test before it.
        # Statement-form on purpose: `$x = if (...) { $hashset }` ENUMERATES the HashSet through
        # the pipeline (Object[], a bare string for one element, $null when empty).
        # HashSet fallback via New-Object, not [Type]::new() -- see 100-CopilotAdoption.ps1's
        # CopilotQualifyingSkus fallback for the PowerShell 7.6.2 quirk this avoids.
        if ($tenant -and $tenant.SkuData) {
            $freeSkuSet = $tenant.SkuData.FreeSkuSet
            $skuData280 = $tenant.SkuData
        } else {
            $freeSkuSet = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
            $skuData280 = $null
        }
        # The helper returns $false on an all-free/empty stack (documented in its own
        # .DESCRIPTION -- there is no PAID identity license to name), where the old inline
        # condition's `$paidNonIdentitySkus.Count -eq 0` returned $true. That edge is REACHABLE
        # from here (ctx.IsLicensed is true for a user holding only free SKUs -- or only a
        # trial, which is free by the ruling above -- and a free SKU that is not a
        # suiteIncludes key clears the suite gate above), so it is preserved explicitly via
        # $noPaidSkus rather than silently dropped -- 050-NoActivity pairs the same helper with
        # its own all-free arm for exactly this reason.
        # The two arms together reproduce the old `$paidNonIdentitySkus.Count -eq 0` (every held
        # SKU is identity-class or free), and the PIM gate applies to both, exactly as it did
        # inline. Each arm is separately load-bearing and separately pinned. The equivalence is
        # exact for any SkuList of non-empty strings, which is the only shape reachable here --
        # Build-UserContext (UserContext.psm1:485-486) already filters blank/sentinel entries out of
        # ctx.SkuList, and a blank entry is the one input on which the helper's own truthy
        # filter and $noPaidSkus would disagree.
        # ASSIGN first: Get-PaidSkuStack returns a leading-comma array, and piping the call nests it.
        $paidStack280 = Get-PaidSkuStack -Ctx $ctx -Tenant $tenant
        $noPaidSkus = @($paidStack280).Count -eq 0
        $isIdentityOnly = ((Test-IdentityOnlyLicenseStack -SkuList $ctx.SkuList -FreeSkuSet $freeSkuSet -SkuData $skuData280) -or $noPaidSkus) -and
                          ($ctx.PimEligibleRoles -or $ctx.PimActiveRoles)
        if ($isIdentityOnly) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # No desktop apps but has desktop entitlement
        $hasDesktopEntitlement = $false
        if ($tenant -and $tenant.SkuData -and $tenant.SkuData.ContainsKey('PlanCapabilities')) {
            foreach ($sku in $ctx.SkuList) {
                $caps = if ($tenant.SkuData.PlanCapabilities.ContainsKey($sku)) { $tenant.SkuData.PlanCapabilities[$sku] } else { $null }
                if ($caps -and $caps.ContainsKey('DesktopApps') -and $caps['DesktopApps'] -eq $true) {
                    $hasDesktopEntitlement = $true; break
                }
            }
        }

        # BF-046: the trailing `-and -not $isIdentityOnly` here was unreachable-by-construction
        # -- the guard above returns $null whenever $isIdentityOnly is true, so it could only
        # ever be $false at this point. Dropped; the suppression itself is unchanged.
        if (-not $ctx.UsesDesktop -and -not $ctx.UsesWeb -and -not $ctx.UsesMobile -and
            $ctx.ActiveUser -and $ctx.HasAnyActivity) {
            # RC2 (finding #90): UsesDesktop/UsesWeb/UsesMobile are derived solely from the
            # m365AppDetail report, which is NOT covered by this scenario's
            # DependsOn=ActivityData token -- if that report failed, all three flags read
            # false for every user and this branch would assert a confirmed "no app activity"
            # zero on unmeasured data. M365AppUsageData (Helpers.psm1 Get-AvailableDataTokens)
            # surfaces whether that specific report actually downloaded.
            $m365AppMeasured = $tenant -and ($tenant.AvailableData -contains 'M365AppUsageData')
            $rec = [Recommendation]::new()
            $rec.Tag = 'NO_APP_CLIENT'; $rec.Category = 'Usage Observation'
            if ($m365AppMeasured) {
                $rec.Text = "No M365 desktop, web, or mobile app activity detected -- workload activity (email, Teams, OneDrive, SharePoint) may be occurring via delegated access, forwarding, or background sync."
            } else {
                $rec.Text = "M365 desktop/web/mobile app usage could not be measured this run (the M365 Apps usage report was unavailable), even though other workload activity (email, Teams, OneDrive, SharePoint) was detected -- verify actual app usage before treating this as delegated access, forwarding, or background sync."
            }
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $results.Add($rec)
        } elseif ($ctx.NoDesktopApps -and $hasDesktopEntitlement) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'WEB_MOBILE_ONLY'; $rec.Category = 'Usage Observation'
            $rec.Text = "No desktop apps used -- uses web/mobile only. A web-only license may be sufficient."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $results.Add($rec)
        }

        # Low workload-specific activity
        # Audit finding 29: where 135 holds its conversion (an unread send count does that) this card speaks on a forwarding
        # mailbox, and an unread send or receive count is not a low one. Other mailboxes keep the reading they had.
        $mail280 = if ($ctx.ForwardingTarget) { Get-LoaMailCountReading -Ctx $ctx } else { $null }
        $mailUnread280 = $mail280 -and ($mail280.Send.State -ne 'Measured' -or $mail280.Receive.State -ne 'Measured')
        if ($ctx.EmailIntensity -eq "Low" -and $ctx.HasExchangeEntitlement -and $ctx.Email -and -not $mailUnread280) {
            $mbNote = if ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -ge 100) {
                " but mailbox contains $([math]::Round($ctx.MailboxSizeMB / 1024, 1)) GB of data"
            } else { "" }
            $rec = [Recommendation]::new()
            $rec.Tag = 'LOW_EXCHANGE'; $rec.Category = 'Usage Observation'
            # The row exists (the gate above), so the counts are measured, and a measured zero is
            # not "low": Get-Intensity puts a total of 0 in 'Low', and the card said so.
            $exchangeLead280 = if (($ctx.EmailSend + $ctx.EmailReceive) -gt 0) {
                "Low Exchange activity ($($ctx.EmailSend) sent, $($ctx.EmailReceive) received)"
            } else {
                'No email was sent or received in the report period'
            }
            $rec.Text = "$exchangeLead280$mbNote. The current Exchange plan may be worth reviewing."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($ctx.TeamsIntensity -eq "Low" -and $ctx.HasTeamsEntitlement -and $ctx.Teams) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'LOW_TEAMS'; $rec.Category = 'Usage Observation'
            # Same rule as LOW_EXCHANGE above: the Teams row exists, so a total of 0 is measured.
            $teamsLead280 = if ($ctx.TeamsTotal -gt 0) {
                "Low Teams activity ($(Get-LoaCountPhrase -Count $ctx.TeamsTotal -Singular 'action'))"
            } else {
                'No Teams chats, calls or meetings attended were recorded in the report period'
            }
            $rec.Text = "$teamsLead280. A full Teams license may not be needed."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
