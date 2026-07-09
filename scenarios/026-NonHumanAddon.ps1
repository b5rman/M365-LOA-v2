# 026-NonHumanAddon.ps1 - user-interactive add-ons held by non-human accounts
# Detects: shared mailbox / room / equipment accounts holding a user-interactive add-on
# (Copilot, Visio, Power BI Pro/PPU, Project) that such an account can never launch -- a
# near-certain clean reclaim of the full add-on cost. Fills the gap where 025 is suite-only
# and 095/100/175/240/220/070 have no recipient-type awareness. Runs FIRST (Priority 26,
# before all of those) and claims the add-on with high certainty; the downstream add-on
# scenarios defer to this claim (Test-SkuClaimedByPrior on NON_HUMAN_ADDON) so a single
# add-on SKU is never double-counted.
@{
    Tag = 'NON_HUMAN_ADDON'; Category = 'Non-Human Add-On'; Tier = 2; Confidence = 'High'; Priority = 26
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        # Non-human accounts only (a human user can legitimately use these add-ons).
        if (-not $ctx.IsSharedMailbox -and -not $ctx.IsRoomOrEquipment) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        # Phone resources (auto-attendant / call-queue) legitimately carry telephony SKUs;
        # they are out of scope for this interactive-app reclaim.
        if ($ctx.IsPhoneResource) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }

        # Defer when 010/020 already claimed this account for license REMOVAL, or its license
        # must be RETAINED for a litigation hold: the add-on rides with the base license, so a
        # separate add-on reclaim here would double-claim or contradict the hold.
        if (Test-DisabledForRemoval $priorResults) { return $null }
        if ($priorResults.ContainsKey('SHARED_MAILBOX') -or
            $priorResults.ContainsKey('SHARED_MAILBOX_HOLD') -or
            $priorResults.ContainsKey('DISABLED_SHARED_MAILBOX')) { return $null }
        # Defer when 025-NonHumanPremium (Priority 25, runs first) already recommended
        # downgrading this account to Exchange Online Plan 2. That reclaim = (whole-account
        # cost - EXO P2) and so already absorbs the add-on's cost; a separate claim here would
        # double-book it. Rooms/equipment are NOT covered by the SHARED_MAILBOX defer above
        # (020 is shared-mailbox-only), so this is the guard that closes the room/equipment
        # double-claim. 025 emits no Metadata.FlaggedSkus, so this must be a plain ContainsKey.
        if ($priorResults.ContainsKey('NON_HUMAN_PREMIUM')) { return $null }

        # User-interactive add-ons a shared/room/equipment account can never launch. Copilot
        # SKUs come from the tenant.SkuData maps (single source of truth, mirrors 100); the
        # rest are the interactive desktop/web app add-ons.
        $copilotProd = @($tenant.SkuData.CopilotProductivitySkus)
        $copilotBiz  = @($tenant.SkuData.CopilotBusinessSkus)
        if ($copilotProd.Count -eq 0) { $copilotProd = @('Microsoft_365_Copilot') }
        # SPE_E3_RPA1 ("Microsoft 365 E3 - Unattended License") is carried in the Copilot
        # productivity map (Helpers) but is a full E3 SUITE licensed for unattended RPA bots --
        # NOT an interactive add-on. 025-NonHumanPremium owns it (it is in that scenario's
        # premiumSuites). Excluding it here prevents a false NON_HUMAN_ADDON reclaim that would
        # mislabel an 84.00/mo suite as an add-on ("cannot launch Copilot") and, in the rare
        # case 025 did not fire, book its full suite price as savings.
        $notAddOns = [System.Collections.Generic.HashSet[string]]::new(
            [string[]]@('SPE_E3_RPA1'), [StringComparer]::OrdinalIgnoreCase)
        $interactiveAddOns = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($s in ($copilotProd + $copilotBiz + @(
                    'VISIOCLIENT', 'VISIOONLINE_PLAN1',
                    'POWER_BI_PRO', 'POWER_BI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER',
                    'PROJECTPROFESSIONAL', 'PROJECTPREMIUM'))) {
            if ($s -and -not $notAddOns.Contains($s)) { [void]$interactiveAddOns.Add($s) }
        }

        $flagged = [System.Collections.Generic.List[string]]::new()
        [decimal]$addonCost = 0
        foreach ($sku in $ctx.SkuList) {
            if (-not $interactiveAddOns.Contains($sku)) { continue }
            $price = Get-SkuMonthlyPrice $sku
            # Unpriced SKU -> can't quantify the reclaim; skip rather than invent savings.
            if ($price -le 0) { continue }
            $flagged.Add($sku); $addonCost += $price
        }
        if ($flagged.Count -eq 0) { return $null }

        $annual = [math]::Round($addonCost * 12, 2)
        $names = ($flagged | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
        $nhType = if ($ctx.IsSharedMailbox) { 'Shared mailbox' } elseif ($ctx.MailboxType) { $ctx.MailboxType } else { 'Non-human account' }

        $rec = [Recommendation]::new()
        $rec.Tag = 'NON_HUMAN_ADDON'
        $rec.Category = 'Non-Human Add-On'
        $rec.Text = "$nhType is holding user-interactive add-on license(s) -- $names -- that require an interactive sign-in to use. A shared, room, or equipment account cannot launch Copilot, Visio, Power BI, or Project, so these add-ons may be candidates for removal. Annual add-on cost: $([char]0x20AC)$($annual.ToString('N2'))"
        $rec.Savings = $annual
        $rec.Confidence = 'High'
        $rec.Tier = 2
        $rec.Metadata = @{ FlaggedSkus = [string[]]@($flagged) }
        return $rec
    }
}
