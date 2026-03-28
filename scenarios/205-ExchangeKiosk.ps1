# 205-ExchangeKiosk.ps1 — Exchange Plan 1 → Kiosk downgrade for OWA-only users
# Source: M365-LOA.ps1 lines 4632-4660
@{
    Tag = 'EXO_KIOSK'; Category = 'Exchange Kiosk Candidate'; Tier = 2; Confidence = 'Medium'; Priority = 205
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsDormant) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }

        $hasStandaloneExoPlan1 = @($ctx.SkuList | Where-Object { $_ -eq "EXCHANGESTANDARD" }).Count -gt 0
        if (-not $hasStandaloneExoPlan1) { return $null }
        # Skip if EXCHANGESTANDARD specifically was flagged as duplicate (not blanket tag check)
        if ($priorResults.ContainsKey('DUPLICATE') -or $priorResults.ContainsKey('DUPLICATE_REVIEW')) {
            $dupKey = if ($priorResults.ContainsKey('DUPLICATE')) { 'DUPLICATE' } else { 'DUPLICATE_REVIEW' }
            $dupRecs = $priorResults[$dupKey]
            $flaggedSkus = @($dupRecs | Where-Object { $_.Metadata -and $_.Metadata.FlaggedSkus } | ForEach-Object { $_.Metadata.FlaggedSkus }) | Select-Object -Unique
            if ($flaggedSkus -contains 'EXCHANGESTANDARD') { return $null }
        }

        if ($ctx.UsesOutlookDesktop) { return $null }
        $usesEmailMobile = ($ctx.EmailClientsStr -match 'Outlook Mobile|Other Mobile')
        if ($usesEmailMobile) { return $null }
        if ($null -eq $ctx.MailboxSizeMB -or $ctx.MailboxSizeMB -ge 2048) { return $null }

        $exoP1Price   = Get-SkuMonthlyPrice "EXCHANGESTANDARD"
        $exoKioskPrice = Get-SkuMonthlyPrice "EXCHANGEDESKLESS"
        $savings = [math]::Round($exoP1Price - $exoKioskPrice, 2)
        if ($savings -le 0) { return $null }

        $annSavings = [math]::Round($savings * 12, 2)
        $storageDisplay = if ($ctx.MailboxSizeMB -ge 1024) { "$([math]::Round($ctx.MailboxSizeMB / 1024, 1)) GB" } elseif ($ctx.MailboxSizeMB -gt 0) { "$([math]::Round($ctx.MailboxSizeMB, 1)) MB" } else { "0 MB" }

        $rec = [Recommendation]::new()
        $rec.Text = "EXCHANGE KIOSK CANDIDATE - has Exchange Plan 1 ($([char]0x20AC)$($exoP1Price.ToString('N2'))/mo) but only uses OWA and $storageDisplay storage (< 2 GB). Consider Exchange Kiosk ($([char]0x20AC)$($exoKioskPrice.ToString('N2'))/mo). Savings: $([char]0x20AC)$($savings.ToString('N2'))/mo ($([char]0x20AC)$($annSavings.ToString('N2'))/yr)."
        $rec.Savings = $annSavings; $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
