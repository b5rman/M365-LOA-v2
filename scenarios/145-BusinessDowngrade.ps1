# 145-BusinessDowngrade.ps1 - Business Standard -> Basic downgrade
# Source: M365-LOA.ps1 lines 5689-5720
@{
    Tag = 'BIZ_DOWNGRADE'; Category = 'Business Downgrade'; Tier = 2; Confidence = 'Medium'; Priority = 145
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if ($ctx.IsAdmin -and -not $ctx.IsLowPrivAdmin) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }
        # Suppress if already flagged for removal by Tier 1
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('NEVER_SIGNED_IN')) { return $null }

        $businessStandardSkus = $tenant.SkuData.BusinessStandardSkus
        $hasBizStandard = @($ctx.SkuList | Where-Object { $_ -in $businessStandardSkus }).Count -gt 0
        if (-not $hasBizStandard) { return $null }

        if (-not $ctx.M365App) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'BIZ_BASIC_REVIEW'
            $rec.Text = "BUSINESS BASIC REVIEW - has Business Standard but M365 app platform usage data is missing. Review desktop app dependency before downgrading."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            return $rec
        }

        if (-not $ctx.UsesDesktop -and ($ctx.UsesWeb -or $ctx.UsesMobile)) {
            $stdSku   = ($ctx.SkuList | Where-Object { $_ -in $businessStandardSkus } | Select-Object -First 1)
            $stdPrice = Get-SkuMonthlyPrice $stdSku
            $basicPrice = Get-SkuMonthlyPrice "O365_BUSINESS_ESSENTIALS"
            $savings = [math]::Round($stdPrice - $basicPrice, 2)
            if ($savings -le 0) { return $null }
            $annSavings = [math]::Round($savings * 12, 2)

            $rec = [Recommendation]::new()
            $rec.Text = "BUSINESS BASIC CANDIDATE - has $(Resolve-SkuFriendlyName $stdSku) ($([char]0x20AC)$($stdPrice.ToString('N2'))/mo) but uses only web/mobile apps (no desktop). Consider downgrading to Business Basic ($([char]0x20AC)$($basicPrice.ToString('N2'))/mo). Savings: $([char]0x20AC)$($savings.ToString('N2'))/mo ($([char]0x20AC)$($annSavings.ToString('N2'))/yr)."
            $rec.Savings = $annSavings; $rec.Confidence = 'Medium'; $rec.Tier = 2
            return $rec
        }

        return $null
    }
}
