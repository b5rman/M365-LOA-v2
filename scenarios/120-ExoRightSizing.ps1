# 120-ExoRightSizing.ps1 — Exchange Online Plan 2 → Plan 1 downgrade
# Source: M365-LOA.ps1 lines 5144-5160
# Guards: no suite with EXO, mailbox < 50 GB, not high intensity, not litigation hold
# Data-absent fallback: EXO PLAN 2 REVIEW when mailbox/email data missing
@{
    Tag = 'EXO_RIGHTSIZE'; Category = 'EXO Right-Sizing'; Tier = 2; Confidence = 'Medium'; Priority = 120
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }

        # Detect EXO Plan 2 SKU
        $exoPlan2Skus = @("EXCHANGEENTERPRISE","EXCHANGE_S_ENTERPRISE")
        $hasExoPlan2 = @($ctx.SkuList | Where-Object { $_ -in $exoPlan2Skus }).Count -gt 0
        if (-not $hasExoPlan2) { return $null }

        # Guard: must not have a productivity suite that already includes Exchange
        $suiteIncludes = if ($tenant -and $tenant.SkuData) { $tenant.SkuData.SuiteIncludes } else { @{} }
        $addOnBundles = if ($tenant -and $tenant.SkuData -and $tenant.SkuData.PSObject.Properties['AddOnBundles']) { $tenant.SkuData.AddOnBundles } else { [System.Collections.Generic.HashSet[string]]::new() }
        $noSuiteWithExo = @($ctx.SkuList | Where-Object { $suiteIncludes.ContainsKey($_) -and -not $addOnBundles.Contains($_) }).Count -eq 0
        if (-not $noSuiteWithExo) { return $null }

        # Guard: require mailbox and email report rows (missing data ≠ zero)
        $hasMailboxRow = [bool]$ctx.Mailbox
        $hasEmailRow   = [bool]$ctx.Email

        if ($hasMailboxRow -and $hasEmailRow) {
            $mbSizeMB = $ctx.MailboxSizeMB
            if ($null -ne $mbSizeMB -and $mbSizeMB -lt 51200 -and $ctx.EmailIntensity -ne "High" -and -not $ctx.IsLitigationHold) {
                $exo2Price = Get-SkuMonthlyPrice "EXCHANGEENTERPRISE"
                $exo1Price = Get-SkuMonthlyPrice "EXCHANGESTANDARD"
                $exoSavings = [math]::Round($exo2Price - $exo1Price, 2)
                $exoAnnualSavings = [math]::Round($exoSavings * 12, 2)
                $rec = [Recommendation]::new()
                $rec.Text = "EXO PLAN 2 DOWNGRADE — Exchange Online Plan 2 ($([char]0x20AC)$($exo2Price.ToString('N2'))/mo) assigned but mailbox is $($ctx.MailboxSizeMB) MB (under 50 GB) and usage is not high. Plan 1 ($([char]0x20AC)$($exo1Price.ToString('N2'))/mo, 50 GB mailbox) may suffice — saves $([char]0x20AC)$($exoSavings.ToString('N2'))/mo ($([char]0x20AC)$($exoAnnualSavings.ToString('N2'))/yr)."
                $rec.Savings = $exoAnnualSavings; $rec.Confidence = 'Medium'; $rec.Tier = 2
                return $rec
            }
        } else {
            # Data-absent fallback: review recommendation
            $rec = [Recommendation]::new()
            $rec.Tag = 'EXO_RIGHTSIZE'
            $rec.Text = "EXO PLAN 2 REVIEW — Exchange Plan 2 assigned but mailbox size and/or activity data is missing from reports. Review size and hold requirements before considering downgrade to Plan 1."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            return $rec
        }

        return $null
    }
}
