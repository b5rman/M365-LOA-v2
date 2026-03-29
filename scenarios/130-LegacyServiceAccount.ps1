# 130-LegacyServiceAccount.ps1 - Legacy auth only (POP3/IMAP/SMTP) service account
# Source: M365-LOA.ps1 lines 4974-5010
# Includes CA/MDO compliance guard ($lsaCompNote) per monolith
@{
    Tag = 'LEGACY_SERVICE'; Category = 'Legacy Service Account'; Tier = 2; Confidence = 'Medium'; Priority = 130
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if ($ctx.EmailTotal -eq 0) { return $null }
        if (-not $ctx.EmailApp) { return $null }
        if ($ctx.AnnualCost -le 50) { return $null }

        # Use truthiness checks (Graph returns app-name strings, not booleans)
        $emailClients = @()
        $ea = $ctx.EmailApp
        if ($ea.'Outlook For Windows')  { $emailClients += "Outlook Windows" }
        if ($ea.'Outlook For Mac')      { $emailClients += "Outlook Mac" }
        if ($ea.'Outlook For Web')      { $emailClients += "OWA" }
        if ($ea.'Outlook For Mobile')   { $emailClients += "Outlook Mobile" }
        if ($ea.'Other For Mobile')     { $emailClients += "Other Mobile" }
        if ($ea.'POP3 App')             { $emailClients += "POP3" }
        if ($ea.'IMAP4 App')            { $emailClients += "IMAP4" }
        if ($ea.'SMTP App')             { $emailClients += "SMTP" }

        $legacyOnlyProtocols = @("POP3","IMAP4","SMTP")
        $modernClients = @("Outlook Windows","Outlook Mac","OWA","Outlook Mobile","Other Mobile")
        $hasModern = $false; $hasLegacy = $false
        foreach ($cl in $emailClients) {
            if ($cl -in $modernClients) { $hasModern = $true }
            if ($cl -in $legacyOnlyProtocols) { $hasLegacy = $true }
        }
        if (-not $hasLegacy -or $hasModern) { return $null }

        $legacyProtos = ($emailClients | Where-Object { $_ -in $legacyOnlyProtocols }) -join "/"
        $exo1Price = Get-SkuMonthlyPrice 'EXCHANGESTANDARD'
        $lsaSavings = [math]::Round(($ctx.MonthlyCost - $exo1Price) * 12, 2)
        $savingsNote = if ($lsaSavings -gt 0) { " Potential savings: $([char]0x20AC)$($lsaSavings.ToString('N2'))/yr." } else { "" }

        # CA/MDO compliance guard - standalone Exchange doesn't include Entra P1 or MDO P1
        $lsaCompNote = ""
        $lsaNeedsP1 = ($ctx.CaPolicies -and $ctx.CaPolicies -ne '')
        $lsaNeedsMdo = $ctx.MdoCoverageNonBuiltIn
        if ($lsaNeedsP1 -or $lsaNeedsMdo) {
            $compParts = @()
            if ($lsaNeedsP1) {
                $caCount = @($ctx.CaPolicies -split ';' | Where-Object { $_.Trim() }).Count
                $p1Price = Get-SkuMonthlyPrice "AAD_PREMIUM"
                $compParts += "Entra ID P1 ($([char]0x20AC)$($p1Price.ToString('N2'))/mo) for $caCount Conditional Access $(if ($caCount -eq 1) { 'policy' } else { 'policies' })"
            }
            if ($lsaNeedsMdo) {
                $mdoCount = @($ctx.MdoPolicyCoverage -split ';' | Where-Object { $_.Trim() }).Count
                $mdoPrice = Get-SkuMonthlyPrice "ATP_ENTERPRISE"
                $compParts += "MDO P1 ($([char]0x20AC)$($mdoPrice.ToString('N2'))/mo) for $mdoCount Defender $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })"
            }
            $lsaCompNote = " Note: standalone Exchange does not include $($compParts -join ' or ') - add these to maintain compliance coverage, or exclude the account from the policies."
        }

        $rec = [Recommendation]::new()
        $rec.Text = "LEGACY SERVICE ACCOUNT - email activity via legacy protocols only ($legacyProtos). No Outlook Desktop, OWA, or Mobile used. Consider downgrading to Exchange Plan 1 ($([char]0x20AC)$($exo1Price.ToString('N2'))/mo) or Kiosk.$savingsNote Note: legacy protocols bypass most Conditional Access policies.$lsaCompNote"
        $rec.Savings = [math]::Max(0, $lsaSavings); $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
