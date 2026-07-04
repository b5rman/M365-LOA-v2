# 215-WindowsLicenseWaste.ps1 - Standalone Windows license on non-Windows users
# Source: M365-LOA.ps1 lines 4769-4799
@{
    Tag = 'WINDOWS_WASTE'; Category = 'Windows License Waste'; Tier = 2; Confidence = 'Medium'; Priority = 215
    # ActivationsData: the "no Windows platform activations" premise is unverifiable
    # when the activations report failed to download.
    DependsOn = @('ActivityData', 'ActivationsData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }

        $windowsStandaloneSkus = @("WIN10_PRO_ENT_SUB","WIN10_VDA_E5","WIN10_VDA_E3","E3_VDA_only")
        $hasWinStandalone = @($ctx.SkuList | Where-Object { $_ -in $windowsStandaloneSkus }).Count -gt 0
        if (-not $hasWinStandalone) { return $null }

        # Cloud PC / Azure Virtual Desktop guard: per-user Windows 10/11 Enterprise E3/E5
        # (incl. VDA-channel SKUs) carries Virtual Desktop Access rights and is the documented
        # licensing prerequisite for Windows 365 Enterprise / an eligible AVD entitlement.
        # Office inside a Cloud PC/AVD/RDS session typically runs under Shared Computer
        # Activation, which does NOT count against the tracked per-device activation limit --
        # so a Mac/mobile-endpoint user working entirely through a Cloud PC can show zero
        # "Windows" platform activations while still genuinely depending on this license.
        # An active Cloud PC (any CPC_/Windows_365_ SKU, recent connection, or non-zero usage
        # hours) demotes this from a confident removal call to a Review with a verify note --
        # savings are preserved (not silently dropped) since removal may still be legitimate
        # once the Cloud PC/AVD dependency is confirmed.
        $hasCpcSku = @($ctx.SkuList | ForEach-Object { $_ -replace '[​﻿]', '' } | Where-Object { $_ -match '^(CPC_|Windows_365_)' }).Count -gt 0
        $cpcActivelyUsed = $false
        $cpcUnverifiedGap = $false
        if ($hasCpcSku -and -not $ctx.CpcNeverSignedIn) {
            $cpcRecentConnection = ($ctx.CpcDaysSinceSignIn -ne $null -and $ctx.CpcDaysSinceSignIn -ne '' -and [int]$ctx.CpcDaysSinceSignIn -lt 14)
            $cpcHasUsageHours = ($ctx.CpcUsageHours -ne $null -and $ctx.CpcUsageHours -ne '' -and [double]$ctx.CpcUsageHours -gt 0)
            if ($cpcRecentConnection -or $cpcHasUsageHours) {
                $cpcActivelyUsed = $true
            } elseif ($ctx.CpcDaysSinceSignIn -eq $null -and $ctx.CpcUsageHours -eq $null) {
                # CPC SKU is provisioned but no usage/connection data came back for this user --
                # unverifiable, not confirmed-idle (mirrors 150-CloudPcUtilization's DATA GAP path).
                $cpcUnverifiedGap = $true
            }
        }
        $cpcDependencyRisk = $cpcActivelyUsed -or $cpcUnverifiedGap

        # Check activation data for Windows platform usage
        $usesWindows = $false; $usesMacOrMobile = $false; $hasActivationData = $false
        $lookups = $tenant.Lookups
        if ($lookups -and $lookups.Activations -and $lookups.Activations.ContainsKey($ctx.UPN)) {
            $hasActivationData = $true
            foreach ($ar in $lookups.Activations[$ctx.UPN]) {
                if ([int]($ar.'Windows' -as [int]) -gt 0) { $usesWindows = $true }
                if ([int]($ar.'Mac' -as [int]) -gt 0 -or [int]($ar.'iOS' -as [int]) -gt 0 -or [int]($ar.'Android' -as [int]) -gt 0) { $usesMacOrMobile = $true }
            }
        }
        # Also check Teams Device for Windows
        if (-not $usesWindows -and $ctx.TeamsDevice) {
            $tdProps = $ctx.TeamsDevice.PSObject.Properties.Name
            if ('Used Windows' -in $tdProps -and $ctx.TeamsDevice.'Used Windows' -in @('True','Yes')) { $usesWindows = $true }
            if (-not $hasActivationData) { $hasActivationData = ($ctx.TeamsPlatStr -ne '') }
        }

        if (-not $hasActivationData -or $usesWindows -or -not $usesMacOrMobile) { return $null }

        $winSku = ($ctx.SkuList | Where-Object { $_ -in $windowsStandaloneSkus } | Select-Object -First 1)
        $winCost = [math]::Round((Get-SkuMonthlyPrice $winSku) * 12, 2)
        if ($winCost -le 0) { return $null }
        $rec = [Recommendation]::new()
        $rec.Text = "Standalone $(Resolve-SkuFriendlyName $winSku) ($([char]0x20AC)$((Get-SkuMonthlyPrice $winSku).ToString('N2'))/mo) with no Windows platform activations -- user only active on: $($ctx.ActivatedPlatforms). The license may be a candidate for removal. Annual cost: $([char]0x20AC)$($winCost.ToString('N2'))"
        $rec.Savings = $winCost; $rec.Confidence = 'Medium'; $rec.Tier = 2

        # Cloud PC / AVD dependency verification -- always surfaced, confidence demoted when risk detected.
        if ($cpcDependencyRisk) { $rec.Confidence = 'Review' }
        $rec.Text += " -- verify this license is not the VDA/Windows 365 prerequisite for an active Cloud PC or AVD deployment before removing it."

        return $rec
    }
}
