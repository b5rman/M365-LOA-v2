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

        $windowsStandaloneSkus = @("WIN10_PRO_ENT_SUB","WIN10_VDA_E5")
        $hasWinStandalone = @($ctx.SkuList | Where-Object { $_ -in $windowsStandaloneSkus }).Count -gt 0
        if (-not $hasWinStandalone) { return $null }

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
        $rec = [Recommendation]::new()
        $rec.Text = "Standalone $(Resolve-SkuFriendlyName $winSku) ($([char]0x20AC)$((Get-SkuMonthlyPrice $winSku).ToString('N2'))/mo) with no Windows platform activations -- user only active on: $($ctx.ActivatedPlatforms). The license may be a candidate for removal. Annual cost: $([char]0x20AC)$($winCost.ToString('N2'))"
        $rec.Savings = $winCost; $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
