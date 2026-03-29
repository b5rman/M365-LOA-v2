# 020-SharedMailbox.ps1 - Shared mailbox licensing
# Source: M365-LOA.ps1 lines 4394-4431
# Detects: shared mailboxes that may not need a paid license.
# Sub-cases: litigation hold, over 50 GB, MDO coverage, active archive, safe removal.

@{
    Tag        = 'SHARED_MAILBOX'
    Category   = 'Shared Mailbox'
    Tier       = 2
    Confidence = 'High'
    Priority   = 20
    DependsOn  = @()
    Evaluate   = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if (-not $ctx.IsSharedMailbox) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }  # Disabled shared handled by 010-DisabledAccount
        if (-not $ctx.IsLicensed) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $mbSizeMB = $ctx.MailboxSizeMB
        $mbDisplay = if ($null -ne $mbSizeMB) { "${mbSizeMB} MB" } else { "unknown" }
        $userAnnualCost = $ctx.AnnualCost

        # Litigation hold on shared mailbox - license MUST be retained
        # Unlike user mailboxes, shared mailboxes on hold do NOT auto-convert to free Inactive Mailboxes
        if ($ctx.IsLitigationHold) {
            $rec = [Recommendation]::new()
            $rec.Tag        = 'SHARED_MAILBOX_HOLD'
            $rec.Text       = "SHARED MAILBOX HOLD ($mbDisplay) - mailbox is on litigation hold and requires an active license to maintain the hold. Unlike user mailboxes, shared mailboxes on hold do not auto-convert to free Inactive Mailboxes when unlicensed. Review whether an Exchange Online Plan 2 (or Plan 1 + Archive add-on) license should remain assigned to maintain the hold. Annual cost: $([char]0x20AC)$($userAnnualCost.ToString('N2'))"
            $rec.Savings    = 0
            $rec.Confidence = 'High'
            $rec.Tier       = 2
            $results.Add($rec)
            return $results.ToArray()
        }

        # Mailbox size unknown
        if ($null -eq $mbSizeMB) {
            $rec = [Recommendation]::new()
            $rec.Tag        = 'SHARED_MAILBOX'
            $rec.Text       = "SHARED MAILBOX REVIEW - mailbox size unknown (usage report missing). Review whether the mailbox is under 50 GB and not on hold before removing the license. Annual cost: $([char]0x20AC)$($userAnnualCost.ToString('N2'))"
            $rec.Confidence = 'Review'
            $rec.Tier       = 2
            $results.Add($rec)
            return $results.ToArray()
        }

        # Over 50 GB - needs Plan 2
        if ($mbSizeMB -ge 51200) {
            $rec = [Recommendation]::new()
            $rec.Tag        = 'SHARED_MAILBOX'
            $rec.Text       = "SHARED MAILBOX over 50 GB ($mbDisplay) - requires Exchange Online Plan 2 (100 GB + auto-expanding archive), or an E3/E5 suite. Exchange Plan 1 and Business Basic/Standard cap at 50 GB."
            $rec.Savings    = 0
            $rec.Confidence = 'High'
            $rec.Tier       = 2
            $results.Add($rec)
            return $results.ToArray()
        }

        # MDO coverage - needs license for protection
        $hasDefenderForO365 = ($ctx.EffectiveSkuSet.Contains("ATP_ENTERPRISE") -or $ctx.EffectiveSkuSet.Contains("THREAT_INTELLIGENCE") -or
                               $ctx.EffectiveSkuSet.Contains("MDO_P1_FLW") -or $ctx.EffectiveSkuSet.Contains("MDO_P2_FLW"))
        if ($ctx.MdoCoverageNonBuiltIn -and -not $hasDefenderForO365 -and $ctx.MdoSharedDomainOk) {
            $mdoP1Cost = Get-SkuMonthlyPrice "ATP_ENTERPRISE"
            $mdoP1Annual = [math]::Round($mdoP1Cost * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag        = 'SHARED_MAILBOX'
            $mdoCount = @($ctx.MdoPolicyCoverage -split ';' | Where-Object { $_ }).Count
            $rec.Text       = "SHARED MAILBOX ($mbDisplay) - under 50 GB limit but protected by $mdoCount Defender for Office 365 $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' }). A license is needed to maintain this protection. Consider replacing with a standalone Defender for Office 365 P1 add-on ($([char]0x20AC)$($mdoP1Cost.ToString('N2'))/mo, $([char]0x20AC)$($mdoP1Annual.ToString('N2'))/yr). Current annual cost: $([char]0x20AC)$($userAnnualCost.ToString('N2'))$($ctx.MdoUpnNote)"
            $rec.Savings    = [math]::Max(0, $userAnnualCost - $mdoP1Annual)
            $rec.Confidence = 'High'
            $rec.Tier       = 2
            $results.Add($rec)
            return $results.ToArray()
        }

        # Active archive - removing license disables it
        if ($ctx.ArchiveStatus -eq 'Active') {
            $exo2Price = Get-SkuMonthlyPrice "EXCHANGEENTERPRISE"
            $eoaPrice  = Get-SkuMonthlyPrice "EXCHANGE_ARCHIVE"
            $rec = [Recommendation]::new()
            $rec.Tag        = 'SHARED_MAILBOX'
            $rec.Text       = "SHARED MAILBOX ($mbDisplay) - under 50 GB but has an active in-place archive. Removing the license will disable the archive. To maintain archive access, consider an Exchange Online Plan 2 ($([char]0x20AC)$($exo2Price.ToString('N2'))/mo) or Exchange Online Plan 1 + Archiving add-on ($([char]0x20AC)$($eoaPrice.ToString('N2'))/mo). Current annual cost: $([char]0x20AC)$($userAnnualCost.ToString('N2'))"
            $rec.Savings    = 0
            $rec.Confidence = 'High'
            $rec.Tier       = 2
            $results.Add($rec)
            return $results.ToArray()
        }

        # Safe to remove license
        $mdoCoverageChecked = if ($tenant -and $tenant.ContainsKey('MdoCoverageChecked')) { $tenant.MdoCoverageChecked } else { $true }
        $mdoWarning = if (-not $mdoCoverageChecked) {
            " Note: MDO policy scope was not evaluated - verify this mailbox is not covered by Defender policies before removing license."
        } else { "" }
        $archiveWarning = if (-not $ctx.ArchiveStatus) {
            " NOTE: Archive status could not be verified - confirm no in-place archive exists before making license changes."
        } else { "" }

        $rec = [Recommendation]::new()
        $rec.Tag        = 'SHARED_MAILBOX'
        $rec.Text       = "SHARED MAILBOX ($mbDisplay) - typically does not require a user license under 50 GB. A paid license is generally not needed for shared mailboxes within the 50 GB limit. Annual cost: $([char]0x20AC)$($userAnnualCost.ToString('N2'))$mdoWarning$archiveWarning"
        $rec.Savings    = $userAnnualCost
        $rec.Confidence = 'High'
        $rec.Tier       = 1
        $results.Add($rec)
        return $results.ToArray()
    }
}
