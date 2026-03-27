# 100-CopilotAdoption.ps1 — Copilot licensed but inactive
# Source: M365-LOA.ps1 lines 4996-5090
@{
    Tag = 'COPILOT'; Category = 'Copilot Adoption'; Tier = 2; Confidence = 'Medium'; Priority = 100
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }

        $copilotProductivitySkus = $tenant.SkuData.CopilotProductivitySkus
        $copilotBusinessSkus     = $tenant.SkuData.CopilotBusinessSkus
        $hasCopilotProd     = @($ctx.SkuList | Where-Object { $_ -in $copilotProductivitySkus }).Count -gt 0
        $hasCopilotBusiness = @($ctx.SkuList | Where-Object { $_ -in $copilotBusinessSkus }).Count -gt 0
        if (-not $hasCopilotProd -and -not $hasCopilotBusiness) { return $null }

        # Check Copilot usage from report
        $copilotRow = $ctx.CopilotUsage
        $copilotActive = $false
        $copilotActiveApps = [System.Collections.Generic.List[string]]::new()

        if ($copilotRow) {
            $copilotAppCols = @(
                'Microsoft Teams Copilot Last Activity Date',
                'Word Copilot Last Activity Date',
                'Excel Copilot Last Activity Date',
                'PowerPoint Copilot Last Activity Date',
                'Outlook Copilot Last Activity Date',
                'OneNote Copilot Last Activity Date',
                'Loop Copilot Last Activity Date',
                'Copilot Chat Last Activity Date'
            )
            foreach ($col in $copilotAppCols) {
                $val = $null
                try { $val = $copilotRow.$col } catch { }
                if ($val -and $val -ne '' -and $val -ne $null) {
                    $copilotActive = $true
                    $appName = ($col -replace ' Copilot Last Activity Date','') -replace 'Microsoft ',''
                    $copilotActiveApps.Add($appName)
                }
            }
        }

        $copilotSku = $ctx.SkuList | Where-Object { $_ -in ($copilotProductivitySkus + $copilotBusinessSkus) } | Select-Object -First 1
        $copilotCost = Get-SkuMonthlyPrice $copilotSku
        $copilotAnnual = [math]::Round($copilotCost * 12, 2)

        if ($copilotActive) {
            # Active - informational only
            $ctx.CopilotActiveApps = ($copilotActiveApps | Sort-Object) -join ", "
            return $null  # No recommendation needed for active Copilot users
        }

        # Inactive Copilot
        $rec = [Recommendation]::new()
        $rec.Tag = 'COPILOT_INACTIVE'
        $rec.Text = "COPILOT ADOPTION - $(Resolve-SkuFriendlyName $copilotSku) ($([char]0x20AC)$($copilotCost.ToString('N2'))/mo) assigned but no Copilot activity detected. Consider reallocating to a user who will benefit from AI assistance. Annual cost: $([char]0x20AC)$($copilotAnnual.ToString('N2'))"
        $rec.Savings = $copilotAnnual
        $rec.Confidence = 'Medium'
        $rec.Tier = 2
        return $rec
    }
}
