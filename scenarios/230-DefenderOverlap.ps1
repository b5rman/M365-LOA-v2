# 230-DefenderOverlap.ps1 - Standalone Defender add-on redundant with E5 suite
# Matrix: M365 E5 includes both MDE P2 and MDO P2
@{
    Tag = 'DEFENDER_OVERLAP'; Category = 'Defender Overlap'; Tier = 2; Confidence = 'High'; Priority = 230
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer when 010 has claimed this account for license REMOVAL (DISABLED_ACCOUNT /
        # DISABLED_ACCOUNT_REVIEW / DISABLED_SHARED_MAILBOX / INACTIVE_HOLD) -- a redundant
        # add-on rec would contradict it and double-claim savings. NOT suppressed for
        # SHARED_MAILBOX_HOLD: a disabled shared mailbox kept licensed for a hold still
        # benefits from removing a redundant add-on (the base license stays).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Defer to 050-NoActivity (Priority 50): a user already flagged for FULL license
        # removal (zero workload activity) must not also get a partial add-on-removal rec.
        if ($priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC')) { return $null }
        if ($ctx.SkuList.Count -lt 2) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }

        # E5-equivalent bases that bundle MDO P2 + MDE P2 + Identity + Cloud Apps. Any of
        # these alongside a standalone Defender add-on = overlap. Prior list only included
        # the 4 core E5 suite SKUs and silently missed users with E5-Security-as-add-on
        # (IDENTITY_THREAT_PROTECTION on E3, M365_DEFENDER_SUITE_BUSINESS on SPB, F5_SEC
        # on F-series). Real money on the table for redundant licenses in those tenants.
        $e5Suites = @(
            'SPE_E5','MICROSOFT365_E5','ENTERPRISEPREMIUM','ENTERPRISEPREMIUM_NOPSTNCONF',
            'IDENTITY_THREAT_PROTECTION',                  # Microsoft 365 E5 Security (E3 add-on)
            'IDENTITY_THREAT_PROTECTION_FOR_EMS_E5',       # E5 Security for EMS E5
            'M365_DEFENDER_SUITE_BUSINESS',                # Defender Suite for Business Premium
            'SPE_F5_SEC',                                  # Microsoft 365 F5 Security Add-on
            'SPE_F5_SECCOMP'                               # Microsoft 365 F5 Security + Compliance Add-on
        )
        $triggeringSuites = @($ctx.SkuList | Where-Object { $_ -in $e5Suites })
        if ($triggeringSuites.Count -eq 0) { return $null }
        # Name the actual triggering SKU(s) in the rec text instead of the generic
        # "an E5 suite". Users on E3 + IDENTITY_THREAT_PROTECTION (M365 E5 Security
        # add-on) or SPB + M365_DEFENDER_SUITE_BUSINESS were being told they "have
        # an E5 suite" -- which is wrong even though the detection itself is correct.
        $triggeringNames = ($triggeringSuites | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ' + '

        # Standalone Defender add-ons that E5 already covers. Friendly name is resolved
        # via Resolve-SkuFriendlyName (reads M365SkuData.json) — single source of truth,
        # avoids drift from hardcoded labels (prior versions had WIN_DEF_ATP / MDATP_XPLAT
        # P1 / P2 swapped, surfacing wrong tier names in user-facing rec text).
        # INTENTIONAL EXCLUSIONS (do NOT add these — they are valid alongside E5):
        #   MDVM Premium add-on: E5 includes MDVM Core only; Premium tier (firmware/cert/browser assessments) requires standalone add-on + MDE P2 prerequisite
        #   Defender Experts for Hunting / XDR: managed service, not a software overlap; requires E5/MDE P2 as prerequisite
        #   Standalone MDO held unassigned at tenant level: legitimately purchased to license shared mailboxes (never appears in a user's SkuList)
        $defenderAddOns = @(
            'ATP_ENTERPRISE',       # MDO P1
            'THREAT_INTELLIGENCE',  # MDO P2
            'WIN_DEF_ATP',          # Microsoft Defender for Endpoint
            'MDATP_XPLAT',          # MDE P2
            'ATA',                  # Defender for Identity
            'ADALLOM_STANDALONE'    # Defender for Cloud Apps
        )

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        foreach ($sku in $ctx.SkuList) {
            if ($defenderAddOns -contains $sku) {
                $addOnName = Resolve-SkuFriendlyName $sku
                $addOnPrice = Get-SkuMonthlyPrice $sku
                $addOnAnnual = [math]::Round($addOnPrice * 12, 2)
                # Skip when the price is unknown (0) -- a High-confidence rec claiming
                # "savings: EUR 0.00" is misleading.
                if ($addOnAnnual -le 0) { continue }

                $rec = [Recommendation]::new()
                $rec.Tag = 'DEFENDER_OVERLAP'
                $rec.Text = "Standalone $addOnName ($([char]0x20AC)$($addOnPrice.ToString('N2'))/mo) assigned alongside $triggeringNames, which already includes this capability. The add-on appears redundant -- the standalone license may be removable. Potential annual savings: $([char]0x20AC)$($addOnAnnual.ToString('N2'))"
                $rec.Savings = $addOnAnnual; $rec.Confidence = 'High'; $rec.Tier = 2
                $results.Add($rec)
            }
        }
        if ($results.Count -gt 0) { return $results.ToArray() }
        return $null
    }
}
