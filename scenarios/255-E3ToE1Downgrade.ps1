# 255-E3ToE1Downgrade.ps1 - E3 user with web/mobile only + small mailbox -> E1 candidate
# Matrix: E3 = M365 Apps Enterprise + EXO Plan 2 (100GB) + SPO Plan 2; E1 = web only + EXO Plan 1 (50GB) + SPO Plan 1
@{
    Tag = 'E3_TO_E1'; Category = 'E3 to E1 Review'; Tier = 2; Confidence = 'Medium'; Priority = 255
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        if ($ctx.IsAdmin -and -not $ctx.IsLowPrivAdmin) { return $null }

        # Only E3 suites (not E5)
        $e3Suites = @('SPE_E3','MICROSOFT365_E3','ENTERPRISEPACK')
        $userE3 = $ctx.SkuList | Where-Object { $_ -in $e3Suites } | Select-Object -First 1
        if (-not $userE3) { return $null }

        # Must use web/mobile only (no desktop apps)
        if ($ctx.UsesDesktop) { return $null }

        # Mailbox must be under 50 GB (E1 limit)
        if ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -ge 50000) { return $null }

        # No active archive (E1 has limited archive)
        if ($ctx.ArchiveStatus -eq 'Active') { return $null }

        # Suppress if already flagged for frontline, Tier 1, or arbitrage
        if ($priorResults.ContainsKey('FRONTLINE') -or $priorResults.ContainsKey('FRONTLINE_RESCUE') -or
            $priorResults.ContainsKey('FRONTLINE_BLOCKED') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('NEVER_SIGNED_IN') -or
            $priorResults.ContainsKey('E3_TO_E1')) { return $null }

        $e3Price = Get-SkuMonthlyPrice $userE3
        $e1Price = Get-SkuMonthlyPrice 'STANDARDPACK'
        $delta = $e3Price - $e1Price
        $annualSave = [math]::Round($delta * 12, 2)
        $e3Name = Resolve-SkuFriendlyName $userE3

        if ($annualSave -le 0) { return $null }

        $mbxNote = if ($null -ne $ctx.MailboxSizeMB) { ", mailbox is $($ctx.MailboxSizeMB.ToString('N0')) MB (under 50 GB E1 limit)" } else { "" }
        $rec = [Recommendation]::new()
        $rec.Text = "E3 TO E1 REVIEW - holds $e3Name ($([char]0x20AC)$($e3Price.ToString('N2'))/mo) but uses only web/mobile apps (no desktop)$mbxNote, and no archive is in use. Office 365 E1 provides web/mobile access, Exchange Plan 1 (50 GB), and SharePoint Plan 1 at a lower cost. Review whether desktop app access and Plan 2 features are needed for this user. Potential annual savings: $([char]0x20AC)$($annualSave.ToString('N2'))"
        $rec.Savings = $annualSave; $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
