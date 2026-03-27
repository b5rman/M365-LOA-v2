# 130-LegacyServiceAccount.ps1 — Legacy auth only (POP3/IMAP/SMTP) service account
# Source: M365-LOA.ps1 lines 4974-4994
@{
    Tag = 'LEGACY_SERVICE'; Category = 'Legacy Service Account'; Tier = 2; Confidence = 'Medium'; Priority = 130
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if ($ctx.EmailTotal -eq 0) { return $null }
        if (-not $ctx.EmailApp) { return $null }
        if ($ctx.AnnualCost -le 50) { return $null }

        $emailClients = @()
        $ea = $ctx.EmailApp
        if ($ea.'Outlook For Windows' -in @('True','Yes')) { $emailClients += "Outlook Windows" }
        if ($ea.'Outlook For Mac'     -in @('True','Yes')) { $emailClients += "Outlook Mac" }
        if ($ea.'Outlook For Web'     -in @('True','Yes')) { $emailClients += "OWA" }
        if ($ea.'Outlook For Mobile'  -in @('True','Yes')) { $emailClients += "Outlook Mobile" }
        if ($ea.'Other For Mobile'    -in @('True','Yes')) { $emailClients += "Other Mobile" }
        if ($ea.'POP3 App'            -in @('True','Yes')) { $emailClients += "POP3" }
        if ($ea.'IMAP4 App'           -in @('True','Yes')) { $emailClients += "IMAP4" }
        if ($ea.'SMTP App'            -in @('True','Yes')) { $emailClients += "SMTP" }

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
        $savingsNote = if ($lsaSavings -gt 0) { " Potential savings: $([char]0x20AC)$($lsaSavings.ToString('N2'))/yr" } else { "" }

        $rec = [Recommendation]::new()
        $rec.Text = "LEGACY SERVICE ACCOUNT - email activity via legacy protocols only ($legacyProtos). No Outlook Desktop, OWA, or Mobile used. Likely a scan-to-email or script account. Consider downgrading to Exchange Plan 1 ($([char]0x20AC)$($exo1Price.ToString('N2'))/mo) or Kiosk.$savingsNote SECURITY: Legacy protocols bypass most Conditional Access policies."
        $rec.Savings = [math]::Max(0, $lsaSavings); $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
