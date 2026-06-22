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

        # Suppress if already flagged for frontline, Tier 1, or arbitrage.
        # E3_TO_BP: 190-Arbitrage's E3->Business Premium path includes TeamsUsesDesktop in
        # its desktop test while this scenario checks only UsesDesktop -- without this
        # suppression a Teams-desktop-only user would get contradictory downgrade targets
        # (BP from 190 AND E1 from here). DORMANT_ADMIN/AUTOMATION_ACCOUNT: 040 emits these
        # sub-tags INSTEAD of DORMANT, so checking DORMANT alone misses them (265 already
        # lists both).
        # SUITE_INVERSION / E5_CONSOLIDATION (085, Priority 85, runs first): that scenario
        # recommends UPGRADING this E3 + paid add-ons to E5 -- a downgrade-to-E1 rec on the
        # same user is the opposite advice. Defer to the authoritative E5 path.
        if ($priorResults.ContainsKey('FRONTLINE') -or $priorResults.ContainsKey('FRONTLINE_RESCUE') -or
            $priorResults.ContainsKey('FRONTLINE_BLOCKED') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or
            $priorResults.ContainsKey('SUITE_INVERSION') -or $priorResults.ContainsKey('E5_CONSOLIDATION') -or
            $priorResults.ContainsKey('E3_TO_BP') -or
            $priorResults.ContainsKey('E3_TO_E1')) { return $null }

        $e3Price = Get-SkuMonthlyPrice $userE3
        $e1Price = Get-SkuMonthlyPrice 'STANDARDPACK'
        $delta = $e3Price - $e1Price
        $annualSave = [math]::Round($delta * 12, 2)
        $e3Name = Resolve-SkuFriendlyName $userE3

        if ($annualSave -le 0) { return $null }

        $mbxNote = if ($null -ne $ctx.MailboxSizeMB) {
            $mbD = if ($ctx.MailboxSizeMB -ge 1024) { "$([math]::Round($ctx.MailboxSizeMB / 1024, 1)) GB" } else { "$([math]::Round($ctx.MailboxSizeMB, 0)) MB" }
            ", mailbox is $mbD (under 50 GB E1 limit)"
        } else { "" }

        # Activity volume context
        $e1ActParts = [System.Collections.Generic.List[string]]::new()
        if ($ctx.EmailTotal -gt 0) { [void]$e1ActParts.Add("$($ctx.EmailTotal) emails") }
        if ($ctx.TeamsTotal -gt 0) { [void]$e1ActParts.Add("$($ctx.TeamsTotal) Teams actions") }
        if ($ctx.SPTotal -gt 0) { [void]$e1ActParts.Add("$($ctx.SPTotal) SharePoint actions") }
        $e1ActNote = if ($e1ActParts.Count -gt 0) { " Activity: $($e1ActParts -join ', ')." } else { "" }

        $rec = [Recommendation]::new()
        $rec.Text = "Holds $e3Name ($([char]0x20AC)$($e3Price.ToString('N2'))/mo) but uses only web/mobile apps (no desktop)$mbxNote, and no archive is in use.$e1ActNote Office 365 E1 provides web/mobile access, Exchange Plan 1 (50 GB), and SharePoint Plan 1 at a lower cost. Desktop app access and Plan 2 features may not be needed for this user. Potential annual savings: $([char]0x20AC)$($annualSave.ToString('N2'))"
        $rec.Savings = $annualSave; $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
