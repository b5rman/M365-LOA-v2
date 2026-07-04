# 095-Shelfware.ps1 - Visio/Project/Power BI/Teams Premium shelfware
# Source: M365-LOA.ps1 lines 4831-4916
@{
    Tag = 'INACTIVE_ADDON'; Category = 'Shelfware'; Tier = 2; Confidence = 'High'; Priority = 95
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer when 010 has claimed this account for license REMOVAL (DISABLED_ACCOUNT /
        # DISABLED_ACCOUNT_REVIEW / DISABLED_SHARED_MAILBOX / INACTIVE_HOLD) -- a right-
        # sizing rec on top would contradict it and double-claim savings. NOT suppressed
        # for SHARED_MAILBOX_HOLD: a disabled shared mailbox kept licensed for a hold
        # still benefits from add-on reclaims (the base license stays). Replaces the old
        # blanket -not IsAccountEnabled, which over-suppressed the hold case.
        if (Test-DisabledForRemoval $priorResults) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }
        # Suppress if already flagged for removal by Tier 1
        if ($priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN')) { return $null }

        $expensiveStandalone = $tenant.SkuData.ExpensiveStandalone
        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $reportPeriod = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod } else { 'D90' }
        # The Visio/Project branch decides shelfware purely from the activations lookup. When
        # the activations report failed to download (ActivationsData token withheld), that
        # lookup is empty -- indistinguishable from "no activation" -- so booking full
        # savings would flag EVERY Visio/Project holder. Demote that branch to Review/0 when
        # activations are unverifiable. NOT a whole-scenario DependsOn: the Teams Premium and
        # generic-activity branches do not read activations and must keep firing. (audit #3)
        $activationsVerifiable = ($tenant.ContainsKey('AvailableData') -and @($tenant.AvailableData) -contains 'ActivationsData')

        # Activity context: show what the user IS doing to contextualize the shelfware finding
        $swActParts = [System.Collections.Generic.List[string]]::new()
        if ($ctx.EmailTotal -gt 0) { [void]$swActParts.Add("$($ctx.EmailTotal) emails") }
        if ($ctx.TeamsTotal -gt 0) { [void]$swActParts.Add("$($ctx.TeamsTotal) Teams actions") }
        if ($ctx.SPTotal -gt 0) { [void]$swActParts.Add("$($ctx.SPTotal) SharePoint actions") }
        $swActNote = if ($swActParts.Count -gt 0) { " User is active elsewhere: $($swActParts -join ', ')." } else { "" }

        $shelfwareProductMap = @{
            "VISIOCLIENT" = "Visio"; "PROJECTPROFESSIONAL" = "Project"; "PROJECTPREMIUM" = "Project"
        }

        foreach ($sku in $ctx.SkuList) {
            if (-not $expensiveStandalone.ContainsKey($sku)) { continue }
            # Single-claimant: 070-DuplicateDetection (Priority 70) may already have
            # claimed this SKU's full annual cost as DUPLICATE/DUPLICATE_REVIEW
            # (FlaggedSkus names it, e.g. a suite that already includes Power BI Pro).
            # Firing shelfware on top would double-claim the same euros.
            if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $sku) { continue }

            # Teams Premium: organizer-driven. TP also carries genuine attendee-level
            # features (AI-generated chapters, personalized timeline markers, live-
            # translated captions, custom backgrounds -- learn.microsoft.com/microsoftteams/
            # teams-add-on-licensing/licensing-enhance-teams) that a non-organizing but
            # actively-attending user could still be using. Demote to Review (keep savings
            # visible) when the user shows meaningful chat/meeting attendance rather than
            # asserting High confidence on organizer-count alone.
            if ($sku -eq "Microsoft_Teams_Premium") {
                if ($ctx.TeamsMeetingsOrganized -lt 3) {
                    $shelfCost = [math]::Round((Get-SkuMonthlyPrice $sku) * 12, 2)
                    if ($shelfCost -le 0) { continue }
                    $mtgNote = if ($ctx.TeamsMeetingsOrganized -eq 0) { "organized 0 meetings" } else { "organized only $($ctx.TeamsMeetingsOrganized) meeting(s)" }
                    $hasAttendeeActivity = ($ctx.TeamsTotal -gt 0)
                    $rec = [Recommendation]::new()
                    $rec.Tier = 2
                    if ($hasAttendeeActivity) {
                        $rec.Text = "Add-on license assigned but $mtgNote in $reportPeriod. Premium features are largely organizer-driven, though some (live-translated captions, personalized timeline markers) are available to attendees.$swActNote Attendee-level usage cannot be confirmed with the reports this tool collects -- verify before removing. Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2'))"
                        $rec.Savings = $shelfCost; $rec.Confidence = 'Review'
                    } else {
                        $rec.Text = "Add-on license assigned but $mtgNote in $reportPeriod. Premium features are organizer-driven.$swActNote Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2'))"
                        $rec.Savings = $shelfCost; $rec.Confidence = 'High'
                    }
                    $rec.Tag = 'INACTIVE_ADDON'
                    # Single-claimant metadata: name the SKU this branch claimed so later
                    # scenarios (100 TP-overlap, 175 PPU paths) can defer SKU-precisely
                    # instead of over-suppressing on the shared INACTIVE_ADDON tag.
                    $rec.Metadata = @{ FlaggedSkus = [string[]]@($sku) }
                    $results.Add($rec)
                }
                continue
            }

            # Visio/Project: check activations. Visio Plan 2 (VISIOCLIENT) and Project
            # Plan 3/5 (PROJECTPROFESSIONAL/PROJECTPREMIUM) also include full-featured WEB
            # apps -- per Microsoft's service description, web editing is a supported,
            # licensed usage mode -- but this codebase does not collect a dedicated Visio/
            # Project activity report that would surface web-only usage. A zero desktop
            # activation is therefore not independently corroborated by any other zero-usage
            # signal, so demote to Review (savings still shown) rather than asserting High.
            if ($shelfwareProductMap.ContainsKey($sku)) {
                $targetProduct = $shelfwareProductMap[$sku]
                $hasProductActivation = $false
                $lookups = $tenant.Lookups
                if ($lookups -and $lookups.Activations -and $lookups.Activations.ContainsKey($ctx.UPN)) {
                    foreach ($ar in $lookups.Activations[$ctx.UPN]) {
                        if ($ar.'Product Type' -match $targetProduct) { $hasProductActivation = $true; break }
                    }
                }
                if (-not $hasProductActivation) {
                    $shelfCost = [math]::Round((Get-SkuMonthlyPrice $sku) * 12, 2)
                    if ($shelfCost -le 0) { continue }
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'INACTIVE_ADDON'; $rec.Tier = 2
                    if ($activationsVerifiable) {
                        $rec.Text = "Add-on license assigned but no $targetProduct desktop activation detected. Web-app usage cannot be independently verified with the reports this tool collects -- confirm before removing.$swActNote Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2'))"
                        $rec.Savings = $shelfCost; $rec.Confidence = 'Review'
                    } else {
                        $rec.Text = "Add-on license assigned; the activations report was unavailable for this run, so $targetProduct shelfware cannot be confirmed -- verify activation manually before reclaiming.$swActNote Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2'))"
                        $rec.Savings = 0; $rec.Confidence = 'Review'
                    }
                    # Single-claimant metadata: name the SKU this branch claimed so later
                    # scenarios (100 TP-overlap, 175 PPU paths) can defer SKU-precisely
                    # instead of over-suppressing on the shared INACTIVE_ADDON tag.
                    $rec.Metadata = @{ FlaggedSkus = [string[]]@($sku) }
                    $results.Add($rec)
                }
                continue
            }

            # Other expensive SKUs (Power BI Pro / Premium Per User, Project Online
            # Essentials): generic Office desktop/web/mobile + SharePoint activity check.
            # This tool collects NO Power BI usage report, so a heavy Power BI Service user
            # with zero Office-app footprint is indistinguishable from genuine shelfware --
            # demote those SKUs specifically to Review rather than High.
            $hasAnyAppActivity = $ctx.UsesDesktop -or $ctx.UsesWeb -or $ctx.UsesMobile -or ($ctx.SPTotal -gt 0)
            if (-not $hasAnyAppActivity) {
                $shelfCost = [math]::Round((Get-SkuMonthlyPrice $sku) * 12, 2)
                if ($shelfCost -le 0) { continue }
                $rec = [Recommendation]::new()
                $rec.Tag = 'INACTIVE_ADDON'; $rec.Tier = 2
                if ($sku -in @('POWER_BI_PRO', 'POWER_BI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER')) {
                    $rec.Text = "Add-on license assigned but no app/SharePoint activity detected. Power BI Service usage is not captured by the reports this tool collects -- verify in the Power BI admin usage metrics before removing.$swActNote Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2'))"
                    $rec.Savings = $shelfCost; $rec.Confidence = 'Review'
                } else {
                    $rec.Text = "Add-on license assigned but no app/SharePoint activity detected.$swActNote Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2'))"
                    $rec.Savings = $shelfCost; $rec.Confidence = 'High'
                }
                # Single-claimant metadata: name the SKU this branch claimed so later
                # scenarios (100 TP-overlap, 175 PPU paths) can defer SKU-precisely
                # instead of over-suppressing on the shared INACTIVE_ADDON tag.
                $rec.Metadata = @{ FlaggedSkus = [string[]]@($sku) }
                $results.Add($rec)
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
