# 080-FrontlinePipeline.ps1 — E3/E5 to F1/F3 frontline right-sizing
# Source: M365-LOA.ps1 lines 5230-5456
# Detects: enterprise-licensed users who only use web/mobile and could use frontline plans.
# This is a simplified extraction - the full frontline pipeline has many sub-cases.

@{
    Tag        = 'FRONTLINE'
    Category   = 'Frontline Right-Sizing'
    Tier       = 2
    Confidence = 'Medium'
    Priority   = 80
    DependsOn  = @('ActivityData')
    Evaluate   = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        if ($ctx.IsDormant) { return $null }

        # Only fire for premium suites
        $premiumSuites = if ($tenant -and $tenant.SkuData) { $tenant.SkuData.PremiumSuites } else {
            @("SPE_E3","SPE_E5","ENTERPRISEPACK","ENTERPRISEPREMIUM","MICROSOFT365_E3","MICROSOFT365_E5")
        }
        $userPremiumSku = $ctx.SkuList | Where-Object { $_ -in $premiumSuites } | Select-Object -First 1
        if (-not $userPremiumSku) { return $null }

        # Core check: no desktop app usage (web/mobile only)
        if ($ctx.UsesDesktop) { return $null }

        # Must have some activity (not flagged as no-activity)
        $hasActivity = ($ctx.EmailTotal -gt 0 -or $ctx.TeamsTotal -gt 0 -or $ctx.ODTotal -gt 0 -or $ctx.SPTotal -gt 0)
        if (-not $hasActivity) { return $null }

        # Skip admins (need full suite capabilities)
        if ($ctx.IsAdmin -and -not $ctx.IsLowPrivAdmin) { return $null }

        # Calculate savings
        $currentCost = Get-SkuMonthlyPrice $userPremiumSku
        $f3Cost      = Get-SkuMonthlyPrice "SPE_F1"  # M365 F3
        if ($f3Cost -eq 0) { $f3Cost = Get-SkuMonthlyPrice "DESKLESSPACK" }  # fallback to O365 F3
        $savings     = [math]::Round(($currentCost - $f3Cost) * 12, 2)

        if ($savings -le 0) { return $null }

        $currentFriendly = Resolve-SkuFriendlyName $userPremiumSku
        $activitySummary = @()
        if ($ctx.EmailTotal -gt 0)  { $activitySummary += "Exchange ($($ctx.EmailIntensity))" }
        if ($ctx.TeamsTotal -gt 0)  { $activitySummary += "Teams ($($ctx.TeamsIntensity))" }
        if ($ctx.ODTotal -gt 0)     { $activitySummary += "OneDrive ($($ctx.ODIntensity))" }
        if ($ctx.SPTotal -gt 0)     { $activitySummary += "SharePoint ($($ctx.SPIntensity))" }
        $actStr = $activitySummary -join ", "

        $rec = [Recommendation]::new()
        $rec.Text = "FRONTLINE CANDIDATE - holds $currentFriendly ($([char]0x20AC)$($currentCost.ToString('N2'))/mo) but shows no desktop app usage. Active workloads: $actStr (all via web/mobile). Consider M365 F3 ($([char]0x20AC)$($f3Cost.ToString('N2'))/mo) for web/mobile-only workers. Annual savings: $([char]0x20AC)$($savings.ToString('N2'))"
        $rec.Savings    = $savings
        $rec.Confidence = 'Medium'
        $rec.Tier       = 2
        return $rec
    }
}
