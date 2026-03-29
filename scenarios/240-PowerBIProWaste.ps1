# 240-PowerBIProWaste.ps1 - Standalone Power BI Pro redundant with E5
# Matrix: M365 E5 includes Power BI Pro
@{
    Tag = 'PBI_PRO_WASTE'; Category = 'Power BI Pro Overlap'; Tier = 2; Confidence = 'High'; Priority = 240
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if ($ctx.SkuList.Count -lt 2) { return $null }

        # E5 suites that include Power BI Pro
        $pbiProSuites = @('SPE_E5','MICROSOFT365_E5','ENTERPRISEPREMIUM','ENTERPRISEPREMIUM_NOPSTNCONF')
        $hasE5 = @($ctx.SkuList | Where-Object { $_ -in $pbiProSuites }).Count -gt 0
        if (-not $hasE5) { return $null }

        # Standalone Power BI Pro
        $hasPbiPro = @($ctx.SkuList | Where-Object { $_ -eq 'POWER_BI_PRO' }).Count -gt 0
        if (-not $hasPbiPro) { return $null }

        $pbiPrice = Get-SkuMonthlyPrice 'POWER_BI_PRO'
        $pbiAnnual = [math]::Round($pbiPrice * 12, 2)
        $e5Name = Resolve-SkuFriendlyName ($ctx.SkuList | Where-Object { $_ -in $pbiProSuites } | Select-Object -First 1)

        $rec = [Recommendation]::new()
        $rec.Text = "POWER BI PRO OVERLAP - assigned standalone Power BI Pro ($([char]0x20AC)$($pbiPrice.ToString('N2'))/mo) alongside $e5Name which already includes Power BI Pro. The standalone license appears redundant. Review whether it can be removed. Potential annual savings: $([char]0x20AC)$($pbiAnnual.ToString('N2'))"
        $rec.Savings = $pbiAnnual; $rec.Confidence = 'High'; $rec.Tier = 2
        return $rec
    }
}
