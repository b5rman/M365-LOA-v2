# 265-F3ToF1Downgrade.ps1 - F3 user with zero email + zero OneDrive -> F1 candidate
# Matrix: F3 = Exchange Kiosk (2GB) + OneDrive Kiosk (2GB); F1 = Calendar-only + no OneDrive
@{
    Tag = 'F3_TO_F1'; Category = 'F3 to F1 Review'; Tier = 2; Confidence = 'Medium'; Priority = 265
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }

        # Only F3 SKUs
        $f3Skus = @('DESKLESSPACK','SPE_F1')
        $userF3 = $ctx.SkuList | Where-Object { $_ -in $f3Skus } | Select-Object -First 1
        if (-not $userF3) { return $null }

        # Zero email activity
        if ($ctx.EmailTotal -gt 0) { return $null }

        # Zero OneDrive activity
        if ($ctx.ODTotal -gt 0) { return $null }

        # Suppress if already flagged for Tier 1
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('NEVER_SIGNED_IN')) { return $null }

        $f3Price = Get-SkuMonthlyPrice $userF3
        $f1Price = Get-SkuMonthlyPrice 'M365_F1'
        $delta = $f3Price - $f1Price
        $annualSave = [math]::Round($delta * 12, 2)

        if ($annualSave -le 0) { return $null }

        $f3Name = Resolve-SkuFriendlyName $userF3
        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        $rec = [Recommendation]::new()
        $rec.Text = "F3 TO F1 REVIEW - holds $f3Name ($([char]0x20AC)$($f3Price.ToString('N2'))/mo) which includes Exchange Kiosk (2 GB email) and OneDrive Kiosk (2 GB), but shows zero email activity and zero OneDrive usage in the last $rpDays days. Microsoft 365 F1 provides calendar-only Exchange access without email or OneDrive at a lower cost. Review whether email and file storage are needed for this frontline user. Potential annual savings: $([char]0x20AC)$($annualSave.ToString('N2'))"
        $rec.Savings = $annualSave; $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
