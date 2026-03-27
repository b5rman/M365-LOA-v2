# 195-FrankensteinSuite.ps1 — A la carte waste (EXO + Desktop, Basic + Apps, F-series + add-ons)
# Source: M365-LOA.ps1 lines 5483-5500, 5899-5967
@{
    Tag = 'FRANKENSTEIN'; Category = 'Frankenstein Suite'; Tier = 2; Confidence = 'Medium'; Priority = 195
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if ($ctx.SkuList.Count -lt 2) { return $null }
        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # Frankenstein Frontline — F-series base + expensive add-ons exceeding full suite cost
        $fSeriesSkus = @("SPE_F1","DESKLESSPACK","M365_F1","M365_F1_COMM")
        $userFSku = $ctx.SkuList | Where-Object { $_ -in $fSeriesSkus } | Select-Object -First 1
        if ($userFSku) {
            $fPrice = Get-SkuMonthlyPrice $userFSku
            $addOnSkus = @($ctx.SkuList | Where-Object { $_ -ne $userFSku -and (Get-SkuMonthlyPrice $_) -gt 0 })
            if ($addOnSkus.Count -ge 2) {
                [decimal]$addOnTotal = 0
                foreach ($a in $addOnSkus) { $addOnTotal += Get-SkuMonthlyPrice $a }
                $totalCost = $fPrice + $addOnTotal
                $e3Price = Get-SkuMonthlyPrice "SPE_E3"
                if ($totalCost -gt $e3Price -and $e3Price -gt 0) {
                    $savings = [math]::Round(($totalCost - $e3Price) * 12, 2)
                    $addOnNames = ($addOnSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'FRANKENSTEIN_FRONTLINE'
                    $rec.Text = "FRANKENSTEIN FRONTLINE - $(Resolve-SkuFriendlyName $userFSku) + $($addOnSkus.Count) add-ons ($addOnNames) = $([char]0x20AC)$($totalCost.ToString('N2'))/mo exceeds M365 E3 ($([char]0x20AC)$($e3Price.ToString('N2'))/mo). Consider consolidating. Savings: $([char]0x20AC)$([math]::Round($totalCost - $e3Price, 2).ToString('N2'))/mo ($([char]0x20AC)$($savings.ToString('N2'))/yr)."
                    $rec.Savings = $savings; $rec.Confidence = 'Medium'; $rec.Tier = 2
                    $results.Add($rec)
                }
            }
        }

        # Business Basic + Apps for Business → Business Standard
        $hasBasic = @($ctx.SkuList | Where-Object { $_ -in @("O365_BUSINESS_ESSENTIALS","M365_BUSINESS_BASIC","SMB_BUSINESS_ESSENTIALS") }).Count -gt 0
        $hasApps  = @($ctx.SkuList | Where-Object { $_ -in @("O365_BUSINESS","SMB_BUSINESS") }).Count -gt 0
        if ($hasBasic -and $hasApps) {
            $basicSku = $ctx.SkuList | Where-Object { $_ -in @("O365_BUSINESS_ESSENTIALS","M365_BUSINESS_BASIC","SMB_BUSINESS_ESSENTIALS") } | Select-Object -First 1
            $appsSku  = $ctx.SkuList | Where-Object { $_ -in @("O365_BUSINESS","SMB_BUSINESS") } | Select-Object -First 1
            $basicPrice = Get-SkuMonthlyPrice $basicSku
            $appsPrice  = Get-SkuMonthlyPrice $appsSku
            $combined   = $basicPrice + $appsPrice
            $stdPrice   = Get-SkuMonthlyPrice "O365_BUSINESS_PREMIUM"
            if ($combined -gt $stdPrice -and $stdPrice -gt 0) {
                $savings = [math]::Round(($combined - $stdPrice) * 12, 2)
                $rec = [Recommendation]::new()
                $rec.Tag = 'FRANKENSTEIN_BUNDLE'
                $rec.Text = "BUNDLE OPPORTUNITY - $(Resolve-SkuFriendlyName $basicSku) + $(Resolve-SkuFriendlyName $appsSku) = $([char]0x20AC)$($combined.ToString('N2'))/mo. M365 Business Standard is $([char]0x20AC)$($stdPrice.ToString('N2'))/mo. Savings: $([char]0x20AC)$([math]::Round($combined - $stdPrice, 2).ToString('N2'))/mo ($([char]0x20AC)$($savings.ToString('N2'))/yr)."
                $rec.Savings = $savings; $rec.Confidence = 'High'; $rec.Tier = 2
                $results.Add($rec)
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
