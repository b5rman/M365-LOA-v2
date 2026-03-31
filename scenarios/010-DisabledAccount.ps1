# 010-DisabledAccount.ps1 - Disabled/blocked account still licensed
# Source: M365-LOA.ps1 lines 4355-4392 (#10b)
# Detects: disabled accounts with active licenses, litigation hold scenarios,
#          disabled shared mailboxes with MDO coverage.

@{
    Tag        = 'DISABLED_ACCOUNT'
    Category   = 'Disabled Account'
    Tier       = 1
    Confidence = 'High'
    Priority   = 10
    DependsOn  = @()
    Evaluate   = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if ($ctx.IsAccountEnabled) { return $null }
        if (-not $ctx.IsLicensed) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $licenseFriendlyStr = $ctx.LicenseFriendly
        $userAnnualCost     = $ctx.AnnualCost
        $userMonthlyCost    = $ctx.MonthlyCost

        # Litigation hold scenarios
        if ($ctx.IsLitigationHold) {
            if ($ctx.IsSharedMailbox) {
                # Shared mailboxes on hold REQUIRE a license (cannot be unlicensed or deleted)
                $rec = [Recommendation]::new()
                $rec.Tag        = 'SHARED_MAILBOX_HOLD'
                $rec.Text       = "SHARED MAILBOX HOLD - shared mailbox is on litigation hold and requires an active Exchange Online Plan 2 (or Plan 1 + Archive add-on) license to maintain the hold. Shared mailboxes on hold cannot be unlicensed or deleted -- doing so may result in data loss. Annual cost: $([char]0x20AC)$($userAnnualCost.ToString('N2'))"
                $rec.Confidence = 'High'
                $rec.Tier       = 3
                $rec.Savings    = 0
                $results.Add($rec)
            } else {
                $expensiveHoldSkus = @("SPE_E5","SPE_E3","ENTERPRISEPACK","ENTERPRISEPREMIUM","SPE_F1","DESKLESSPACK","M365_F1","SPB")
                $hasExpensiveHoldSku = @($ctx.SkuList | Where-Object { $_ -in $expensiveHoldSkus }).Count -gt 0
                $rec = [Recommendation]::new()
                $rec.Tag  = 'INACTIVE_HOLD'
                $rec.Tier = 1
                if ($hasExpensiveHoldSku) {
                    $rec.Text = "INACTIVE HOLD WITH LICENSE - account is disabled but retains $licenseFriendlyStr ($([char]0x20AC)$($userMonthlyCost.ToString('N2'))/mo) because it is on litigation hold. Do not simply remove the license -- removing a license triggers a 30-day grace period after which data is permanently deleted. Instead, consider deleting the user account entirely. When a hold is active and the organization has a qualifying Enterprise subscription, deleting the account converts it into a free Inactive Mailbox that retains all content for eDiscovery. Annual savings: $([char]0x20AC)$($userAnnualCost.ToString('N2'))"
                } else {
                    $rec.Text = "INACTIVE HOLD - account is disabled and on litigation hold. Do not simply remove the license -- removing a license triggers a 30-day grace period after which data is permanently deleted. Instead, consider deleting the user account entirely. When a hold is active and the organization has a qualifying Enterprise subscription, deleting the account converts it into a free Inactive Mailbox that retains all content for eDiscovery. Annual savings: $([char]0x20AC)$($userAnnualCost.ToString('N2'))"
                }
                $rec.Savings    = $userAnnualCost
                $rec.Confidence = 'High'
                $results.Add($rec)
            }
            return $results.ToArray()
        }

        # EXO not connected - can't verify hold status
        $exoConnected = if ($tenant -and $tenant.ContainsKey('ExoConnected')) { $tenant.ExoConnected } else { $true }
        if (-not $exoConnected) {
            $rec = [Recommendation]::new()
            $rec.Tag        = 'DISABLED_ACCOUNT_REVIEW'
            $rec.Text       = "DISABLED ACCOUNT REVIEW ($licenseFriendlyStr) - sign-in is blocked. Cannot check litigation hold status (EXO not connected). Review whether active holds exist before removing the license to avoid data loss. Annual cost: $([char]0x20AC)$($userAnnualCost.ToString('N2'))"
            $rec.Confidence = 'Review'
            $rec.Tier       = 1
            $rec.Savings    = $userAnnualCost
            $results.Add($rec)
            return $results.ToArray()
        }

        # Disabled shared mailbox with MDO coverage
        if ($ctx.IsSharedMailbox -and $ctx.MdoCoverageNonBuiltIn -and -not $ctx.Capabilities.DefenderForO365 -and $ctx.MdoSharedDomainOk) {
            $mdoP1Cost = Get-SkuMonthlyPrice "ATP_ENTERPRISE"
            $mdoP1Annual = [math]::Round($mdoP1Cost * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag        = 'DISABLED_SHARED_MAILBOX'
            $mdoCount = @($ctx.MdoPolicyCoverage -split ';' | Where-Object { $_ }).Count
            $rec.Text       = "DISABLED SHARED MAILBOX ($licenseFriendlyStr) - account is disabled and converted to a shared mailbox, but is protected by $mdoCount Defender for Office 365 $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' }). A license is needed to maintain this protection. Consider replacing with a standalone Defender for Office 365 P1 add-on ($([char]0x20AC)$($mdoP1Cost.ToString('N2'))/mo, $([char]0x20AC)$($mdoP1Annual.ToString('N2'))/yr). Current annual cost: $([char]0x20AC)$($userAnnualCost.ToString('N2'))$($ctx.MdoUpnNote)"
            $rec.Savings    = [math]::Max(0, $userAnnualCost - $mdoP1Annual)
            $rec.Confidence = 'High'
            $rec.Tier       = 1
            $results.Add($rec)
            return $results.ToArray()
        }

        # Disabled shared mailbox without MDO concern
        if ($ctx.IsSharedMailbox -and ($userAnnualCost -gt 0 -or $ctx.HasUnknownSku)) {
            $rec = [Recommendation]::new()
            $rec.Tag        = 'DISABLED_SHARED_MAILBOX'
            $rec.Text       = "DISABLED SHARED MAILBOX ($licenseFriendlyStr) - account is disabled and converted to a shared mailbox. Shared mailboxes typically do not require a user license (under 50 GB). If the mailbox is still actively delegated, consider removing the paid license. Annual cost: $([char]0x20AC)$($userAnnualCost.ToString('N2'))"
            $rec.Savings    = $userAnnualCost
            $rec.Confidence = 'High'
            $rec.Tier       = 1
            $results.Add($rec)
            return $results.ToArray()
        }

        # Standard disabled account with paid license
        if ($userAnnualCost -gt 0 -or $ctx.HasUnknownSku) {
            # Build compliance dependency note
            # CA policies are irrelevant for disabled accounts (sign-in is blocked, CA can't enforce)
            # MDO policies protect the mailbox regardless of sign-in state (inbound email still flows)
            $compWarning = ""
            $compParts = [System.Collections.Generic.List[string]]::new()
            if ($ctx.CaPolicies) {
                $caCount = @($ctx.CaPolicies -split ';' | Where-Object { $_.Trim() }).Count
                [void]$compParts.Add("targeted by $caCount Conditional Access $(if ($caCount -eq 1) { 'policy' } else { 'policies' }) (CA cannot enforce while sign-in is blocked -- consider excluding this account from CA scope)")
            }
            if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoPolicyCoverage -and $ctx.MailboxType) {
                $mdoCount = @($ctx.MdoPolicyCoverage -split ';' | Where-Object { $_ -and $_ -ne 'BuiltInProtection' }).Count
                if ($mdoCount -gt 0) {
                    [void]$compParts.Add("mailbox covered by $mdoCount MDO $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' }) (requires MDO P1 -- inbound email protection continues regardless of sign-in state)")
                }
            }
            if ($compParts.Count -gt 0) {
                $compWarning = " Note: this account is $($compParts -join '; and '). Review policy scope before removing the license."
            }

            $rec = [Recommendation]::new()
            $rec.Tag        = 'DISABLED_ACCOUNT'
            $rec.Text       = "DISABLED ACCOUNT still licensed ($licenseFriendlyStr) - account sign-in is blocked, no litigation hold detected. Review whether the license can be removed to reduce costs. Annual cost: $([char]0x20AC)$($userAnnualCost.ToString('N2'))$compWarning"
            $rec.Savings    = $userAnnualCost
            $rec.Confidence = 'High'
            $rec.Tier       = 1
            $results.Add($rec)
        } else {
            # Free SKU only
            $rec = [Recommendation]::new()
            $rec.Tag        = 'DISABLED_ACCOUNT'
            $rec.Text       = "DISABLED ACCOUNT with free SKU ($licenseFriendlyStr) - sign-in is blocked. No financial waste but consider removing it for account hygiene."
            $rec.Savings    = 0
            $rec.Confidence = 'High'
            $rec.Tier       = 1
            $results.Add($rec)
        }

        return $results.ToArray()
    }
}
