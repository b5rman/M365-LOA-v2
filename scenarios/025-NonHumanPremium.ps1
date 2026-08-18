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
        # BF-097 leg A: a booking-only room or equipment mailbox is sign-in-DISABLED by
        # design ("Room mailboxes don't have accounts associated by default" --
        # learn.microsoft.com/microsoftteams/rooms/create-resource-account; enabling one
        # takes an explicit New-Mailbox -Room -EnableRoomMailboxAccount $true), while a
        # Teams Rooms DEVICE account is enabled because the device signs in with it. This
        # gate therefore killed the whole scenario for the majority of the room population
        # it exists to assess, and nothing else covered them: 010 early-returns on
        # IsRoomOrEquipment, and 160 books Savings=0 for a room whose only SKUs are a
        # premium suite. Disabled SHARED mailboxes still exit here -- 010 owns those
        # (DISABLED_SHARED_MAILBOX), which is what this gate was written for.
        if (-not $ctx.IsAccountEnabled -and -not $ctx.IsRoomOrEquipment) { return $null }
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

        # Alias-resolved premium-suite membership (deep-review DR-009, decision D1): the
        # old hardcoded literal list drifted from M365SkuData.json and never resolved a
        # no-Teams/EEA/HUB alias spelling (e.g. Microsoft_365_E3_(no_Teams),
        # O365_w/o_Teams_Bundle_M5) without its own separate literal. Get-PremiumSuiteSet
        # -IncludeBusinessFamily adds SPB/O365_BUSINESS_PREMIUM to the returned set
        # (the JSON premiumSuites list itself stays Enterprise-only -- it also feeds
        # Get-TenantFamilyInfo's classification and must never gain a Business
        # partnumber), and Test-IsPremiumSuite resolves a held SKU through
        # SkuData.PlanCapabilityAliases before testing membership.
        #
        # SPE_E3_RPA1 ("Microsoft 365 E3 -- Unattended License") is a genuine
        # E3-equivalent suite for non-human/RPA accounts -- Exchange Online (Plan 2),
        # SharePoint (Plan 2), Microsoft Teams, Intune, and Microsoft Entra ID P1 are all
        # bundled (Microsoft Learn licensing-service-plan-reference, verified
        # 2026-07-19). It is deliberately absent from the JSON premiumSuites list (out of
        # scope for this fix's JSON edits), so it is added here as an explicit extra --
        # this scenario is exactly where a non-human unattended-license holder belongs.
        #
        # Microsoft_365_E3_Extra_Features was DROPPED from the old list during this fix:
        # Microsoft Learn shows it is an ADD-ON only (Avatars for Teams, Bing Chat
        # Enterprise, Clipchamp, Microsoft Loop, Universal Print, Windows Autopatch --
        # verified 2026-07-19), with no Exchange/mailbox service plan of its own and no
        # price row in M365SkuPricing.csv. It does not entitle anything a non-human
        # account's mailbox could be downgraded FROM, so treating it as a "premium
        # suite" trigger was never correct.
        $premiumSet = Get-PremiumSuiteSet -SkuData $tenant.SkuData -IncludeBusinessFamily
        [void]$premiumSet.Add('SPE_E3_RPA1')
        $matchedPremium = @($ctx.SkuList | Where-Object { Test-IsPremiumSuite -Sku $_ -Set $premiumSet -SkuData $tenant.SkuData })
        if ($matchedPremium.Count -eq 0) { return $null }

        # BF-097 leg B: a resource account that also holds a Teams Rooms SKU is a Teams
        # Rooms DEVICE, and 160-RoomEquipment (Priority 160) is the scenario that knows it
        # -- it keeps the Rooms licence and prices only the non-room SKUs. This scenario's
        # savings are a WHOLE-ACCOUNT aggregate (see the note below), so firing here books
        # the Rooms licence as recoverable too and its disclosure sentence tells the reader
        # the Rooms licence is assumed removed -- advice that would take the device offline
        # (Learn lists a licensed resource account as a Teams Rooms sign-in prerequisite)
        # on top of overstating the reclaim. Handing the seat over also un-blocks 160,
        # which returns $null whenever NON_HUMAN_PREMIUM fired.
        #
        # The pattern list is 160's own ($roomSkuPatterns, matched the same -match way):
        # a hand-off predicate must never be wider than the receiver's accept predicate.
        # For the same reason the hand-off is gated on IsRoomOrEquipment -- 160 returns
        # $null for a shared mailbox, so a shared mailbox holding a Teams-Shared-Devices
        # SKU (MCOCAP, which 105 can propose for exactly that population) must keep being
        # assessed here rather than falling into a gap between the two scenarios.
        $roomSkuPatterns025 = @("MEETING_ROOM","MTR_PREM","MCOCAP","Microsoft_Teams_Rooms")
        if ($ctx.IsRoomOrEquipment -and
            @($ctx.SkuList | Where-Object { $_sku = $_; @($roomSkuPatterns025 | Where-Object { $_sku -match $_ }).Count -gt 0 }).Count -gt 0) {
            return $null
        }

        $premiumNames = ($matchedPremium | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
        $nhType = if ($ctx.IsSharedMailbox) { "Shared Mailbox" } else { $ctx.MailboxType }
        $exo2Price = Get-SkuMonthlyPrice "EXCHANGEENTERPRISE"

        # BF-014 (code-review follow-up): 020-SharedMailbox only ever evaluates
        # IsSharedMailbox accounts, never rooms/equipment -- so a held room/equipment
        # mailbox has no upstream SHARED_MAILBOX_HOLD card to defer to via the
        # priorResults check above, and would otherwise reach the EXO Plan 2 downgrade
        # recommendation with no hold check of its own. Stays VISIBLE for that population
        # (Review/Savings=0, naming the hold) -- matching the "blocked cases stay
        # visible" convention 080/081/255 use elsewhere in this same fix batch, rather
        # than silently dropping the finding. A held SHARED mailbox still returns $null
        # here: 020 already renders its own SHARED_MAILBOX_HOLD card for that population
        # (via the priorResults defer above), so a second card here would be redundant,
        # not additive.
        if ($ctx.IsLitigationHold) {
            if (-not $ctx.IsRoomOrEquipment) { return $null }
            $rec = [Recommendation]::new()
            $rec.Text = "$nhType is holding a premium user suite ($premiumNames) and is on litigation hold. A downgrade to Exchange Online Plan 2 is not being recommended while the hold is active -- confirm the hold still applies, and that switching license SKUs mid-hold is safe for this mailbox, before considering any change."
            $rec.Savings = 0
            $rec.Confidence = 'Review'
            $rec.Tier = 2
            return $rec
        }

        # RC6 ord 12: MonthlyCost/AnnualCost are WHOLE-ACCOUNT aggregates (every held SKU),
        # so the savings figure below assumes ALL priced SKUs are replaced by the single EXO
        # P2 license -- not just the matched premium suite named in the sentence. This
        # whole-account semantics is load-bearing (026-NonHumanAddon defers to 025 on this
        # exact premise), so Savings itself must NOT be narrowed to a suite-only delta;
        # disclose the assumption in the text instead when other priced SKUs are present.
        $otherPricedSkus = @($ctx.SkuList | Where-Object { $_ -notin $matchedPremium -and (Get-SkuMonthlyPrice $_) -gt 0 })
        $otherSkuNote = if ($otherPricedSkus.Count -gt 0) {
            $otherNames = ($otherPricedSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
            " This figure assumes the account's other priced license(s) ($otherNames) are also removed, not just the premium suite."
        } else { "" }

        $rec = [Recommendation]::new()
        if ($exo2Price -le 0) {
            # Get-SkuMonthlyPrice returns 0.00 for a SKU missing from M365SkuPricing.csv --
            # without this guard, the savings calc below would treat the target as free and
            # inflate savings to the full annual cost (matches 160-RoomEquipment's pattern).
            $rec.Text = "$nhType is holding a premium user suite ($premiumNames). Non-human accounts typically do not require productivity suites. If a license is needed (>50 GB or archive), consider switching to Exchange Online Plan 2 instead (no pricing data available for EXCHANGEENTERPRISE -- verify cost before acting)."
            $rec.Savings = 0
            $rec.Confidence = 'Review'
        } else {
            $nhSavingsAnnual = [math]::Round(($ctx.MonthlyCost - $exo2Price) * 12, 2)
            if ($nhSavingsAnnual -gt 0) {
                $rec.Text = "$nhType is holding a premium user suite ($premiumNames). Non-human accounts typically do not require productivity suites. If a license is needed (>50 GB or archive), consider switching to Exchange Online Plan 2 ($([char]0x20AC)$($exo2Price.ToString('N2'))/mo) instead. Potential savings: $([char]0x20AC)$($nhSavingsAnnual.ToString('N2'))/yr.$otherSkuNote"
                $rec.Savings = $nhSavingsAnnual
            } else {
                $rec.Text = "$nhType is holding a premium user suite ($premiumNames). Non-human accounts typically do not require productivity suites. If a license is needed (>50 GB or archive), consider switching to Exchange Online Plan 2 ($([char]0x20AC)$($exo2Price.ToString('N2'))/mo) instead."
                $rec.Savings = 0
            }
            $rec.Confidence = 'High'
        }
        # BF-014 (code-review follow-up: the comment previously here overclaimed parity
        # with 081/255/190's hedge, which ZEROES Savings -- that shape fits an F1/F3/E1
        # target with no hold rights at all. This scenario's target, Exchange Online
        # Plan 2, is itself the SKU 010/020 name as hold-preserving -- an unverified hold
        # does not threaten THIS downgrade's premise the way it threatens theirs. Money-
        # preserving demotion-only, matching Get-HoldDisclosure's contract (050/010)
        # instead: the hold question is genuinely unknown for the room/equipment
        # population the guard above can't reach via a prior SHARED_MAILBOX_HOLD tag, so
        # Confidence demotes to Review, but Savings stays.
        if ($rec.Confidence -eq 'High' -and -not ((Test-ExoDataVerified -Tenant $tenant -Ctx $ctx) -or (Test-HoldQuestionAnswered -Ctx $ctx))) {
            $rec.Text += " Litigation hold status could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold applies before downgrading."
            $rec.Confidence = 'Review'
        }
        $rec.Tier = 2
        return $rec
    }
}
