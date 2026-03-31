# 125-GuestReview.ps1 - Guest user with paid license
# Enhanced: checks CA/MDO coverage, calculates cheaper alternative stack,
# and shows potential savings from downgrading to minimum required licenses.
# Guest users rarely have mailboxes — the main dependency is CA/MDO policy scope.
@{
    Tag = 'GUEST_REVIEW'; Category = 'Guest Account Review'; Tier = 1; Confidence = 'High'; Priority = 125
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsGuest) { return $null }
        if (-not $ctx.IsLicensed) { return $null }

        $b2bGuestsCovered = if ($tenant -and $tenant.ContainsKey('B2bGuestsCovered')) { $tenant.B2bGuestsCovered } else { $false }

        # Free SKU path - no financial waste
        if ($ctx.AnnualCost -le 0) {
            $rec = [Recommendation]::new()
            $rec.Text = "GUEST USER with free SKU ($($ctx.LicenseFriendly)) - no financial waste but review whether the license assignment is intentional."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 1
            return $rec
        }

        $E = [char]0x20AC
        $hasCA = ($ctx.MatchedScopedCaPolicy -or ($ctx.CaPolicies -and $ctx.CaPolicies -ne ''))
        $hasMDO = $ctx.MdoCoverageNonBuiltIn
        $hasMailbox = ($ctx.MailboxType -and $ctx.MailboxType -ne '' -and $ctx.MailboxType -ne 'None')

        # Build context notes
        $notes = [System.Collections.Generic.List[string]]::new()
        if ($hasCA) {
            $caCount = @($ctx.CaPolicies -split ';' | Where-Object { $_.Trim() }).Count
            if ($b2bGuestsCovered) {
                [void]$notes.Add("targeted by $caCount CA policy/policies (Entra P1 coverage provided by tenant B2B guest entitlement)")
            } else {
                [void]$notes.Add("targeted by $caCount Conditional Access policy/policies (requires Entra ID P1)")
            }
        }
        if ($hasMDO) { [void]$notes.Add("covered by Defender for Office 365 policies (requires MDO P1)") }
        if ($hasMailbox) {
            $mbSize = if ($ctx.MailboxSizeMB -gt 0) { " ($($ctx.MailboxSizeMB) MB)" } else { "" }
            [void]$notes.Add("has a $($ctx.MailboxType) mailbox$mbSize")
        }
        if ($ctx.HasAnyActivity) { [void]$notes.Add("shows recent M365 workload activity") }
        $contextStr = if ($notes.Count -gt 0) { " Note: this guest $($notes -join '; '). " } else { " " }

        $rec = [Recommendation]::new()

        if ($hasCA -or $hasMDO -or $hasMailbox) {
            # Guest has dependencies — calculate cheaper alternative stack
            [decimal]$altMonthly = 0
            $altParts = [System.Collections.Generic.List[string]]::new()

            if ($hasCA -and -not $b2bGuestsCovered) {
                $p1Price = Get-SkuMonthlyPrice "AAD_PREMIUM"
                $altMonthly += $p1Price
                [void]$altParts.Add("Entra ID P1 ($E$($p1Price.ToString('N2'))/mo)")
            }
            if ($hasMDO) {
                $mdoPrice = Get-SkuMonthlyPrice "ATP_ENTERPRISE"
                $altMonthly += $mdoPrice
                [void]$altParts.Add("MDO P1 ($E$($mdoPrice.ToString('N2'))/mo)")
            }
            if ($hasMailbox) {
                $exoPrice = Get-SkuMonthlyPrice "EXCHANGESTANDARD"
                $altMonthly += $exoPrice
                [void]$altParts.Add("Exchange Online Plan 1 ($E$($exoPrice.ToString('N2'))/mo)")
            }

            $altAnnual = [math]::Round($altMonthly * 12, 2)
            $currentMonthly = [math]::Round($ctx.AnnualCost / 12, 2)
            $savings = [math]::Round($ctx.AnnualCost - $altAnnual, 2)

            if ($savings -gt 0 -and $altParts.Count -gt 0) {
                $altStack = $altParts -join ' + '
                $rec.Text = "GUEST ACCOUNT REVIEW - External/guest user holding a paid license ($($ctx.LicenseFriendly), $E$($currentMonthly.ToString('N2'))/mo, $E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                    "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                    "To maintain policy compliance at lower cost, consider replacing with: $altStack = $E$($altMonthly.ToString('N2'))/mo ($E$($altAnnual.ToString('N2'))/yr). " +
                    "Potential savings: $E$($savings.ToString('N2'))/yr. " +
                    "Caveat: verify the guest does not actively use Power Platform services (Power Apps, Power Automate) -- these are not visible in usage reports and may require the current license."
                $rec.Savings = $savings
                $rec.Confidence = 'Review'
            } else {
                # Alternative stack is not cheaper (unlikely but handle gracefully)
                $rec.Text = "GUEST ACCOUNT REVIEW - External/guest user holding a paid license ($($ctx.LicenseFriendly), $E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                    "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                    "Review whether the current license is the most cost-effective option for the required policy coverage."
                $rec.Savings = 0
                $rec.Confidence = 'Review'
            }
        } else {
            # No dependencies — full removal candidate
            $rec.Text = "GUEST ACCOUNT REVIEW - External/guest user holding a paid license ($($ctx.LicenseFriendly), $E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                "No mailbox, Conditional Access, or Defender for Office 365 dependencies detected. Consider removing the license to reclaim the full cost. " +
                "Caveat: verify the guest does not actively use Power Platform services (Power Apps, Power Automate) -- these are not visible in usage reports and require a license."
            $rec.Savings = $ctx.AnnualCost
            $rec.Confidence = 'High'
        }
        $rec.Tier = 1
        return $rec
    }
}
