# 175-PowerBIReview.ps1 — Power BI Pro vs Premium Per User vs Free
# Source: M365-LOA.ps1 lines 5126-5142
# Two paths: (1) Pro + tenant has Premium Capacity → review creator vs consumer
#             (2) PPU + Pro overlap → remove redundant Pro
@{
    Tag = 'PBI_REVIEW'; Category = 'Power BI Review'; Tier = 2; Confidence = 'Review'; Priority = 175
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        $results = [System.Collections.Generic.List[Recommendation]]::new()

        $hasPbiPro = @($ctx.SkuList | Where-Object { $_ -eq 'POWER_BI_PRO' }).Count -gt 0
        $hasPbiPPU = @($ctx.SkuList | Where-Object { $_ -eq 'POWER_BI_PREMIUM_PER_USER' -or $_ -eq 'POWER_BI_PREMIUM_P' }).Count -gt 0

        # Path 1: Pro + tenant has Premium Capacity — consumers can use Free
        $hasPbiPremiumCapacity = if ($tenant -and $tenant.ContainsKey('HasPbiPremiumCapacity')) { $tenant.HasPbiPremiumCapacity } else { $false }
        if ($hasPbiPro -and $hasPbiPremiumCapacity) {
            $pbiProCost = [math]::Round((Get-SkuMonthlyPrice 'POWER_BI_PRO') * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'PBI_REVIEW'
            $rec.Text = "POWER BI PRO REVIEW — tenant has Power BI Premium Capacity. Report consumers (viewers) can use the Free license, but creators/publishers who build reports, publish to workspaces, or use dataflows still require Pro. Review this user's role before downgrading. Annual cost: $([char]0x20AC)$($pbiProCost.ToString('N2'))"
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $results.Add($rec)
        }

        # Path 2: PPU + Pro overlap — PPU is superset of Pro
        if ($hasPbiPPU -and $hasPbiPro) {
            $pbiProCost = [math]::Round((Get-SkuMonthlyPrice 'POWER_BI_PRO') * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'PBI_OVERLAP'
            $rec.Text = "POWER BI PRO REVIEW — user has both Power BI Premium Per User and Power BI Pro. Premium Per User is a superset of Pro — the separate Pro license is not needed. Consider removing it. Annual savings: $([char]0x20AC)$($pbiProCost.ToString('N2'))"
            $rec.Savings = $pbiProCost; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
