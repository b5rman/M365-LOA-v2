# 275-StandaloneExoShelfware.ps1 - Standalone Exchange Online with zero email activity
# Matrix: Standalone EXO Plan 1/2 (not part of suite) with no email usage
@{
    Tag = 'EXO_SHELFWARE'; Category = 'Exchange Shelfware'; Tier = 1; Confidence = 'High'; Priority = 275
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        if ($ctx.IsLitigationHold) { return $null }

        # Only standalone Exchange Online (not part of a suite)
        $exoStandalone = @('EXCHANGESTANDARD','EXCHANGEENTERPRISE')
        $userExo = $ctx.SkuList | Where-Object { $_ -in $exoStandalone } | Select-Object -First 1
        if (-not $userExo) { return $null }

        # Check user doesn't also have a suite (which makes EXO standalone redundant - handled by 070-Duplicate)
        $suiteSkus = @('SPE_E3','SPE_E5','MICROSOFT365_E3','MICROSOFT365_E5',
            'ENTERPRISEPACK','ENTERPRISEPREMIUM','SPB','O365_BUSINESS_PREMIUM','O365_BUSINESS_ESSENTIALS')
        $hasSuite = @($ctx.SkuList | Where-Object { $_ -in $suiteSkus }).Count -gt 0
        if ($hasSuite) { return $null }

        # Zero email activity
        if ($ctx.EmailTotal -gt 0) { return $null }

        # Suppress if already flagged for Tier 1
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN')) { return $null }

        # Policy dependency note
        $policyNotes = @()
        if ($ctx.MatchedScopedCaPolicy -or $ctx.CaPolicies) { $policyNotes += "Conditional Access policies" }
        if ($ctx.MdoCoverageNonBuiltIn) { $policyNotes += "Defender for Office 365 policies" }
        $policyWarning = if ($policyNotes.Count -gt 0) { " Note: this user is covered by $($policyNotes -join ' and '). Review policy dependencies before acting." } else { "" }

        $exoPrice = Get-SkuMonthlyPrice $userExo
        $exoAnnual = [math]::Round($exoPrice * 12, 2)
        $exoName = Resolve-SkuFriendlyName $userExo

        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        $rec = [Recommendation]::new()
        $rec.Text = "Standalone $exoName ($([char]0x20AC)$($exoPrice.ToString('N2'))/mo) with zero email activity (no sends, receives, or reads) in the last $rpDays days. As this is a standalone email license with no other workloads, the license may no longer be needed. Consider whether this mailbox serves a purpose (e.g., forwarding, shared access) before acting.$policyWarning Potential annual savings: $([char]0x20AC)$($exoAnnual.ToString('N2'))"
        $rec.Savings = $exoAnnual; $rec.Confidence = 'High'; $rec.Tier = 1
        return $rec
    }
}
