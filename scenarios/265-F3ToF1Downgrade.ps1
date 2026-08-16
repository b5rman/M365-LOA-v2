# 265-F3ToF1Downgrade.ps1 - F3 user with zero email + zero OneDrive -> F1 candidate
# Matrix: F3 = Exchange Kiosk (2GB) + OneDrive Kiosk (2GB); F1 = Calendar-only + OneDrive Kiosk (2GB, same as F3)
@{
    Tag = 'F3_TO_F1'; Category = 'F3 to F1 Review'; Tier = 2; Confidence = 'Medium'; Priority = 265
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }

        # Only F3 SKUs
        # BF-028: the 2-literal list skipped Microsoft_365_F3_EEA_(no_Teams) and
        # Office_365_F3_EEA_(no_Teams). Resolve through PlanCapabilityAliases for the
        # MEMBERSHIP TEST only -- $userF3 keeps the HELD spelling, which is what
        # Get-SkuMonthlyPrice (:36) and Resolve-SkuFriendlyName (:43) must key on.
        # Held-OR-canonical so the test can only widen.
        $f3Skus = @('DESKLESSPACK','SPE_F1')
        $userF3 = $ctx.SkuList | Where-Object {
            ($_ -in $f3Skus) -or ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $f3Skus)
        } | Select-Object -First 1
        if (-not $userF3) { return $null }

        # Zero email activity.
        # BF-019: EmailTotal is Send + Receive and deliberately EXCLUDES Read Count, so this
        # gate alone let a mailbox that was actively READ during the window through -- and the
        # card below then asserts "shows zero email activity" while proposing Microsoft 365 F1,
        # which is CALENDAR-ONLY. Acting on it would remove the mailbox of someone demonstrably
        # reading mail, justified by a claim that is false for them. Same class as the RC6 fix
        # already applied to 275-StandaloneExoShelfware.
        if ($ctx.EmailTotal -gt 0 -or $ctx.EmailRead -gt 0) { return $null }

        # Zero OneDrive activity
        if ($ctx.ODTotal -gt 0) { return $null }

        # Suppress if already flagged for Tier 1
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }

        # Defer to 235-OneDriveKioskWaste (Priority 235, runs before this scenario at
        # Priority 265) -- OD_KIOSK_WASTE means OneDrive storage is >=1.5 GB of the 2 GB
        # Kiosk ceiling (abandoned synced files, not active growth). Recommending F1 here
        # (grow away from OneDrive) directly contradicts 235's "upgrade for more OneDrive
        # storage" framing on the same account.
        if ($priorResults.ContainsKey('OD_KIOSK_WASTE')) { return $null }

        # BF-028 (variant-aware target): widening the trigger to the no-Teams F3 spellings is
        # only safe if the TARGET follows the same Teams position. Pointing a no-Teams F3
        # holder at the with-Teams M365 F1 would both misstate the delta and silently
        # re-bundle Teams -- the RC4 defect class already fixed in 085/145/180/250.
        # Read from the HELD spelling's own SuiteIncludes rather than a name regex: every
        # F-series variant carries its own entry with an accurate TEAMS1 flag (verified
        # against M365SkuData.json), and canonicalising first would defeat the check, since a
        # no-Teams variant's canonical base is the WITH-Teams SKU.
        $f3SuiteIncludes = if ($tenant -and $tenant.SkuData) { $tenant.SkuData.SuiteIncludes } else { $null }
        $f3SourceHasTeams = $f3SuiteIncludes -and $f3SuiteIncludes.ContainsKey($userF3) -and ($f3SuiteIncludes[$userF3] -contains 'TEAMS1')
        $f1Sku = if ($f3SourceHasTeams) { 'M365_F1' } else { 'Microsoft_365_F1_EEA_(no_Teams)' }

        $f3Price = Get-SkuMonthlyPrice $userF3
        $f1Price = Get-SkuMonthlyPrice $f1Sku
        # Price guard (repo convention 106/232/026): an unpriced target would compute the
        # delta against 0 and book the whole F3 cost as a saving.
        if ($f3Price -le 0 -or $f1Price -le 0) { return $null }
        $delta = $f3Price - $f1Price
        $annualSave = [math]::Round($delta * 12, 2)

        if ($annualSave -le 0) { return $null }

        $f3Name = Resolve-SkuFriendlyName $userF3
        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }

        # Activity contrast: show what the user does use (if anything). SPTotal is
        # deliberately NOT listed here -- when >0 it is the BLOCKING evidence for the hedged
        # branch below and must not double-present as benign "Other activity" context
        # (RC1 ord 87); the hedge sentence names it with the correct framing instead.
        $f3ActivityParts = [System.Collections.Generic.List[string]]::new()
        if ($ctx.TeamsChatMsg -gt 0) { [void]$f3ActivityParts.Add("$($ctx.TeamsChatMsg) Teams chat messages") }
        if ($ctx.TeamsMeetings -gt 0) { [void]$f3ActivityParts.Add("$($ctx.TeamsMeetings) Teams meetings") }
        # BF-048: TeamsMeetingsOrganized is not one of TeamsTotal's summands and was consulted
        # nowhere here, so for a meetings-only user this list stayed empty and control fell to
        # the elseif below, rendering "No activity detected across any workload in the report
        # period" -- the most absolute of the three false claims this batch removes. Adding the
        # part repairs the assertion AND improves the card, since organizing meetings needs no
        # mailbox and so does not block the F1 question.
        if ($ctx.TeamsMeetingsOrganized -gt 0) { [void]$f3ActivityParts.Add("$($ctx.TeamsMeetingsOrganized) Teams meetings organized") }
        $f3ActivityNote = if ($f3ActivityParts.Count -gt 0) {
            " Other activity: $($f3ActivityParts -join ', ')."
        } elseif (-not $ctx.HasAnyActivity -and $ctx.SPTotal -eq 0) {
            # SPTotal guard: HasAnyActivity derives from the counters in production, but a
            # stale/inconsistent context must never render "No activity detected" next to
            # the SharePoint hedge sentence below (self-review 2026-07-10).
            " No activity detected across any workload in the report period."
        } else { "" }

        # F1 drops more than email/OneDrive: Office web/mobile apps go from full edit to
        # view-only, and Power Apps/Power Automate for M365, Forms, and To Do are not
        # included at all. Real SharePoint/collaboration activity (SPTotal>0) is a signal
        # the user is editing content -- something F1's view-only web apps cannot do --
        # so demote to Review instead of asserting a clean downgrade.
        # RC1 ord 87: the hedged branch also books Savings=0 -- the money column must not
        # carry a delta the prose itself says is unconfirmed; the figure stays visible in
        # the hedge sentence as advisory context (both-options).
        $hasCollabActivity = $ctx.SPTotal -gt 0
        $confidence = if ($hasCollabActivity) { 'Review' } else { 'Medium' }
        $bookedSavings = if ($hasCollabActivity) { [decimal]0 } else { $annualSave }

        $downgradeImpactNote = " Note: F1's Office web and mobile apps are view-only (not full edit like F3), and Power Apps/Power Automate for Microsoft 365, Forms, and To Do are not included in F1 -- confirm the user does not rely on these before downgrading."

        $closingSentence = if ($hasCollabActivity) {
            "The $($ctx.SPTotal) SharePoint actions in the period suggest the user is working with content -- F1's view-only web apps cannot edit files, so review what that activity is before treating this as a savings candidate. A confirmed downgrade would reduce spend by $([char]0x20AC)$($annualSave.ToString('N2'))/yr."
        } else {
            "Potential annual savings: $([char]0x20AC)$($annualSave.ToString('N2'))"
        }

        $rec = [Recommendation]::new()
        $rec.Text = "Holds $f3Name ($([char]0x20AC)$($f3Price.ToString('N2'))/mo) which includes Exchange Kiosk (2 GB email) and OneDrive Kiosk (2 GB), but shows zero email activity and zero OneDrive usage in the last $rpDays days.$f3ActivityNote Microsoft 365 F1 provides calendar-only Exchange access without email (OneDrive stays at the same 2 GB Kiosk allowance as F3) at a lower cost -- a downgrade may be worth considering if email is not needed.$downgradeImpactNote $closingSentence"
        $rec.Savings = $bookedSavings; $rec.Confidence = $confidence; $rec.Tier = 2
        return $rec
    }
}
