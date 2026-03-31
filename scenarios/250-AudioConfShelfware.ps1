# 250-AudioConfShelfware.ps1 - E5 Audio Conferencing entitlement unused
# Matrix: E5 includes full Teams Audio Conferencing (PSTN dial-in); E3 does not
# Requires: CallRecords.Read.All permission + PSTN usage data collection
@{
    Tag = 'AUDIO_CONF_SHELFWARE'; Category = 'Inactive Audio Conferencing'; Tier = 2; Confidence = 'Medium'; Priority = 250
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }

        # Only E5 suites with Audio Conferencing included
        $e5Suites = @('SPE_E5','MICROSOFT365_E5','ENTERPRISEPREMIUM')
        $userE5 = $ctx.SkuList | Where-Object { $_ -in $e5Suites } | Select-Object -First 1
        if (-not $userE5) { return $null }

        # Check if PSTN usage data is available in tenant context
        $pstnLoaded = ($tenant -and $tenant.ContainsKey('PstnUsageLoaded') -and $tenant.PstnUsageLoaded)
        $pstnLookup = if ($tenant -and $tenant.ContainsKey('LkpPstnUsage')) { $tenant.LkpPstnUsage } else { $null }

        # If PSTN data not loaded, fall back to Teams meeting+call counts
        if (-not $pstnLoaded -or -not $pstnLookup) {
            # No PSTN data - use Teams calls + meetings organized as proxy
            if ($ctx.TeamsCalls -gt 0 -or $ctx.TeamsMeetingsOrganized -gt 0) { return $null }
        } else {
            # PSTN data available - check for dial-in usage
            $hasPstnUsage = $pstnLookup.ContainsKey($ctx.UPN) -and $pstnLookup[$ctx.UPN] -gt 0
            if ($hasPstnUsage) { return $null }
        }

        # Suppress if already flagged for Tier 1 removal or E5 Voice already covers this
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('NEVER_SIGNED_IN') -or
            $priorResults.ContainsKey('E5_VOICE') -or
            $priorResults.ContainsKey('FRONTLINE') -or $priorResults.ContainsKey('FRONTLINE_RESCUE')) { return $null }

        $e5Name = Resolve-SkuFriendlyName $userE5
        $e5Price = Get-SkuMonthlyPrice $userE5
        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        $noAudioSku = if ($userE5 -eq 'ENTERPRISEPREMIUM') { 'ENTERPRISEPREMIUM_NOPSTNCONF' } else { $null }
        if ($noAudioSku) {
            $noAudioPrice = Get-SkuMonthlyPrice $noAudioSku
            $delta = $e5Price - $noAudioPrice
            $annualSave = [math]::Round($delta * 12, 2)
            $noAudioName = Resolve-SkuFriendlyName $noAudioSku
            $rec = [Recommendation]::new()
            $rec.Text = "AUDIO CONFERENCING REVIEW - holds $e5Name ($([char]0x20AC)$($e5Price.ToString('N2'))/mo) but organized 0 meetings and made 0 Teams calls in the last $rpDays days. If PSTN dial-in capability is not required, consider $noAudioName ($([char]0x20AC)$($noAudioPrice.ToString('N2'))/mo). Potential annual savings: $([char]0x20AC)$($annualSave.ToString('N2'))"
            $rec.Savings = $annualSave
        } else {
            $rec = [Recommendation]::new()
            $rec.Text = "AUDIO CONFERENCING REVIEW - holds $e5Name ($([char]0x20AC)$($e5Price.ToString('N2'))/mo) which includes Teams Audio Conferencing (PSTN dial-in), but no conferencing or calling activity was detected in the last $rpDays days. If Audio Conferencing is not required, this user may be a candidate for a license without this entitlement."
            $rec.Savings = 0
        }
        $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
