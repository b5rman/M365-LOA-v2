# 283-PowerAppsActivityReview.ps1 - Power Apps Premium on an account the confirmed audit log shows with no canvas-app launch, flow authoring or Copilot Studio agent interaction or authoring
#
# WHAT IT IS. A Savings-0 review card for Power Apps Premium (POWERAPPS_PER_USER) held by an enabled, non-guest account that shows none of the four Power Platform counts
# the audit-log collector reads: canvas-app launches, flow authoring, Copilot Studio agent interactions and Copilot Studio agent authoring. It fires on exactly one state of
# Helpers' Get-PowerPlatformUseClause, MeasuredZero (the powerapps, flow and copilot families confirmed, read whole and seen recording, and the operator's coverage
# statement on), so no real run shows it until those three families are confirmed (strict D1: AuditLogCollection's confirmation list). A Positive, an ObservedZero and an
# Unread clause all emit nothing. A Microsoft 365 Copilot interaction or an interaction with a Microsoft first-party agent does not stop it: that is a person at work, not
# Power Apps use, and the lead below names only the four counts it measured (never "agent event", never "no Power Apps use").
#
# WHY IT BOOKS NOTHING (owner decision D1, 2026-10-24; the booked path at Priority 102 was considered and NOT approved). The collector reads no model-driven app use
# (Microsoft logs it as Dataverse activity, a record family this audit does not read) and no flow runs, so a person who works in model-driven apps every day -- often the
# very reason a tenant buys Power Apps Premium -- reads exactly like an idle one, and the coverage statement speaks of environments logging to Purview, not of
# model-driven use. A measured zero of the four counts therefore cannot establish that the licence is reclaimable, and a saving booked on it would let an unknown through.
# The card says what the audit sees, names the two blind spots (customer wording rule, PR #366: say this audit does not read them, never that they are absent from the
# audit log), points to the account-level downloads a consultant checks the account in (the Power Platform admin center's Active users and All licensed users reports of
# the Power Apps license consumption view) and shows the price in the comparison voice of the zero-fork cards ("would save about ... -- shown for comparison only and not
# booked"), or Helpers' unpriced clause when the catalogue holds no price. Savings 0, no FlaggedSkus: a card that books nothing claims nothing. The euro sign is written
# through [char]0x20AC like every card, and the figure is followed by its caveat, so the dashboards' euro badge (which anchors at the END of the body) never lifts it.
#
# WHY PRIORITY 283, the informational band (281 hygiene, 282 data gap, 285 posture review). A Savings-0 card must never outrank a money card for the primary slot (281 was
# renumbered from 115 for exactly that, and 150 files its Savings-0 DATA_GAP card at 282 for the same reason, PR #249), and the card has to SEE every whole-account route first:
# 130 (legacy-protocol replacement) and 135 (forward-only conversion) run after Priority 102, so a card numbered 102 could not read them and would advise on a licence a booked
# route removes. The last scenario that books money is 278 (and tests/Scenarios.Tests.ps1 pins that nothing above 281 can book: this file's Savings writes are all a literal 0).
#
# WHY THE PER APP PLAN IS OUT (owner decision D2). Microsoft describes a per app plan as capacity allocated to an environment and consumed as app passes when apps are
# shared with users, not as a licence assigned to a person, so a per-user card can establish neither its allocation, its consumption nor a reclaimable cost. The card reads
# POWERAPPS_PER_USER exactly (D3: no alias or capability profile names another Power Apps Premium spelling; the government, BD-only and ISV-embedded spellings are other,
# unpriced offers), compared zero-width-stripped, trimmed and case-insensitively like every SKU check, and a per app plan seen on a user is classified as nothing.
#
# WHY ADMINS ARE NOT EXCLUDED (review note N3). 280-UsageObservations returns on IsAdmin because its heuristics are about productivity-user traffic; admin status alone says
# nothing about whether this licence needs review, so an administrator who holds Power Apps Premium and shows none of the four counts is asked about exactly like anyone else.
#
# Power Automate per user gets no card: the log would prove no flow idle (flow runs are not read). Stand-downs: 280's presence list of sign-in and activity cards (a card that
# already classifies the account), Helpers' Test-WholeAccountRouteBooked (no hold-safe reading: advice on using a licence is void beside a removal that merely waits on a
# hold) and a savings-aware prior claim on POWERAPPS_PER_USER (Get-PriorClaimedSkus; the leading-comma return means the call is ASSIGNED, never piped).
@{
    Tag = 'POWER_APPS_REVIEW'; Category = 'Power Apps Review'; Tier = 2; Confidence = 'Review'; Priority = 283
    DependsOn = @('AuditLogData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        # -- whose card it is ---------------------------------------------------------------------------------------------------------------------
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsGuest) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        $holdsPowerAppsPremium283 = @($ctx.SkuList | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and ((($_ -replace '[\u200B\uFEFF]', '').Trim()) -ieq 'POWERAPPS_PER_USER') }).Count -gt 0
        if (-not $holdsPowerAppsPremium283) { return $null }

        # -- stand-downs --------------------------------------------------------------------------------------------------------------------------
        # 280's list, presence-based: a card that already classifies the account as never signed in, dormant, without activity, disabled or a device account says more than
        # this one could (DORMANT_ADMIN / AUTOMATION_ACCOUNT are 040's and 030's own tags beside plain DORMANT).
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT') -or $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or
            $priorResults.ContainsKey('DORMANT') -or $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or $priorResults.ContainsKey('DISABLED_ACCOUNT') -or
            $priorResults.ContainsKey('STALE_SIGNIN')) { return $null }
        # 2026-10-09 route ruling: advice about using a licence that a booked whole-account route removes is void (savings-aware, no hold-safe reading, so a removal that waits on a
        # litigation hold is a route here too).
        if (Test-WholeAccountRouteBooked $priorResults) { return $null }
        # A card that already books this licence has spoken for it. ASSIGN the call: it returns a leading-comma array, and piping it nests the array.
        $claimed283 = Get-PriorClaimedSkus -PriorResults $priorResults
        if (@($claimed283) -contains 'POWERAPPS_PER_USER') { return $null }

        # -- the evidence: a MEASURED zero of the four Power Platform counts, nothing less ----------------------------------------------------------
        $clause283 = Get-PowerPlatformUseClause -Ctx $ctx -Tenant $tenant -Families @('powerapps', 'flow', 'copilot')
        if ($clause283.State -cne 'MeasuredZero') { return $null }

        # -- the card, built only after every gate ----------------------------------------------------------------------------------------------------
        # The lead is the card's OWN: the clause's Absence says "no ... agent event" while a first-party-agent interaction may sit on the seat, so it is never used here. The window
        # is the clause's (the families' agreed phrase, or the generic one when they differ), never a literal.
        $name283 = Resolve-SkuFriendlyName 'POWERAPPS_PER_USER'
        $lead283 = "$name283 is assigned to this account, but the audit log shows no canvas-app launch, flow authoring or Copilot Studio agent interaction or authoring by this account $($clause283.Window)."
        $coverage283 = 'The customer confirmed for this run that every relevant production environment logs to Purview.'
        $blindSpots283 = 'Model-driven app use and flow runs are not read by this audit, so the license may still be in use.'
        $followUp283 = 'In the Power Platform admin center, download the Power Apps Active users and All licensed users reports, match this account, and check its model-driven apps and the flows that depend on the license before changing it.'
        # The figure, in the comparison voice of the zero-fork cards (195's formatting of the /mo and /yr amounts). The catalogue price decides it; a licence with no price (a missing row or
        # a 0.00 one) gets Helpers' unpriced clause instead, which carries its own leading space.
        [decimal]$price283 = Get-SkuMonthlyPrice -SkuPartNumber 'POWERAPPS_PER_USER'
        if ($price283 -gt 0) {
            $monthlyText283 = ([math]::Round($price283, 2)).ToString('N2', [cultureinfo]::InvariantCulture)
            $annualText283 = ([math]::Round($price283 * 12, 2)).ToString('N2', [cultureinfo]::InvariantCulture)
            $figureSentence283 = " Removing it would save about $([char]0x20AC)$monthlyText283/mo ($([char]0x20AC)$annualText283/yr) -- shown for comparison only and not booked, because this audit cannot see model-driven app use."
        } else {
            $figureSentence283 = Get-UnpricedLicenseClause -Skus @('POWERAPPS_PER_USER') -NothingPriced $true
        }

        $rec = [Recommendation]::new()
        $rec.Tag = 'POWER_APPS_REVIEW'; $rec.Category = 'Power Apps Review'
        $rec.Text = "$lead283 $coverage283 $blindSpots283 $followUp283$figureSentence283"
        $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        return $rec
    }
}
