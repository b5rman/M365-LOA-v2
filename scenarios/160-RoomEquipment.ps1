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
            $rec.Text = "$($ctx.MailboxType) -- no user license assigned. Booking-only resource mailboxes require no license; a Teams Rooms Basic/Pro license is needed only when a Teams Rooms device signs in with this account."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            return $rec
        }

        # Check for mixed room + non-room SKUs
        $roomSkuPatterns = @("MEETING_ROOM","MTR_PREM","MCOCAP","Microsoft_Teams_Rooms")
        # Calling-plan / Teams Phone add-ons are explicitly permitted alongside Teams Rooms
        # Basic/Pro for PSTN calling (learn.microsoft.com/microsoftteams/rooms/rooms-licensing)
        # -- treat them as room-permitted, not as a removable non-room SKU.
        $callingPlanSkus = if ($tenant -and $tenant.SkuData -and $tenant.SkuData.CallingPlanSkus) { $tenant.SkuData.CallingPlanSkus } else { $null }
        $teamsPhoneSkus  = if ($tenant -and $tenant.SkuData -and $tenant.SkuData.TeamsPhoneSkus)  { $tenant.SkuData.TeamsPhoneSkus }  else { $null }
        $isRoomPermittedSku = {
            param($sku)
            if (@($roomSkuPatterns | Where-Object { $sku -match $_ }).Count -gt 0) { return $true }
            if ($callingPlanSkus -and $callingPlanSkus.Contains($sku)) { return $true }
            if ($teamsPhoneSkus -and $teamsPhoneSkus.Contains($sku)) { return $true }
            return $false
        }
        $userRoomSkus    = @($ctx.SkuList | Where-Object { & $isRoomPermittedSku $_ })
        # No price filter on detection: a non-room SKU missing from the pricing CSV is still
        # a licensing concern on a resource account. Price only gates the savings figure.
        # Exchange Online Plan 2 is legitimately required once the mailbox exceeds the 50 GB
        # Plan 1 ceiling (learn.microsoft.com Exchange Online limits, resource-mailbox footnote)
        # -- unknown size is treated the same as over-limit (mirrors 020-SharedMailbox.ps1's
        # unknown-size branch) so a missing usage row never causes a false "remove Plan 2" rec.
        $exoPlan2Skus  = @("EXCHANGEENTERPRISE","EXCHANGE_S_ENTERPRISE")
        $mbSizeMB      = $ctx.MailboxSizeMB
        $mailboxOver50GbOrUnknown = ($null -eq $mbSizeMB) -or ($mbSizeMB -ge 51200)
        $isRoomOrSizeJustifiedSku = {
            param($sku)
            if (& $isRoomPermittedSku $sku) { return $true }
            if ($mailboxOver50GbOrUnknown -and $exoPlan2Skus -contains $sku) { return $true }
            return $false
        }
        # 026-NonHumanAddon (Priority 26, runs first) already claims interactive add-ons
        # (Copilot/Visio/Power BI/Project) on resource accounts and carries Metadata.FlaggedSkus.
        # Those SKUs are non-room, so without this exclusion 160's cost sum below would book the
        # same add-on euros a second time on a room that has NO premium suite (025 absent, so its
        # NON_HUMAN_PREMIUM defer above does not suppress 160). Only remove the flagged add-on
        # from the sum -- 160 must still flag any other non-room SKU on the account.
        #
        # BF-098: 070-DuplicateDetection joins that list. 070 has no room/shared gate at all --
        # its only account-shape guard is Test-DisabledForRemoval, which is false for rooms
        # because 010:21 early-returns on IsRoomOrEquipment before emitting anything -- so it
        # DOES fire on resource accounts, stamps Metadata.FlaggedSkus (070:193) and books the
        # flagged SKU's full cost. Without this term the same euros were booked twice, both
        # Tier 2, summed at OutputWriter.psm1:89 (measured: +100 pct of that SKU).
        #
        # PRESENCE-BASED ON PURPOSE, not savings-aware -- class (c) by the opposite argument to
        # the always-zero tags elsewhere in this batch: BOTH 070 branches always book money by
        # construction (070:70 filters price <= 0, so dupAnnualWaste > 0 is guaranteed), which
        # makes a `Savings -gt 0` filter here a guard that can never change the outcome.
        #
        # Design note (unchanged, established convention): $userNonRoomSkus feeds both the sum
        # AND $nonRoomFriendly, so an excluded SKU also leaves the named list, and a room whose
        # only non-room SKU is already claimed emits nothing at all -- pinned for the 026 case
        # at Scenarios.Tests.ps1:22576-22579.
        $userNonRoomSkus = @($ctx.SkuList | Where-Object {
            (-not (& $isRoomOrSizeJustifiedSku $_)) -and
            (-not (Test-SkuClaimedByPrior -PriorResults $priorResults `
                    -Tags @('NON_HUMAN_ADDON', 'DUPLICATE', 'DUPLICATE_REVIEW') -Sku $_))
        })

        if ($userNonRoomSkus.Count -gt 0 -and $userRoomSkus.Count -gt 0) {
            $nonRoomFriendly = ($userNonRoomSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
            [decimal]$nonRoomCost = 0; foreach ($nrs in $userNonRoomSkus) { $nonRoomCost += Get-SkuMonthlyPrice $nrs }
            $nonRoomAnnual = [math]::Round($nonRoomCost * 12, 2)
            $rec = [Recommendation]::new()
            if ($nonRoomAnnual -gt 0) {
                $rec.Text = "$($ctx.MailboxType) -- resource account has a Teams Rooms license but also carries $nonRoomFriendly. The non-room license(s) may be candidates for removal. Potential annual savings: $([char]0x20AC)$($nonRoomAnnual.ToString('N2'))"
                $rec.Savings = $nonRoomAnnual; $rec.Confidence = 'High'; $rec.Tier = 2
                # BF-098: name every licence whose euros this figure consumes, so a later
                # scenario proposing its own action on one of them can defer SKU-precisely.
                # INSIDE the savings-bearing branch only -- 085:266-272's explicit convention:
                # never stamp on a Savings=0 branch, because a claim with no money behind it
                # would delete another scenario's real finding. The same rule holds PER SKU
                # (cubic, PR #168): on a mixed priced + unpriced stack the figure carries only
                # the priced members, so only those are claimed -- an unpriced SKU stamped here
                # would read as claimed to a later SKU-precise defer and lose its own review.
                $rec.Metadata.FlaggedSkus = [string[]]@($userNonRoomSkus | Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 })
            } else {
                $rec.Text = "$($ctx.MailboxType) -- resource account has a Teams Rooms license but also carries $nonRoomFriendly. The non-room license(s) may be candidates for removal (no pricing data available for these SKUs -- verify cost before acting)."
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            }
            return $rec
        }

        if ($userNonRoomSkus.Count -gt 0) {
            # RC7 ordinal 58: this fallback previously contradicted branch 1's own correct
            # premise a few lines up (booking-only resource mailboxes require NO license at
            # all; a Teams Rooms license applies only when a Teams Rooms device signs in),
            # never named the held SKU(s), never priced them, and only offered a Rooms-license
            # swap -- steering a customer toward BUYING a Teams Rooms license for a room with
            # no Teams device at all. Mirrors branch 1's wording and presents both
            # removal-without-replacement and the Rooms-swap as options (both-options rule).
            $heldFriendly = ($userNonRoomSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
            $rec = [Recommendation]::new()
            # PR S2 (assessment-text plan, Task 2): the both-options clause was one
            # sentence the dashboards' splitter cannot break, so both routes rendered as a
            # single oversized bullet. Each route is now its own sentence (PR C2's 140/095
            # shape); both options stay visible per the both-options rule above.
            # Text-only -- Savings/Tier/Confidence unchanged.
            $rec.Text = "$($ctx.MailboxType) -- resource account holds $heldFriendly. Booking-only resource mailboxes require no license at all; a Teams Rooms Basic/Pro license is needed only when a Teams Rooms device signs in with this account. Option 1: remove the license entirely if this is a booking-only resource with no device. Option 2: replace it with Teams Rooms Basic/Pro if a Teams Rooms device is in use."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            return $rec
        }

        return $null
    }
}
