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
        # BF-097 leg A (twin of 025's): a booking-only room or equipment mailbox is
        # sign-in-DISABLED by design (learn.microsoft.com/microsoftteams/rooms/
        # create-resource-account), so this gate silently excluded most of the resource
        # population from the add-on reclaim. Disabled SHARED mailboxes still exit here --
        # 010 owns those (Test-DisabledForRemoval below covers the same ground for them).
        if (-not $ctx.IsAccountEnabled -and -not $ctx.IsRoomOrEquipment) { return $null }
        # Phone resources (auto-attendant / call-queue) legitimately carry telephony SKUs;
        # they are out of scope for this interactive-app reclaim.
        if ($ctx.IsPhoneResource) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }

        # Defer when 010 already claimed this account for license REMOVAL (Test-
        # DisabledForRemoval also matches 020's own DISABLED_SHARED_MAILBOX tag; the second,
        # separate check below is a defensive belt-and-braces duplicate, kept blanket).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        if ($priorResults.ContainsKey('DISABLED_SHARED_MAILBOX')) { return $null }
        # D3 (PR-5 task C1, consolidated follow-ups plan): the three 020-SharedMailbox tags
        # (SHARED_MAILBOX / SHARED_MAILBOX_HOLD / SHARED_MAILBOX_RETAIN) are now checked
        # SAVINGS-AWARE, not blanket -- defer ONLY when a prior rec under one of them books
        # Savings -gt 0 (a whole-account removal/downgrade already absorbs this add-on's cost,
        # since OutputWriter's Tier-1 override books the account's full AnnualCost including
        # the add-on). A Savings=0 rec under any of the three (the hold branch, or a retain-
        # only branch -- over 50 GB / active archive / unknown size) means the MAILBOX's own
        # license must stay, but retaining that license does not require Copilot/Visio/
        # Project/PBI to stay too -- those add-ons are independently reclaimable. This is the
        # same principle 085-SuiteInversion.ps1:12-14 documents for its own non-suppression on
        # SHARED_MAILBOX_HOLD. Idiom mirrors scenarios/130-LegacyServiceAccount.ps1:33-34.
        # $retainOnlyPrior drives an advisory disclosure sentence appended to both legs' text
        # below (D3 item 3) when this scenario fires alongside a Savings=0 retain-family prior.
        $retainOnlyPrior = $false
        foreach ($_smTag in @('SHARED_MAILBOX', 'SHARED_MAILBOX_HOLD', 'SHARED_MAILBOX_RETAIN')) {
            if (-not $priorResults.ContainsKey($_smTag)) { continue }
            if (@($priorResults[$_smTag] | Where-Object { $_.Savings -gt 0 }).Count -gt 0) { return $null }
            $retainOnlyPrior = $true
        }
        # Defer when 025-NonHumanPremium (Priority 25, runs first) already recommended
        # downgrading this account to Exchange Online Plan 2 WITH a real saving. That
        # reclaim = (whole-account cost - EXO P2) and so already absorbs the add-on's cost
        # regardless of that reclaim's own size. Rooms/equipment are NOT covered by the
        # SHARED_MAILBOX defer above (020 is shared-mailbox-only), so this is the guard
        # that closes the room/equipment double-claim.
        #
        # TAG-KEYED, and it stays that way now that BF-134 has given 025 a FlaggedSkus stamp
        # of its own. The stamp names every PRICED licence on the account because 025's figure
        # is a whole-account aggregate, so the question worth asking here is "did 025 book
        # money on this seat at all" -- which the savings-aware tag test answers exactly.
        # Narrowing to a SKU-precise test would answer a strictly weaker question and would
        # silently stop deferring for an UNPRICED add-on: absent from 025's stamp (it adds
        # nothing to MonthlyCost) yet still swept away by the downgrade 025 recommends.
        #
        # SAVINGS-AWARE (code-review follow-up, cubic): this was blanket on the stated
        # premise that "025 has no Savings=0 variant of its own" -- BF-014's follow-up fix
        # gave 025 exactly such a variant (a held room/equipment account now gets a
        # visible Review/Savings=0 card instead of returning $null), which invalidated
        # that premise. A Savings=0 025 result claims nothing about this account's
        # add-ons and must not suppress this scenario's independent reclaim -- same idiom
        # as the SHARED_MAILBOX/SHARED_MAILBOX_HOLD/SHARED_MAILBOX_RETAIN check above.
        if ($priorResults.ContainsKey('NON_HUMAN_PREMIUM') -and
            (@($priorResults['NON_HUMAN_PREMIUM'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }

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
        # RC7 ordinal 13: Power BI Pro/PPU literals declared ONCE here and reused below for
        # $pbiSkuSet, so the two lists can never silently drift apart.
        $pbiLiterals = @('POWER_BI_PRO', 'POWER_BI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO_DEPT', 'PBI_PREMIUM_PER_USER_DEPT')
        $interactiveAddOns = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($s in ($copilotProd + $copilotBiz + $pbiLiterals + @(
                    'VISIOCLIENT', 'VISIOONLINE_PLAN1',
                    'PROJECTPROFESSIONAL', 'PROJECTPREMIUM',
                    'VISIO_PLAN2_DEPT', 'VISIO_PLAN1_DEPT', 'PROJECT_PLAN3_DEPT'))) {
            if ($s -and -not $notAddOns.Contains($s)) { [void]$interactiveAddOns.Add($s) }
        }

        # RC7 ordinal 13: Power BI Pro/PPU is split onto its own hedged leg below -- unlike
        # Copilot/Visio/Project (which genuinely cannot run without an interactive session),
        # a Power BI Pro/PPU license on a non-human account is a Microsoft-documented
        # non-interactive pattern (dataset-owner scheduled refresh in a shared-capacity
        # workspace, or a service-style "master user" account embedding reports). This
        # repo's own 095-Shelfware already treats Power BI Service usage as unmeasurable
        # and demotes zero-activity PBI findings to Review for the same reason -- this
        # scenario previously claimed High-confidence full reclaim on account type alone.
        $pbiSkuSet = [System.Collections.Generic.HashSet[string]]::new(
            [string[]]$pbiLiterals, [StringComparer]::OrdinalIgnoreCase)

        $flaggedOther = [System.Collections.Generic.List[string]]::new()
        $flaggedPbi   = [System.Collections.Generic.List[string]]::new()
        [decimal]$otherCost = 0
        [decimal]$pbiCost   = 0
        foreach ($sku in $ctx.SkuList) {
            if (-not $interactiveAddOns.Contains($sku)) { continue }
            $price = Get-SkuMonthlyPrice $sku
            # Unpriced SKU -> can't quantify the reclaim; skip rather than invent savings.
            if ($price -le 0) { continue }
            if ($pbiSkuSet.Contains($sku)) {
                $flaggedPbi.Add($sku); $pbiCost += $price
            } else {
                $flaggedOther.Add($sku); $otherCost += $price
            }
        }
        if ($flaggedOther.Count -eq 0 -and $flaggedPbi.Count -eq 0) { return $null }

        $nhType = if ($ctx.IsSharedMailbox) { 'Shared mailbox' } elseif ($ctx.MailboxType) { $ctx.MailboxType } else { 'Non-human account' }
        $results = [System.Collections.Generic.List[Recommendation]]::new()
        # D3 item 3: only appended when a retain-family prior (Savings=0 HOLD/RETAIN) exists --
        # no such prior means this account's shared-mailbox status was never separately
        # assessed for retention, so the sentence would have nothing to refer back to.
        $retainDisclosure = if ($retainOnlyPrior) { ". The mailbox's own license must be retained per its separate assessment -- retaining it does not require this add-on, which is independently reclaimable." } else { "" }
        # $retainDisclosure already ends in its own period when present; only the empty
        # (no retain-only prior) path is missing a terminator, so append one ONLY then --
        # otherwise the two periods would concatenate into ".." (same shape as 070-DuplicateDetection.ps1).
        $addOnTerminator = if ($retainDisclosure) { '' } else { '.' }

        # High-confidence leg first (added before the hedged PBI leg) so a mixed finding's
        # top-line/primary rec reflects the more certain claim. Both recs are explicitly
        # given this scenario's own Priority (26) rather than relying on ScenarioEngine's
        # zero-fills-from-scenario-default backfill, so the tie-break on array order is a
        # documented, deliberate choice rather than an implicit side effect of insertion order.
        if ($flaggedOther.Count -gt 0) {
            $annual = [math]::Round($otherCost * 12, 2)
            $names = ($flaggedOther | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
            $rec = [Recommendation]::new()
            $rec.Tag = 'NON_HUMAN_ADDON'
            $rec.Category = 'Non-Human Add-On'
            $rec.Priority = 26
            $rec.Text = "$nhType is holding user-interactive add-on license(s) -- $names -- that require an interactive sign-in to use. A shared, room, or equipment account cannot launch Copilot, Visio, or Project, so these add-ons may be candidates for removal. Annual add-on cost: $([char]0x20AC)$($annual.ToString('N2', [cultureinfo]::InvariantCulture))$retainDisclosure$addOnTerminator"
            $rec.Savings = $annual
            $rec.Confidence = 'High'
            $rec.Tier = 2
            $rec.Metadata = @{ FlaggedSkus = [string[]]@($flaggedOther) }
            $results.Add($rec)
        }

        if ($flaggedPbi.Count -gt 0) {
            $pbiAnnual = [math]::Round($pbiCost * 12, 2)
            $pbiNames = ($flaggedPbi | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
            $pbiRec = [Recommendation]::new()
            $pbiRec.Tag = 'NON_HUMAN_ADDON'
            $pbiRec.Category = 'Non-Human Add-On'
            $pbiRec.Priority = 26
            # Generic "Power BI licenses" (not "Power BI Pro") -- $pbiNames may resolve to
            # Premium Per User alone, so a Pro-specific claim would be internally inconsistent.
            $pbiRec.Text = "$nhType is holding $pbiNames. Power BI licenses on a non-human account can indicate a service account used for dataset ownership or scheduled refresh in a shared-capacity workspace -- verify no Power BI Service dependency before reclaiming. Annual add-on cost: $([char]0x20AC)$($pbiAnnual.ToString('N2', [cultureinfo]::InvariantCulture))$retainDisclosure$addOnTerminator"
            $pbiRec.Savings = $pbiAnnual
            $pbiRec.Confidence = 'Review'
            $pbiRec.Tier = 2
            $pbiRec.Metadata = @{ FlaggedSkus = [string[]]@($flaggedPbi) }
            $results.Add($pbiRec)
        }

        return $results.ToArray()
    }
}
