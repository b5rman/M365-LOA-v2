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

            # Teams Premium: organizer-driven
            if ($sku -eq "Microsoft_Teams_Premium") {
                if ($ctx.TeamsMeetingsOrganized -lt 3) {
                    $shelfCost = [math]::Round((Get-SkuMonthlyPrice $sku) * 12, 2)
                    if ($shelfCost -le 0) { continue }
                    $mtgNote = if ($ctx.TeamsMeetingsOrganized -eq 0) { "organized 0 meetings" } else { "organized only $($ctx.TeamsMeetingsOrganized) meeting(s)" }
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'INACTIVE_ADDON'; $rec.Text = "Add-on license assigned but $mtgNote in $reportPeriod. Premium features are organizer-driven.$swActNote Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2'))"
                    $rec.Savings = $shelfCost; $rec.Confidence = 'High'; $rec.Tier = 2
                    $results.Add($rec)
                }
                continue
            }

            # Visio/Project: check activations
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
                        $rec.Text = "Add-on license assigned but no $targetProduct activation detected.$swActNote Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2'))"
                        $rec.Savings = $shelfCost; $rec.Confidence = 'High'
                    } else {
                        $rec.Text = "Add-on license assigned; the activations report was unavailable for this run, so $targetProduct shelfware cannot be confirmed -- verify activation manually before reclaiming.$swActNote Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2'))"
                        $rec.Savings = 0; $rec.Confidence = 'Review'
                    }
                    $results.Add($rec)
                }
                continue
            }

            # Other expensive SKUs: generic activity check
            $hasAnyAppActivity = $ctx.UsesDesktop -or $ctx.UsesWeb -or $ctx.UsesMobile -or ($ctx.SPTotal -gt 0)
            if (-not $hasAnyAppActivity) {
                $shelfCost = [math]::Round((Get-SkuMonthlyPrice $sku) * 12, 2)
                if ($shelfCost -le 0) { continue }
                $rec = [Recommendation]::new()
                $rec.Tag = 'INACTIVE_ADDON'; $rec.Text = "Add-on license assigned but no app/SharePoint activity detected.$swActNote Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2'))"
                $rec.Savings = $shelfCost; $rec.Confidence = 'High'; $rec.Tier = 2
                $results.Add($rec)
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
