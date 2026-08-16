# 125-GuestReview.ps1 - Guest user with paid license
# Enhanced: checks CA/MDO coverage, calculates cheaper alternative stack,
# and shows potential savings from downgrading to minimum required licenses.
# Guest users rarely have mailboxes -- the main dependency is CA/MDO policy scope.
@{
    Tag = 'GUEST_REVIEW'; Category = 'Guest Account Review'; Tier = 1; Confidence = 'High'; Priority = 125
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsGuest) { return $null }
        if (-not $ctx.IsLicensed) { return $null }
        # Defer to 010 when it claimed this account for license removal (not SHARED_MAILBOX_HOLD).
        if (Test-DisabledForRemoval $priorResults) { return $null }

        $b2bGuestsCovered = if ($tenant -and $tenant.ContainsKey('B2bGuestsCovered')) { $tenant.B2bGuestsCovered } else { $false }

        # Free SKU path - no financial waste
        if ($ctx.AnnualCost -le 0) {
            $rec = [Recommendation]::new()
            $rec.Text = "Guest user with free SKU only -- no financial waste but review whether the license assignment is intentional."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 1
            return $rec
        }

        $E = [char]0x20AC
        $hasCA = ($ctx.MatchedScopedCaPolicy -or ($ctx.CaPolicies -and $ctx.CaPolicies -ne ''))
        $hasMDO = $ctx.MdoCoverageNonBuiltIn
        $hasMailbox = ($ctx.MailboxType -and $ctx.MailboxType -ne '' -and $ctx.MailboxType -ne 'None')

        # Capability check: only describe an entitlement as "required" or include it in the
        # alt-stack math when the guest does NOT already have it via current license. A guest
        # holding M365 E5 already has Entra P2 + MDO P2; claiming "Entra P1 / MDO P1 required"
        # and adding both into the cheaper-alternative cost is misleading.
        $_hasEntraP1Plus = $ctx.Capabilities -and $ctx.Capabilities.ContainsKey('EntraIdTier') -and ($ctx.Capabilities['EntraIdTier'] -in @('P1','P2'))
        $_hasMdoP1Plus   = $ctx.Capabilities -and (($ctx.Capabilities['MdoP1'] -eq $true) -or ($ctx.Capabilities['MdoP2'] -eq $true))

        # Build context notes
        $notes = [System.Collections.Generic.List[string]]::new()
        if ($hasCA) {
            $caCount = @($ctx.CaPolicies -split ';' | Where-Object { $_.Trim() }).Count
            if ($b2bGuestsCovered) {
                [void]$notes.Add("targeted by $caCount CA policy/policies (Entra P1 coverage provided by tenant B2B guest entitlement)")
            } elseif ($_hasEntraP1Plus) {
                [void]$notes.Add("targeted by $caCount Conditional Access policy/policies")
            } else {
                [void]$notes.Add("targeted by $caCount Conditional Access policy/policies (requires Entra ID P1)")
            }
        }
        if ($hasMDO) {
            if ($_hasMdoP1Plus) {
                [void]$notes.Add("covered by Defender for Office 365 policies")
            } else {
                [void]$notes.Add("covered by Defender for Office 365 policies (requires MDO P1)")
            }
        }
        if ($hasMailbox) {
            $mbSize = if ($ctx.MailboxSizeMB -gt 0) { " ($($ctx.MailboxSizeMB) MB)" } else { "" }
            [void]$notes.Add("has a $($ctx.MailboxType) mailbox$mbSize")
        }
        # The generic activity note only accompanies the DEPENDENCY branches -- the
        # no-dependency branch renders its own richer clause (held SKU + per-workload
        # counters, ord 44) and must not state the same fact twice (self-review 2026-07-10).
        if ($ctx.HasAnyActivity -and ($hasCA -or $hasMDO -or $hasMailbox)) { [void]$notes.Add("shows recent M365 workload activity") }
        $contextStr = if ($notes.Count -gt 0) { " Note: this guest $($notes -join '; '). " } else { " " }

        $rec = [Recommendation]::new()

        if ($hasCA -or $hasMDO -or $hasMailbox) {
            # Guest has dependencies -- calculate cheaper alternative stack.
            # Only include components the guest does NOT already have via current license,
            # otherwise the "swap to" total is fictitious and overstates savings.
            [decimal]$altMonthly = 0
            $altParts = [System.Collections.Generic.List[string]]::new()
            # Price-guard bookkeeping: a dependency leg whose price row is missing (returns 0)
            # would UNDERSTATE the alternative stack and OVERSTATE the booked delta -- track it
            # and demote instead of inventing a figure (never-invent-prices house rule).
            $unpricedLegs = [System.Collections.Generic.List[string]]::new()

            if ($hasCA -and -not $b2bGuestsCovered -and -not $_hasEntraP1Plus) {
                $p1Price = Get-SkuMonthlyPrice "AAD_PREMIUM"
                $altMonthly += $p1Price
                [void]$altParts.Add("Entra ID P1 ($E$($p1Price.ToString('N2'))/mo)")
                if ($p1Price -le 0) { [void]$unpricedLegs.Add('Entra ID P1') }
            }
            if ($hasMDO -and -not $_hasMdoP1Plus) {
                $mdoPrice = Get-SkuMonthlyPrice "ATP_ENTERPRISE"
                $altMonthly += $mdoPrice
                [void]$altParts.Add("MDO P1 ($E$($mdoPrice.ToString('N2'))/mo)")
                if ($mdoPrice -le 0) { [void]$unpricedLegs.Add('MDO P1') }
            }
            if ($hasMailbox) {
                $exoPrice = Get-SkuMonthlyPrice "EXCHANGESTANDARD"
                $altMonthly += $exoPrice
                [void]$altParts.Add("Exchange Online Plan 1 ($E$($exoPrice.ToString('N2'))/mo)")
                if ($exoPrice -le 0) { [void]$unpricedLegs.Add('Exchange Online Plan 1') }
            }

            $altAnnual = [math]::Round($altMonthly * 12, 2)
            $currentMonthly = [math]::Round($ctx.AnnualCost / 12, 2)
            $savings = [math]::Round($ctx.AnnualCost - $altAnnual, 2)

            # RC1: every branch below is a replace/right-size assessment, which is the repo's
            # Tier-2 definition -- at Tier 1, OutputWriter's D5 rule books full AnnualCost for
            # the Savings=0 branches (0 reads as unset there) and would supersede co-fired
            # Tier-2 deltas for the netted "Potential savings" branch, contradicting the prose
            # (ord 3 CRITICAL; RC5 020-SharedMailbox precedent). Only the covered-outright
            # sub-branch stays Tier 1: its alt stack is free, so savings == AnnualCost and the
            # removal semantics are genuinely Tier 1.
            if ($unpricedLegs.Count -gt 0) {
                $rec.Text = "External/guest user holding a paid license ($E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                    "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                    "A lower-cost alternative stack may provide the required policy coverage, but no pricing data is available for: $($unpricedLegs -join ', ') -- the delta could not be quantified. " +
                    "Review the replacement option once current pricing is confirmed."
                $rec.Savings = 0
                $rec.Confidence = 'Review'
                $rec.Tier = 2
            } elseif ($savings -gt 0 -and $altParts.Count -gt 0) {
                $altStack = $altParts -join ' + '
                $rec.Text = "External/guest user holding a paid license ($E$($currentMonthly.ToString('N2'))/mo, $E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                    "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                    "To maintain policy compliance at lower cost, review whether replacing with: $altStack = $E$($altMonthly.ToString('N2'))/mo ($E$($altAnnual.ToString('N2'))/yr) is appropriate. " +
                    "Potential savings: $E$($savings.ToString('N2'))/yr. " +
                    "Note: verify the guest does not actively use Power Platform services (Power Apps, Power Automate) -- these are not visible in usage reports and may require the current license."
                $rec.Savings = $savings
                $rec.Confidence = 'Review'
                $rec.Tier = 2
            } elseif ($altParts.Count -eq 0 -and $savings -gt 0) {
                # All detected dependencies are already covered at no extra per-guest cost
                # (B2B tenant coverage / entitlements already in place, no mailbox) -- the
                # paid license may be removable outright rather than swapped.
                $rec.Text = "External/guest user holding a paid license ($E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                    "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                    "The detected policy dependencies appear to be covered without this license (B2B coverage or existing entitlements) -- review whether the license can be removed. " +
                    "Potential savings: $E$($savings.ToString('N2'))/yr. " +
                    "Note: verify the guest does not actively use Power Platform services (Power Apps, Power Automate) -- these are not visible in usage reports and may require the current license."
                $rec.Savings = $savings
                $rec.Confidence = 'Review'
                $rec.Tier = 1
            } else {
                # Alternative stack is not cheaper (unlikely but handle gracefully)
                $rec.Text = "External/guest user holding a paid license ($E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                    "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                    "A lower-cost alternative may exist for the required policy coverage."
                $rec.Savings = 0
                $rec.Confidence = 'Review'
                $rec.Tier = 2
            }
        } else {
            # No dependencies -- full removal candidate. Ord 44 (RC1 fold-in): when the guest
            # shows measured activity, a High-confidence removal claim is not proportionate to
            # the evidence -- demote to Review and name the held SKU + active workloads so the
            # reader can verify the B2B-guest-access premise covers what the guest actually does.
            $activityParts = [System.Collections.Generic.List[string]]::new()
            if ($ctx.EmailTotal -gt 0) { [void]$activityParts.Add("$($ctx.EmailTotal) email actions") }
            if ($ctx.TeamsTotal -gt 0) { [void]$activityParts.Add("$($ctx.TeamsTotal) Teams actions") }
            if ($ctx.ODTotal -gt 0)    { [void]$activityParts.Add("$($ctx.ODTotal) OneDrive actions") }
            if ($ctx.SPTotal -gt 0)    { [void]$activityParts.Add("$($ctx.SPTotal) SharePoint actions") }
            # cubic PR #157 (P3): TeamsMeetingsOrganized is not a TeamsTotal summand
            # (UserContext.psm1:193), so it appeared in none of the counters above. Without it
            # the evidence list has nothing to name for the very guest whose meetings caused
            # the Confidence demotion below.
            if ($ctx.TeamsMeetingsOrganized -gt 0) { [void]$activityParts.Add("$($ctx.TeamsMeetingsOrganized) Teams meetings organized") }
            # Batch 3 Item 7: HasAnyActivity also trips on platform-usage booleans -- when the
            # counters are all zero, name the platform signal that fired instead of rendering
            # a bare "shows activity" (cascade precedent: 271-NeverActivated.ps1:88-98).
            if ($activityParts.Count -eq 0) {
                if ($ctx.UsesWeb -and $ctx.WebApps.Count -gt 0)             { [void]$activityParts.Add("Office web apps: $($ctx.WebApps -join ', ')") }
                elseif ($ctx.UsesDesktop -and $ctx.DesktopApps.Count -gt 0) { [void]$activityParts.Add("Office desktop apps: $($ctx.DesktopApps -join ', ')") }
                elseif ($ctx.UsesMobile -and $ctx.MobileApps.Count -gt 0)   { [void]$activityParts.Add("Office mobile apps: $($ctx.MobileApps -join ', ')") }
                elseif (($ctx.TeamsUsesDesktop -or $ctx.TeamsUsesWeb -or $ctx.TeamsUsesMobile) -and $ctx.TeamsPlatStr) { [void]$activityParts.Add("Teams client platforms: $($ctx.TeamsPlatStr)") }
            }
            # cubic PR #157 (P3): computed ONCE and used by BOTH the clause below and the
            # Confidence gate further down. Previously the gate included this signal while the
            # clause did not, so a meetings-only guest read "The license may be a candidate for
            # removal." at Review confidence, still booking full AnnualCost at Tier 1, with no
            # stated reason for the review -- a verdict whose cause the card withheld, which is
            # the same withheld-evidence defect the rest of this batch removes.
            $guestHumanTeams = Test-HasHumanTeamsSignal -TeamsCalls $ctx.TeamsCalls -TeamsPrivateMsg $ctx.TeamsPrivateMsg -TeamsMeetingsOrganized $ctx.TeamsMeetingsOrganized
            $activityClause = if ($ctx.HasAnyActivity -or $guestHumanTeams) {
                $partsStr = if ($activityParts.Count -gt 0) { " ($($activityParts -join ', '))" } else { "" }
                "This guest holds $($ctx.LicenseFriendly) and shows activity in the period$partsStr -- review what that access is used for before treating the license as removable. "
            } else { "" }
            $rec.Text = "External/guest user holding a paid license ($E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                "No mailbox, Conditional Access, or Defender for Office 365 dependencies detected. The license may be a candidate for removal. $activityClause" +
                "Note: verify the guest does not actively use Power Platform services (Power Apps, Power Automate) -- these are not visible in usage reports and require a license."
            $rec.Savings = $ctx.AnnualCost
            # BF-048 (scope extension, disclosed in the PR): this renders no false SENTENCE, so
            # it sits outside the tracker item's "rendered claim" wording -- but it promotes a
            # Tier-1 FULL-COST guest removal to High confidence on the same faulty signal.
            # HasAnyActivity excludes TeamsMeetingsOrganized, so a guest who organized meetings
            # was read as inactive and the removal advice was stated more confidently than the
            # evidence supports. Confidence measures evidence strength in this repo, and here
            # the inactivity evidence is directly contradicted.
            # cubic PR #157: reads the SAME $guestHumanTeams computed above the clause, so the
            # verdict and the rendered evidence cannot diverge again.
            $rec.Confidence = if ($ctx.HasAnyActivity -or $guestHumanTeams) { 'Review' } else { 'High' }
            $rec.Tier = 1
        }
        return $rec
    }
}
