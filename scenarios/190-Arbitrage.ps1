# 190-Arbitrage.ps1 — License arbitrage opportunities
# Source: M365-LOA.ps1 lines 5720-5870 (E1→Basic, E3→BizPrem, Apps→BizApps, etc.)
@{
    Tag = 'ARBITRAGE'; Category = 'License Arbitrage'; Tier = 2; Confidence = 'Medium'; Priority = 190
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # E1 → Business Basic arbitrage
        $hasE1 = @($ctx.SkuList | Where-Object { $_ -eq "STANDARDPACK" }).Count -gt 0
        if ($hasE1) {
            $e1Price = Get-SkuMonthlyPrice "STANDARDPACK"
            $bbPrice = Get-SkuMonthlyPrice "O365_BUSINESS_ESSENTIALS"
            $savings = [math]::Round($e1Price - $bbPrice, 2)
            if ($savings -gt 0) {
                $annSavings = [math]::Round($savings * 12, 2)
                $rec = [Recommendation]::new()
                $rec.Tag = 'E1_TO_BASIC'
                $rec.Text = "E1 TO BUSINESS BASIC - Office 365 E1 ($([char]0x20AC)$($e1Price.ToString('N2'))/mo) may be a candidate for replacement with Business Basic ($([char]0x20AC)$($bbPrice.ToString('N2'))/mo) for tenants under 300 users. Same web/mobile features. Savings: $([char]0x20AC)$($savings.ToString('N2'))/mo ($([char]0x20AC)$($annSavings.ToString('N2'))/yr). Note: 300-seat limit applies."
                $rec.Savings = $annSavings; $rec.Confidence = 'Medium'; $rec.Tier = 2
                $results.Add($rec)
            }
        }

        # Apps for Enterprise → Apps for Business arbitrage
        $hasAppsEnt = @($ctx.SkuList | Where-Object { $_ -eq "OFFICESUBSCRIPTION" }).Count -gt 0
        if ($hasAppsEnt -and (-not $ctx.IsAdmin -or $ctx.IsLowPrivAdmin)) {
            $appsEntPrice = Get-SkuMonthlyPrice "OFFICESUBSCRIPTION"
            $appsBizPrice = Get-SkuMonthlyPrice "O365_BUSINESS"
            $savings = [math]::Round($appsEntPrice - $appsBizPrice, 2)
            if ($savings -gt 0) {
                $annSavings = [math]::Round($savings * 12, 2)
                $rec = [Recommendation]::new()
                $rec.Tag = 'APPS_ARBITRAGE'
                $rec.Text = "APPS ARBITRAGE - M365 Apps for Enterprise ($([char]0x20AC)$($appsEntPrice.ToString('N2'))/mo) may be a candidate for replacement with M365 Apps for Business ($([char]0x20AC)$($appsBizPrice.ToString('N2'))/mo) for tenants under 300 users. Same desktop apps. Savings: $([char]0x20AC)$($savings.ToString('N2'))/mo ($([char]0x20AC)$($annSavings.ToString('N2'))/yr)."
                $rec.Savings = $annSavings; $rec.Confidence = 'Medium'; $rec.Tier = 2
                $results.Add($rec)
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
