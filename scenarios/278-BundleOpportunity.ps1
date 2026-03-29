# 278-BundleOpportunity.ps1 - A la carte SKU consolidation into Business Standard
# Source: M365-LOA.ps1 lines 5914-5960
# Two paths: (1) Exchange Kiosk + Apps -> Business Standard
#             (2) Exchange Plan 1 + Apps -> Business Standard
# Both gated by: tenantFamily != Enterprise, businessFamilyConsumed < 250
@{
    Tag = 'BUNDLE_OPPORTUNITY'; Category = 'Bundle Opportunity'; Tier = 2; Confidence = 'High'; Priority = 278
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }

        $tenantFamily = if ($tenant.ContainsKey('TenantFamily')) { $tenant.TenantFamily } else { 'Enterprise' }
        if ($tenantFamily -eq 'Enterprise') { return $null }

        # 250-seat safety buffer (300-seat hard limit minus headroom)
        $bizFamilyConsumed = if ($tenant.ContainsKey('BusinessFamilyConsumed')) { $tenant.BusinessFamilyConsumed } else { 999 }
        if ($bizFamilyConsumed -ge 250) { return $null }

        # Check for standalone app SKUs
        $standaloneAppSkus = @("OFFICESUBSCRIPTION","O365_BUSINESS","SMB_BUSINESS")
        $appSku = $ctx.SkuList | Where-Object { $_ -in $standaloneAppSkus } | Select-Object -First 1
        if (-not $appSku) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # -- Path 1: Exchange Kiosk + Apps -> Business Standard --
        $hasKiosk = @($ctx.SkuList | Where-Object { $_ -eq "EXCHANGEDESKLESS" }).Count -gt 0
        if ($hasKiosk) {
            $kioskPrice = Get-SkuMonthlyPrice "EXCHANGEDESKLESS"
            $appCost = Get-SkuMonthlyPrice $appSku
            $combinedCost = $kioskPrice + $appCost
            $bizStdPrice = Get-SkuMonthlyPrice "M365_BUSINESS_STANDARD"
            if ($combinedCost -gt $bizStdPrice -and $bizStdPrice -gt 0) {
                $savings = [math]::Round($combinedCost - $bizStdPrice, 2)
                $annualSavings = [math]::Round($savings * 12, 2)
                $appName = Resolve-SkuFriendlyName $appSku
                $rec = [Recommendation]::new()
                $rec.Tag = 'BUNDLE_OPPORTUNITY'
                $rec.Text = "BUNDLE OPPORTUNITY - Exchange Kiosk ($([char]0x20AC)$($kioskPrice.ToString('N2'))/mo) + $appName ($([char]0x20AC)$($appCost.ToString('N2'))/mo) = $([char]0x20AC)$($combinedCost.ToString('N2'))/mo. Consider consolidating into M365 Business Standard ($([char]0x20AC)$($bizStdPrice.ToString('N2'))/mo) to save $([char]0x20AC)$($savings.ToString('N2'))/mo ($([char]0x20AC)$($annualSavings.ToString('N2'))/yr) AND upgrade mailbox from 2 GB to 50 GB + add 1 TB OneDrive. Note: Business SKUs limited to 300-seat tenants."
                $rec.Savings = $annualSavings; $rec.Confidence = 'High'; $rec.Tier = 2
                $results.Add($rec)
            }
        }

        # -- Path 2: Exchange Plan 1 + Apps -> Business Standard --
        $hasExoPlan1 = @($ctx.SkuList | Where-Object { $_ -eq "EXCHANGESTANDARD" }).Count -gt 0
        if ($hasExoPlan1 -and -not $hasKiosk) {
            $exoP1Price = Get-SkuMonthlyPrice "EXCHANGESTANDARD"
            $appCost = Get-SkuMonthlyPrice $appSku
            $combined = $exoP1Price + $appCost
            $bizStdPrice = Get-SkuMonthlyPrice "M365_BUSINESS_STANDARD"
            if ($combined -gt $bizStdPrice -and $bizStdPrice -gt 0) {
                $savings = [math]::Round($combined - $bizStdPrice, 2)
                $annSavings = [math]::Round($savings * 12, 2)
                $appName = Resolve-SkuFriendlyName $appSku
                $rec = [Recommendation]::new()
                $rec.Tag = 'BUNDLE_OPPORTUNITY'
                $rec.Text = "BUNDLE OPPORTUNITY - Exchange Plan 1 ($([char]0x20AC)$($exoP1Price.ToString('N2'))/mo) + $appName ($([char]0x20AC)$($appCost.ToString('N2'))/mo) = $([char]0x20AC)$($combined.ToString('N2'))/mo. Consider consolidating into M365 Business Standard ($([char]0x20AC)$($bizStdPrice.ToString('N2'))/mo) to save $([char]0x20AC)$($savings.ToString('N2'))/mo ($([char]0x20AC)$($annSavings.ToString('N2'))/yr) AND gain Teams + 1 TB OneDrive included. Note: Business SKUs limited to 300-seat tenants."
                $rec.Savings = $annSavings; $rec.Confidence = 'High'; $rec.Tier = 2
                $results.Add($rec)
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
