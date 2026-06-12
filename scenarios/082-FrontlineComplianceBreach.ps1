# 082-FrontlineComplianceBreach.ps1 - F1/F3 users with desktop Office activations
# Source: M365-LOA.ps1 lines 5471-5496
# F-series only entitles web/mobile apps - desktop activations are a licensing violation
@{
    Tag = 'FRONTLINE_COMPLIANCE'; Category = 'Licensing Compliance Gap'; Tier = 3; Confidence = 'High'; Priority = 82
    # Reads lookups.Activations directly -- without the activations report the scenario
    # can never fire, so gate it explicitly (honest skip in the per-user log).
    DependsOn = @('ActivationsData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }

        $fSeriesSkus = @("SPE_F1","M365_F1","DESKLESSPACK")
        $userFSku = $ctx.SkuList | Where-Object { $_ -in $fSeriesSkus } | Select-Object -First 1
        if (-not $userFSku) { return $null }

        # Skip if user also has a desktop-entitling SKU (legitimate co-assignment)
        $desktopEntitlingSkus = @("SPE_E3","SPE_E5","MICROSOFT365_E3","MICROSOFT365_E5",
            "ENTERPRISEPACK","ENTERPRISEPREMIUM","SPB","O365_BUSINESS_PREMIUM",
            "OFFICESUBSCRIPTION","O365_BUSINESS","SMB_BUSINESS",
            "M365_BUSINESS_STANDARD","M365_BUSINESS_PREMIUM")
        $hasDesktopEntitlement = @($ctx.SkuList | Where-Object { $_ -in $desktopEntitlingSkus }).Count -gt 0
        if ($hasDesktopEntitlement) { return $null }

        # Check for desktop Office activations (Windows/Mac)
        $lookups = $tenant.Lookups
        $desktopActCount = 0; $desktopProducts = @()
        if ($lookups -and $lookups.Activations -and $lookups.Activations.ContainsKey($ctx.UPN)) {
            foreach ($ar in $lookups.Activations[$ctx.UPN]) {
                if ($ar.'Product Type' -match 'Office|Microsoft 365 Apps|M365 Apps') {
                    $winAct = [int]($ar.'Windows' -as [int])
                    $macAct = [int]($ar.'Mac' -as [int])
                    if ($winAct -gt 0 -or $macAct -gt 0) {
                        $desktopActCount += $winAct + $macAct
                        $desktopProducts += $ar.'Product Type'
                    }
                }
            }
        }
        if ($desktopActCount -eq 0) { return $null }

        $fSkuName = Resolve-SkuFriendlyName $userFSku
        $productList = ($desktopProducts | Select-Object -Unique) -join ', '
        $rec = [Recommendation]::new()
        $rec.Text = "$fSkuName user has $desktopActCount desktop Office activation(s) ($productList on Windows/Mac). F-series licenses only entitle web and mobile apps -- desktop activations require E3, E5, Business Standard/Premium, or a standalone Apps license. Review whether the F-series license is appropriate for this user."
        $rec.ComplianceCost = 0; $rec.Confidence = 'High'; $rec.Tier = 3
        return $rec
    }
}
