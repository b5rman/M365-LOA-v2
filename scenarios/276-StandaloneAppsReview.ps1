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

        # Single-claimant rule: defer when 070 already flagged this standalone Apps SKU as
        # duplicate-of-suite (FlaggedSkus metadata) -- e.g. a full suite (which already covers
        # the app) plus a standalone Apps SKU would otherwise get 070's "drop the redundant
        # standalone SKU" advice AND this scenario's "downgrade to F3/E1" advice at once.
        foreach ($dupTag in @('DUPLICATE', 'DUPLICATE_REVIEW')) {
            if (-not $priorResults.ContainsKey($dupTag)) { continue }
            foreach ($dupRec in $priorResults[$dupTag]) {
                if ($dupRec.Metadata -and $dupRec.Metadata.ContainsKey('FlaggedSkus') -and
                    ([string[]]$dupRec.Metadata['FlaggedSkus']) -contains $appSku) { return $null }
            }
        }

        # Must have web/mobile activity but NO desktop
        if ($ctx.UsesDesktop) { return $null }
        if (-not $ctx.UsesWeb -and -not $ctx.UsesMobile) { return $null }

        $appCost = Get-SkuMonthlyPrice $appSku
        $appAnnual = [math]::Round($appCost * 12, 2)
        $appName = Resolve-SkuFriendlyName $appSku
        $tenantFamily = if ($tenant.ContainsKey('TenantFamily')) { $tenant.TenantFamily } else { 'Enterprise' }
        $standaloneTarget = if ($tenantFamily -eq 'Enterprise') { "F3 or O365 E1" } else { "Business Basic or F3" }

        $rec = [Recommendation]::new()
        $rec.Text = "$appName ($([char]0x20AC)$($appCost.ToString('N2'))/mo) assigned but user only uses web/mobile versions (no desktop activations). A downgrade to $standaloneTarget may be worth exploring if no desktop dependency exists. Annual cost: $([char]0x20AC)$($appAnnual.ToString('N2'))"
        $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
