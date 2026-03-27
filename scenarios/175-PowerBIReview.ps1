# 175-PowerBIReview.ps1 — Power BI Pro vs Premium Per User vs Free
# Source: M365-LOA.ps1 lines 5112-5128
@{
    Tag = 'PBI_REVIEW'; Category = 'Power BI Review'; Tier = 2; Confidence = 'Review'; Priority = 175
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        $results = [System.Collections.Generic.List[Recommendation]]::new()

        $hasPbiPro = @($ctx.SkuList | Where-Object { $_ -eq 'POWER_BI_PRO' }).Count -gt 0
        $hasPbiPPU = @($ctx.SkuList | Where-Object { $_ -eq 'POWER_BI_PREMIUM_PER_USER' -or $_ -eq 'POWER_BI_PREMIUM_P' }).Count -gt 0

        # PPU + Pro overlap
        if ($hasPbiPPU -and $hasPbiPro) {
            $pbiProCost = [math]::Round((Get-SkuMonthlyPrice 'POWER_BI_PRO') * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'PBI_OVERLAP'
            $rec.Text = "POWER BI PRO REVIEW - user has both Power BI Premium Per User and Power BI Pro. PPU is a superset of Pro. Consider removing Pro. Annual savings: $([char]0x20AC)$($pbiProCost.ToString('N2'))"
            $rec.Savings = $pbiProCost; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
