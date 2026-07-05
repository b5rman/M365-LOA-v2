# 130-LegacyServiceAccount.ps1 - Legacy auth only (POP3/IMAP/SMTP) service account
# Source: M365-LOA.ps1 lines 4974-5010
# Includes CA/MDO compliance guard ($lsaCompNote) per monolith
@{
    Tag = 'LEGACY_SERVICE'; Category = 'Legacy Service Account'; Tier = 2; Confidence = 'Medium'; Priority = 130
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Admin identities routinely use SMTP/IMAP for scripted operations (mail-flow
        # automation, monitoring, alerting) -- that's not a "legacy service account"
        # mis-licensing pattern, it's normal admin tooling. Suppress on admins.
        if ($ctx.IsAdmin) { return $null }
        if ($ctx.EmailTotal -eq 0) { return $null }
        if (-not $ctx.EmailApp) { return $null }
        if ($ctx.AnnualCost -le 50) { return $null }

        # Use truthiness checks (Graph returns app-name strings, not booleans). A raw
        # PowerShell `if ($cellValue)` treats ANY non-empty string as true -- including
        # the literal "False"/"0" strings some report cells emit for "not used" -- which
        # would silently make every client look used and this scenario never fire.
        # Explicitly exclude those falsy-looking string values.
        $falsyValues = @('False', '0', '')
        $emailClients = @()
        $ea = $ctx.EmailApp
        if ($ea.'Outlook For Windows' -and $ea.'Outlook For Windows' -notin $falsyValues)  { $emailClients += "Outlook Windows" }
        if ($ea.'Outlook For Mac' -and $ea.'Outlook For Mac' -notin $falsyValues)          { $emailClients += "Outlook Mac" }
        if ($ea.'Outlook For Web' -and $ea.'Outlook For Web' -notin $falsyValues)          { $emailClients += "OWA" }
        if ($ea.'Outlook For Mobile' -and $ea.'Outlook For Mobile' -notin $falsyValues)    { $emailClients += "Outlook Mobile" }
        if ($ea.'Other For Mobile' -and $ea.'Other For Mobile' -notin $falsyValues)        { $emailClients += "Other Mobile" }
        if ($ea.'POP3 App' -and $ea.'POP3 App' -notin $falsyValues)                        { $emailClients += "POP3" }
        if ($ea.'IMAP4 App' -and $ea.'IMAP4 App' -notin $falsyValues)                      { $emailClients += "IMAP4" }
        if ($ea.'SMTP App' -and $ea.'SMTP App' -notin $falsyValues)                        { $emailClients += "SMTP" }

        $legacyOnlyProtocols = @("POP3","IMAP4","SMTP")
        $modernClients = @("Outlook Windows","Outlook Mac","OWA","Outlook Mobile","Other Mobile")
        $hasModern = $false; $hasLegacy = $false
        foreach ($cl in $emailClients) {
            if ($cl -in $modernClients) { $hasModern = $true }
            if ($cl -in $legacyOnlyProtocols) { $hasLegacy = $true }
        }
        if (-not $hasLegacy -or $hasModern) { return $null }

        $legacyProtos = ($emailClients | Where-Object { $_ -in $legacyOnlyProtocols }) -join "/"
        # Exchange Kiosk supports POP but not IMAP -- only offer Kiosk when IMAP4 is not in use
        $kioskAlt = if ($emailClients -notcontains 'IMAP4') { " or Exchange Kiosk (note: Kiosk supports POP but not IMAP)" } else { "" }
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
                $compParts += "Entra P1 ($([char]0x20AC)$($p1Price.ToString('N2'))/mo) for $caCount CA $(if ($caCount -eq 1) { 'policy' } else { 'policies' })"
            }
            if ($lsaNeedsMdo) {
                $mdoCount = @($ctx.MdoPolicyCoverage -split ';' | Where-Object { $_.Trim() }).Count
                $mdoPrice = Get-SkuMonthlyPrice "ATP_ENTERPRISE"
                $compParts += "MDO P1 ($([char]0x20AC)$($mdoPrice.ToString('N2'))/mo) for $mdoCount Defender $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })"
            }
            $lsaCompNote = " Standalone Exchange lacks $($compParts -join ' and ') -- add to retain coverage or exclude from scope."
        }

        $rec = [Recommendation]::new()
        $rec.Text = "Email activity via legacy protocols only ($legacyProtos) -- no Outlook Desktop, OWA, or Mobile used. Exchange Plan 1 ($([char]0x20AC)$($exo1Price.ToString('N2'))/mo)$kioskAlt may be a better fit.$savingsNote Note: legacy protocols do not support MFA or other modern authentication controls -- Microsoft recommends blocking legacy authentication via Conditional Access.$lsaCompNote"
        # NOTE: zero MUST be [decimal] -- a bare int 0 lets the .NET binder pick
        # Math.Max(int, int) and silently truncate the decimal result to a whole euro.
        $rec.Savings = [math]::Max([decimal]0, $lsaSavings); $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
