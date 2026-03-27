# 210-ArchiveWaste.ps1 — Over-licensed archive and redundant archive add-ons
# Source: M365-LOA.ps1 lines 5180-5201
@{
    Tag = 'ARCHIVE_WASTE'; Category = 'Archive Waste'; Tier = 2; Confidence = 'High'; Priority = 210
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        $results = [System.Collections.Generic.List[Recommendation]]::new()

        $hasEoaStandalone = @($ctx.SkuList | Where-Object { $_ -eq "EXCHANGE_ARCHIVE" }).Count -gt 0
        if (-not $hasEoaStandalone) { return $null }

        # Redundant archive on shared mailbox with Plan 2
        $hasExoPlan2 = @($ctx.SkuList | Where-Object { $_ -in @("EXCHANGEENTERPRISE","EXCHANGE_S_ENTERPRISE") }).Count -gt 0
        if ($ctx.IsSharedMailbox -and $hasExoPlan2) {
            $eoaCost = Get-SkuMonthlyPrice "EXCHANGE_ARCHIVE"
            $eoaAnnual = [math]::Round($eoaCost * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'REDUNDANT_ARCHIVE'
            $rec.Text = "REDUNDANT ARCHIVE - Shared mailbox has Exchange Plan 2 AND standalone Archiving ($([char]0x20AC)$($eoaCost.ToString('N2'))/mo). Plan 2 natively includes auto-expanding archives. Consider removing the add-on. Potential annual savings: $([char]0x20AC)$($eoaAnnual.ToString('N2'))"
            $rec.Savings = $eoaAnnual; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
            return $results.ToArray()
        }

        # Over-licensed archive (small mailbox, no archive provisioned)
        if ($ctx.HasExchangeEntitlement -and -not $ctx.EffectiveSkuSet.Contains("EXCHANGEENTERPRISE")) {
            if ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -lt 25600 -and $ctx.MailboxHasArchive -notin @('True','Yes')) {
                $eoaCost = [math]::Round((Get-SkuMonthlyPrice "EXCHANGE_ARCHIVE") * 12, 2)
                $rec = [Recommendation]::new()
                $rec.Tag = 'OVER_LICENSED_ARCHIVE'
                $rec.Text = "OVER-LICENSED ARCHIVE - Exchange Online Archiving add-on assigned but mailbox is only $($ctx.MailboxSizeMB) MB and no archive exists. Consider removing until the mailbox approaches 50 GB. Annual savings: $([char]0x20AC)$($eoaCost.ToString('N2'))"
                $rec.Savings = $eoaCost; $rec.Confidence = 'High'; $rec.Tier = 2
                $results.Add($rec)
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
