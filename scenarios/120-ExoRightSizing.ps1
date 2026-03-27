# 120-ExoRightSizing.ps1 — Exchange Online Plan 2 → Plan 1 downgrade
# Source: M365-LOA.ps1 lines 5130-5180
@{
    Tag = 'EXO_RIGHTSIZE'; Category = 'EXO Right-Sizing'; Tier = 2; Confidence = 'Medium'; Priority = 120
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }

        $exoPlan2Skus = $tenant.SkuData.ExoPlan2Skus
        $hasStandaloneExo2 = @($ctx.SkuList | Where-Object { $_ -in $exoPlan2Skus }).Count -gt 0
        if (-not $hasStandaloneExo2) { return $null }

        $mbSizeMB = $ctx.MailboxSizeMB
        if ($null -eq $mbSizeMB) { return $null }
        if ($mbSizeMB -ge 46080) { return $null }  # Over 45 GB, needs Plan 2

        # Check if archive or litigation hold prevents downgrade
        if ($ctx.IsLitigationHold) { return $null }
        if ($ctx.ArchiveStatus -eq 'Active') { return $null }

        $exo2Price = Get-SkuMonthlyPrice "EXCHANGEENTERPRISE"
        $exo1Price = Get-SkuMonthlyPrice "EXCHANGESTANDARD"
        $savings = [math]::Round($exo2Price - $exo1Price, 2)
        if ($savings -le 0) { return $null }

        $annSavings = [math]::Round($savings * 12, 2)
        $mbDisplay = if ($mbSizeMB -ge 1024) { "$([math]::Round($mbSizeMB / 1024, 1)) GB" } else { "${mbSizeMB} MB" }

        $rec = [Recommendation]::new()
        $rec.Text = "EXO PLAN 2 DOWNGRADE - has Exchange Online Plan 2 ($([char]0x20AC)$($exo2Price.ToString('N2'))/mo) but mailbox is only $mbDisplay (well under 50 GB limit). No archive or litigation hold detected. Consider downgrading to Plan 1 ($([char]0x20AC)$($exo1Price.ToString('N2'))/mo). Savings: $([char]0x20AC)$($savings.ToString('N2'))/mo ($([char]0x20AC)$($annSavings.ToString('N2'))/yr)."
        $rec.Savings = $annSavings; $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
