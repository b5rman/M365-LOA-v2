# 025-NonHumanPremium.ps1 - Shared mailbox / room with premium user suite
# Source: M365-LOA.ps1 lines 4433-4456
# Detects: non-human accounts (shared mailbox, room, equipment) holding E3/E5/Business Premium
# that could be downgraded to Exchange Online Plan 2.
@{
    Tag = 'NON_HUMAN_PREMIUM'; Category = 'Non-Human Account Review'; Tier = 2; Confidence = 'High'; Priority = 25
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        # Only for shared mailboxes and room/equipment
        if (-not $ctx.IsSharedMailbox -and -not $ctx.IsRoomOrEquipment) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.AnnualCost -le 0) { return $null }

        # Skip if shared mailbox was already handled by 020-SharedMailbox / 010-DisabledAccount:
        # full removal recommended (SHARED_MAILBOX / DISABLED_SHARED_MAILBOX), the license must
        # be RETAINED for a litigation hold (SHARED_MAILBOX_HOLD), or retained for another
        # reason -- over 50 GB / active archive / unknown size (SHARED_MAILBOX_RETAIN, DR-016/
        # D3) -- a downgrade rec with savings would contradict any of these.
        if ($priorResults.ContainsKey('SHARED_MAILBOX') -or
            $priorResults.ContainsKey('SHARED_MAILBOX_HOLD') -or
            $priorResults.ContainsKey('SHARED_MAILBOX_RETAIN') -or
            $priorResults.ContainsKey('DISABLED_SHARED_MAILBOX')) { return $null }

        $premiumSuites = @(
            "SPE_E3","SPE_E5","MICROSOFT365_E3","Microsoft_365_E3_Extra_Features",
            "ENTERPRISEPACK","ENTERPRISEPREMIUM","ENTERPRISEPREMIUM_NOPSTNCONF",
            "SPB","O365_BUSINESS_PREMIUM","MICROSOFT365_E5",
            "MICROSOFT_365_E5_(NO_TEAMS)","SPE_E3_RPA1"
        )
        $hasPremiumSuite = @($ctx.SkuList | Where-Object { $_ -in $premiumSuites }).Count -gt 0
        if (-not $hasPremiumSuite) { return $null }

        $premiumNames = ($ctx.SkuList | Where-Object { $_ -in $premiumSuites } |
            ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
        $nhType = if ($ctx.IsSharedMailbox) { "Shared Mailbox" } else { $ctx.MailboxType }
        $exo2Price = Get-SkuMonthlyPrice "EXCHANGEENTERPRISE"

        # RC6 ord 12: MonthlyCost/AnnualCost are WHOLE-ACCOUNT aggregates (every held SKU),
        # so the savings figure below assumes ALL priced SKUs are replaced by the single EXO
        # P2 license -- not just the matched premium suite named in the sentence. This
        # whole-account semantics is load-bearing (026-NonHumanAddon defers to 025 on this
        # exact premise), so Savings itself must NOT be narrowed to a suite-only delta;
        # disclose the assumption in the text instead when other priced SKUs are present.
        $otherPricedSkus = @($ctx.SkuList | Where-Object { $_ -notin $premiumSuites -and (Get-SkuMonthlyPrice $_) -gt 0 })
        $otherSkuNote = if ($otherPricedSkus.Count -gt 0) {
            $otherNames = ($otherPricedSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
            " This figure assumes the account's other priced license(s) ($otherNames) are also removed, not just the premium suite."
        } else { "" }

        $rec = [Recommendation]::new()
        if ($exo2Price -le 0) {
            # Get-SkuMonthlyPrice returns 0.00 for a SKU missing from M365SkuPricing.csv --
            # without this guard, the savings calc below would treat the target as free and
            # inflate savings to the full annual cost (matches 160-RoomEquipment's pattern).
            $rec.Text = "$nhType is holding a premium user suite ($premiumNames). Non-human accounts typically do not require productivity suites. If a license is needed (>50 GB or archive), consider switching to Exchange Online Plan 2 instead (no pricing data available for EXCHANGEENTERPRISE -- verify cost before acting). Current annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))/yr"
            $rec.Savings = 0
            $rec.Confidence = 'Review'
        } else {
            $nhSavingsAnnual = [math]::Round(($ctx.MonthlyCost - $exo2Price) * 12, 2)
            if ($nhSavingsAnnual -gt 0) {
                $rec.Text = "$nhType is holding a premium user suite ($premiumNames). Non-human accounts typically do not require productivity suites. If a license is needed (>50 GB or archive), consider switching to Exchange Online Plan 2 ($([char]0x20AC)$($exo2Price.ToString('N2'))/mo) instead. Potential savings: $([char]0x20AC)$($nhSavingsAnnual.ToString('N2'))/yr$otherSkuNote"
                $rec.Savings = $nhSavingsAnnual
            } else {
                $rec.Text = "$nhType is holding a premium user suite ($premiumNames). Non-human accounts typically do not require productivity suites. If a license is needed (>50 GB or archive), consider switching to Exchange Online Plan 2 ($([char]0x20AC)$($exo2Price.ToString('N2'))/mo) instead. Current annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))/yr"
                $rec.Savings = 0
            }
            $rec.Confidence = 'High'
        }
        $rec.Tier = 2
        return $rec
    }
}
