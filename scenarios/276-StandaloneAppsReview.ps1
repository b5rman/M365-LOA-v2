# 276-StandaloneAppsReview.ps1 - Standalone desktop app SKU on web/mobile-only user
# Source: M365-LOA.ps1 lines 5900-5912
# Detects: OFFICESUBSCRIPTION, O365_BUSINESS, SMB_BUSINESS with no desktop activations
@{
    Tag = 'STANDALONE_APPS'; Category = 'Standalone Apps Review'; Tier = 2; Confidence = 'Medium'; Priority = 276
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if (-not $ctx.M365App) { return $null }

        $standaloneAppSkus = @("OFFICESUBSCRIPTION","O365_BUSINESS","SMB_BUSINESS")
        $appSku = $ctx.SkuList | Where-Object { $_ -in $standaloneAppSkus } | Select-Object -First 1
        if (-not $appSku) { return $null }

        # Must have web/mobile activity but NO desktop
        if ($ctx.UsesDesktop) { return $null }
        if (-not $ctx.UsesWeb -and -not $ctx.UsesMobile) { return $null }

        $appCost = Get-SkuMonthlyPrice $appSku
        $appAnnual = [math]::Round($appCost * 12, 2)
        $appName = Resolve-SkuFriendlyName $appSku
        $tenantFamily = if ($tenant.ContainsKey('TenantFamily')) { $tenant.TenantFamily } else { 'Enterprise' }
        $standaloneTarget = if ($tenantFamily -eq 'Enterprise') { "F3 or O365 E1" } else { "Business Basic or F3" }

        $rec = [Recommendation]::new()
        $rec.Text = "STANDALONE APPS REVIEW - $appName ($([char]0x20AC)$($appCost.ToString('N2'))/mo) assigned but user only uses web/mobile versions (no desktop activations). Consider downgrading to $standaloneTarget if no desktop dependency exists. Annual cost: $([char]0x20AC)$($appAnnual.ToString('N2'))"
        $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
