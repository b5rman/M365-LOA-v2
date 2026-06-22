# 210-ArchiveWaste.ps1 - Over-licensed archive and redundant archive add-ons
# Source: M365-LOA.ps1 lines 5180-5201
@{
    Tag = 'ARCHIVE_WASTE'; Category = 'Archive Waste'; Tier = 2; Confidence = 'High'; Priority = 210
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer to 010 when it claimed this account for license removal. NOT suppressed for
        # SHARED_MAILBOX_HOLD: a hold-bound shared mailbox keeps Plan 2, so a redundant EOA
        # archive add-on is still reclaimable (this scenario's shared-mailbox path below).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Defer to 050-NoActivity ONLY when it recommends FULL license removal. An
        # over-licensed / unprovisioned archive add-on is independent of a base-suite
        # right-size (e.g. E5->E3) and stays reclaimable after it, so a RIGHT-SIZE
        # NO_ACTIVITY (which carries Metadata['NoActRightsizeSave']) must NOT suppress this.
        # BACKGROUND_SYNC is always a full-removal signal. (adversarial-review B1)
        $noActFullRemoval = $false
        if ($priorResults.ContainsKey('NO_ACTIVITY')) {
            foreach ($r in $priorResults['NO_ACTIVITY']) {
                if (-not ($r.Metadata -and $r.Metadata.ContainsKey('NoActRightsizeSave'))) { $noActFullRemoval = $true }
            }
        }
        if ($noActFullRemoval -or $priorResults.ContainsKey('BACKGROUND_SYNC')) { return $null }
        $results = [System.Collections.Generic.List[Recommendation]]::new()

        $hasEoaStandalone = @($ctx.SkuList | Where-Object { $_ -eq "EXCHANGE_ARCHIVE" }).Count -gt 0
        if (-not $hasEoaStandalone) { return $null }

        # Redundant archive on shared mailbox with Plan 2 entitlement. Check EffectiveSkuSet
        # (service-plan expansion) as well as SkuList: an E3/E5 shared mailbox carries
        # ENTERPRISEPACK/SPE_E3/... in SkuList, not the standalone EXCHANGEENTERPRISE
        # partnumber, but its EffectiveSkuSet contains the Plan 2 entitlement.
        $hasExoPlan2 = ($ctx.EffectiveSkuSet -and $ctx.EffectiveSkuSet.Contains("EXCHANGEENTERPRISE")) -or
            @($ctx.SkuList | Where-Object { $_ -in @("EXCHANGEENTERPRISE","EXCHANGE_S_ENTERPRISE") }).Count -gt 0
        if ($ctx.IsSharedMailbox -and $hasExoPlan2) {
            $eoaCost = Get-SkuMonthlyPrice "EXCHANGE_ARCHIVE"
            $eoaAnnual = [math]::Round($eoaCost * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'REDUNDANT_ARCHIVE'
            $rec.Text = "Shared mailbox has Exchange Plan 2 AND standalone Archiving ($([char]0x20AC)$($eoaCost.ToString('N2'))/mo). Plan 2 natively includes auto-expanding archives -- the add-on may be removable. Potential annual savings: $([char]0x20AC)$($eoaAnnual.ToString('N2'))"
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
                $rec.Text = "Exchange Online Archiving add-on assigned but mailbox is only $($ctx.MailboxSizeMB) MB and no archive has been provisioned. Removing the add-on until the mailbox approaches 50 GB is an option. Annual savings: $([char]0x20AC)$($eoaCost.ToString('N2'))"
                $rec.Savings = $eoaCost; $rec.Confidence = 'High'; $rec.Tier = 2
                $results.Add($rec)
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
