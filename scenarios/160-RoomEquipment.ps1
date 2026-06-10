# 160-RoomEquipment.ps1 - Room/Equipment mailbox licensing
# Source: M365-LOA.ps1 lines 4285-4353
@{
    Tag = 'ROOM_EQUIPMENT'; Category = 'Room/Equipment'; Tier = 2; Confidence = 'High'; Priority = 160
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsRoomOrEquipment) { return $null }
        if ($priorResults.ContainsKey('NON_HUMAN_PREMIUM')) { return $null }

        if (-not $ctx.IsLicensed) {
            $rec = [Recommendation]::new()
            $rec.Text = "$($ctx.MailboxType) - no user license assigned. Room/Equipment mailboxes typically require only a Teams Rooms license for booking or calling features."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            return $rec
        }

        # Check for mixed room + non-room SKUs
        $roomSkuPatterns = @("MEETING_ROOM","MTR_PREM","MCOCAP","Microsoft_Teams_Rooms")
        $userRoomSkus    = @($ctx.SkuList | Where-Object { $rn = $_; @($roomSkuPatterns | Where-Object { $rn -match $_ }).Count -gt 0 })
        # No price filter on detection: a non-room SKU missing from the pricing CSV is still
        # a licensing concern on a resource account. Price only gates the savings figure.
        $userNonRoomSkus = @($ctx.SkuList | Where-Object { $rn = $_; @($roomSkuPatterns | Where-Object { $rn -match $_ }).Count -eq 0 })

        if ($userNonRoomSkus.Count -gt 0 -and $userRoomSkus.Count -gt 0) {
            $nonRoomFriendly = ($userNonRoomSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
            [decimal]$nonRoomCost = 0; foreach ($nrs in $userNonRoomSkus) { $nonRoomCost += Get-SkuMonthlyPrice $nrs }
            $nonRoomAnnual = [math]::Round($nonRoomCost * 12, 2)
            $rec = [Recommendation]::new()
            if ($nonRoomAnnual -gt 0) {
                $rec.Text = "$($ctx.MailboxType) - resource account has a Teams Rooms license but also carries $nonRoomFriendly. The non-room license(s) may be candidates for removal. Potential annual savings: $([char]0x20AC)$($nonRoomAnnual.ToString('N2'))"
                $rec.Savings = $nonRoomAnnual; $rec.Confidence = 'High'; $rec.Tier = 2
            } else {
                $rec.Text = "$($ctx.MailboxType) - resource account has a Teams Rooms license but also carries $nonRoomFriendly. The non-room license(s) may be candidates for removal (no pricing data available for these SKUs -- verify cost before acting)."
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            }
            return $rec
        }

        if ($userNonRoomSkus.Count -gt 0) {
            $rec = [Recommendation]::new()
            $rec.Text = "$($ctx.MailboxType) - resource account holds a paid license. Room/Equipment mailboxes typically only need a Teams Rooms license -- consider whether a Teams Rooms license would be a better fit."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            return $rec
        }

        return $null
    }
}
