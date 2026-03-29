# 105-TeamsPhone.ps1 - Teams Phone PSTN review and calling plan shelfware
# Source: M365-LOA.ps1 lines 4918-4972
@{
    Tag = 'TEAMS_PHONE'; Category = 'Teams Phone Review'; Tier = 2; Confidence = 'Review'; Priority = 105
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }

        $teamsPhoneSkus  = $tenant.SkuData.TeamsPhoneSkus
        $callingPlanSkus = $tenant.SkuData.CallingPlanSkus
        $results = [System.Collections.Generic.List[Recommendation]]::new()

        $hasTeamsPhone = $false; $hasCallingPlan = $false
        foreach ($sku in $ctx.SkuList) {
            if ($teamsPhoneSkus.Contains($sku))  { $hasTeamsPhone  = $true }
            if ($callingPlanSkus.Contains($sku)) { $hasCallingPlan = $true }
        }

        # Teams Phone on non-human accounts
        $hasStandaloneMcoev = @($ctx.SkuList | Where-Object { $_ -eq "MCOEV" }).Count -gt 0
        if ($hasStandaloneMcoev -and ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment)) {
            $mcoevPrice  = Get-SkuMonthlyPrice "MCOEV"
            $sharedPrice = Get-SkuMonthlyPrice "MCOCAP"
            $phoneSaving = [math]::Round($mcoevPrice - $sharedPrice, 2)
            $phoneAnnual = [math]::Round($phoneSaving * 12, 2)
            $nhType = if ($ctx.IsSharedMailbox) { "Shared Mailbox" } else { $ctx.MailboxType }
            $rec = [Recommendation]::new()
            $rec.Tag = 'TEAMS_PHONE_RIGHTSIZE'
            $rec.Text = "TEAMS PHONE RIGHT-SIZING - $nhType has Teams Phone ($([char]0x20AC)$($mcoevPrice.ToString('N2'))/mo) but non-human accounts only need Teams Shared Devices ($([char]0x20AC)$($sharedPrice.ToString('N2'))/mo). Savings: $([char]0x20AC)$($phoneSaving.ToString('N2'))/mo ($([char]0x20AC)$($phoneAnnual.ToString('N2'))/yr)."
            $rec.Savings = $phoneAnnual; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        # Teams Phone without calling plan
        if ($hasTeamsPhone -and -not $hasCallingPlan -and -not $ctx.IsSharedMailbox -and -not $ctx.IsRoomOrEquipment) {
            $rec = [Recommendation]::new()
            $rec.Text = "TEAMS PHONE REVIEW - Teams Phone SKU assigned but no Microsoft Calling Plan detected. If using Direct Routing or Operator Connect, this is valid. If no PSTN route is configured, review with the Teams administrator."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $results.Add($rec)
        }

        # Calling Plan shelfware (0 calls)
        $reportPeriod = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod } else { 'D90' }
        $userCallingPlanSkus = @($ctx.SkuList | Where-Object { $callingPlanSkus.Contains($_) -and $_ -ne "MCOPSTNC" })
        if ($userCallingPlanSkus.Count -gt 0 -and $ctx.TeamsCalls -eq 0 -and $ctx.Teams) {
            foreach ($cpSku in $userCallingPlanSkus) {
                $cpPrice = Get-SkuMonthlyPrice $cpSku
                if ($cpPrice -gt 0) {
                    $cpAnnual = [math]::Round($cpPrice * 12, 2)
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'CALLING_PLAN_SHELFWARE'
                    $rec.Text = "CALLING PLAN REVIEW - $(Resolve-SkuFriendlyName $cpSku) ($([char]0x20AC)$($cpPrice.ToString('N2'))/mo) but 0 Teams calls in $reportPeriod. Annual cost: $([char]0x20AC)$($cpAnnual.ToString('N2'))"
                    $rec.Savings = $cpAnnual; $rec.Confidence = 'High'; $rec.Tier = 2
                    $results.Add($rec)
                }
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
