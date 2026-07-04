# 180-E5VoiceShelfware.ps1 - E5 Voice shelfware (swap to No-PSTN variant)
# Source: M365-LOA.ps1 lines 5830-5854
@{
    Tag = 'E5_VOICE'; Category = 'E5 Voice Review'; Tier = 2; Confidence = 'Medium'; Priority = 180
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Suppress when contradictory scenarios already fired
        if ($priorResults.ContainsKey('NON_HUMAN_PREMIUM')) { return $null }
        if ($priorResults.ContainsKey('TEAMS_UNBUNDLING')) { return $null }
        # Suppress when frontline downgrade already recommended (target license has no audio conf).
        # Includes FRONTLINE_BLOCKED to match the rest of the frontline-consumer family (245/
        # 250/255/270/271) -- 180 was the last instance still omitting it.
        if ($priorResults.ContainsKey('FRONTLINE') -or $priorResults.ContainsKey('FRONTLINE_RESCUE') -or
            $priorResults.ContainsKey('FRONTLINE_BLOCKED')) { return $null }
        # Defer when 010 has claimed this account for license REMOVAL (DISABLED_ACCOUNT /
        # DISABLED_ACCOUNT_REVIEW / DISABLED_SHARED_MAILBOX / INACTIVE_HOLD) -- a voice
        # downgrade rec on top would contradict it and double-claim savings. NOT suppressed
        # for SHARED_MAILBOX_HOLD (base license stays licensed for the hold).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Suppress when Tier-1 removal already recommended (voice shelfware is inherent)
        if ($priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN')) { return $null }

        $e5VoiceSkus = @("SPE_E5","MICROSOFT365_E5","ENTERPRISEPREMIUM")
        $e5NoVoiceSkus = @("SPE_E5_NOPSTNCONF","ENTERPRISEPREMIUM_NOPSTNCONF")
        $hasE5Voice = @($ctx.SkuList | Where-Object { $_ -in $e5VoiceSkus }).Count -gt 0
        if (-not $hasE5Voice) { return $null }
        if ($ctx.TeamsCalls -gt 0) { return $null }  # Using voice features

        $e5Sku = $ctx.SkuList | Where-Object { $_ -in $e5VoiceSkus } | Select-Object -First 1
        $e5Price = Get-SkuMonthlyPrice $e5Sku
        $noVoiceSku = if ($e5Sku -eq "ENTERPRISEPREMIUM") { "ENTERPRISEPREMIUM_NOPSTNCONF" } else { "SPE_E5_NOPSTNCONF" }
        $noVoicePrice = Get-SkuMonthlyPrice $noVoiceSku
        $savings = [math]::Round($e5Price - $noVoicePrice, 2)
        if ($savings -le 0) { return $null }

        $annSavings = [math]::Round($savings * 12, 2)
        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }

        # Teams activity context: distinguish "Teams user who doesn't call" from "not a Teams user"
        $voiceCtxParts = [System.Collections.Generic.List[string]]::new()
        if ($ctx.TeamsMeetings -gt 0) { [void]$voiceCtxParts.Add("$($ctx.TeamsMeetings) meetings") }
        if ($ctx.TeamsChatMsg -gt 0) { [void]$voiceCtxParts.Add("$($ctx.TeamsChatMsg) chat messages") }
        $voiceCtx = if ($voiceCtxParts.Count -gt 0) {
            " Other Teams activity: $($voiceCtxParts -join ', ') -- voice specifically is unused."
        } elseif ($ctx.TeamsTotal -eq 0) {
            " No Teams activity at all in the report period."
        } else { "" }

        $rec = [Recommendation]::new()
        $rec.Text = "Has $(Resolve-SkuFriendlyName $e5Sku) ($([char]0x20AC)$($e5Price.ToString('N2'))/mo) but 0 Teams calls in the last $rpDays days.$voiceCtx The No-PSTN variant ($([char]0x20AC)$($noVoicePrice.ToString('N2'))/mo) may be worth considering. Savings: $([char]0x20AC)$($savings.ToString('N2'))/mo ($([char]0x20AC)$($annSavings.ToString('N2'))/yr)."
        $rec.Savings = $annSavings; $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
