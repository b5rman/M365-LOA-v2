# 185-BundleConsolidation.ps1 - A la carte -> unified M365 bundle
# Source: M365-LOA.ps1 lines 4689-4725
@{
    Tag = 'BUNDLE'; Category = 'Bundle Consolidation'; Tier = 2; Confidence = 'High'; Priority = 185
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer when 010 has claimed this account for license REMOVAL (DISABLED_ACCOUNT /
        # DISABLED_ACCOUNT_REVIEW / DISABLED_SHARED_MAILBOX / INACTIVE_HOLD) -- a right-
        # sizing rec on top would contradict it and double-claim savings. NOT suppressed
        # for SHARED_MAILBOX_HOLD: a disabled shared mailbox kept licensed for a hold
        # still benefits from add-on reclaims (the base license stays). Replaces the old
        # blanket -not IsAccountEnabled, which over-suppressed the hold case.
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Suppress if already flagged for removal by Tier 1
        if ($priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }
        # Skip if already has unified M365 suite or suite inversion already fired
        $hasUnifiedM365 = @($ctx.SkuList | Where-Object { $_ -in @("SPE_E3","SPE_E5","MICROSOFT365_E3","Microsoft_365_E3_Extra_Features") }).Count -gt 0
        if ($hasUnifiedM365) { return $null }
        if ($priorResults.ContainsKey('SUITE_INVERSION') -or $priorResults.ContainsKey('E5_CONSOLIDATION')) { return $null }

        # O365 E3/E5 EEA no-Teams variants (same partnumber strings used in 230-DefenderOverlap.ps1
        # and 285-PurviewUnderutilized.ps1) -- without these, EEA tenants on the no-Teams SKUs never
        # match the a-la-carte bundle check below (silent false negative on EEA tenants).
        # KNOWN DATA GAP: M365SkuPricing.csv has no row for "Office_365_E3_(no_Teams)",
        # "Office_365_w/o_Teams_Bundle_E5", or "Office_365_E5_EEA_(no_Teams)_without_Audio_Conferencing"
        # (only "O365_w/o_Teams_Bundle_E3" is priced). Get-SkuMonthlyPrice returns 0 for these three,
        # which understates $alaCarte below and pushes $delta negative -- the $delta -gt 0 guard
        # then safely never fires a recommendation for users on exactly these SKUs (no wrong number
        # ships, but the EEA coverage this list was meant to add stays partially inert until real
        # prices are added to the CSV).
        $o365E3Skus = @("ENTERPRISEPACK","O365_w/o_Teams_Bundle_E3","Office_365_E3_(no_Teams)")
        $o365E5Skus = @("ENTERPRISEPREMIUM","ENTERPRISEPREMIUM_NOPSTNCONF","Office_365_w/o_Teams_Bundle_E5","Office_365_E5_EEA_(no_Teams)_without_Audio_Conferencing")

        $hasO365E3 = @($ctx.SkuList | Where-Object { $_ -in $o365E3Skus }).Count -gt 0
        $hasEmsE3  = @($ctx.SkuList | Where-Object { $_ -eq "EMS" }).Count -gt 0
        $hasWinE3  = @($ctx.SkuList | Where-Object { $_ -eq "WIN10_PRO_ENT_SUB" }).Count -gt 0
        $hasO365E5 = @($ctx.SkuList | Where-Object { $_ -in $o365E5Skus }).Count -gt 0
        $hasEmsE5  = @($ctx.SkuList | Where-Object { $_ -eq "EMSPREMIUM" }).Count -gt 0
        $hasWinE5  = @($ctx.SkuList | Where-Object { $_ -eq "WIN10_VDA_E5" }).Count -gt 0

        if ($hasO365E3 -and $hasEmsE3 -and $hasWinE3) {
            $o365E3Sku = @($ctx.SkuList | Where-Object { $_ -in $o365E3Skus }) | Select-Object -First 1
            $alaCarte = (Get-SkuMonthlyPrice $o365E3Sku) + (Get-SkuMonthlyPrice "EMS") + (Get-SkuMonthlyPrice "WIN10_PRO_ENT_SUB")
            # RC4: a no-Teams (EEA-unbundled) Office 365 E3 stack consolidates to the no-Teams
            # Microsoft 365 E3, not the with-Teams SPE_E3 -- comparing to the pricier with-Teams
            # bundle understated the delta AND silently changed the user's Teams position.
            $isNoTeamsE3 = $o365E3Sku -in @('O365_w/o_Teams_Bundle_E3', 'Office_365_E3_(no_Teams)')
            $bundleSku = if ($isNoTeamsE3) { 'Microsoft_365_E3_(no_Teams)' } else { 'SPE_E3' }
            $bundleCost = Get-SkuMonthlyPrice $bundleSku
            # Batch 2 (co-held disclosure): the stack arithmetic above covers exactly the
            # three named licenses -- any other paid SKU this user holds survives the
            # consolidation as separate cost unless the target bundle happens to include
            # it (SuiteIncludes, alias-resolved -- 085's idiom). Name the survivors so
            # "the unified bundle" is not read as absorbing the whole account.
            $bundleIncludes185 = if ($tenant.SkuData -and $tenant.SkuData.SuiteIncludes -and $tenant.SkuData.SuiteIncludes.ContainsKey($bundleSku)) { @($tenant.SkuData.SuiteIncludes[$bundleSku]) } else { @() }
            $aliases185 = if ($tenant.SkuData -and $tenant.SkuData.SkuCoverageAliases) { $tenant.SkuData.SkuCoverageAliases } else { @{} }
            $stackMembers = @($o365E3Sku, 'EMS', 'WIN10_PRO_ENT_SUB')
            $coHeldSurvivors = @($ctx.SkuList | Where-Object {
                $sku = $_
                $canonical = if ($aliases185.ContainsKey($sku)) { $aliases185[$sku] } else { $null }
                ($sku -notin $stackMembers) -and ((Get-SkuMonthlyPrice $sku) -gt 0) -and
                -not (($bundleIncludes185 -contains $sku) -or ($canonical -and $bundleIncludes185 -contains $canonical))
            })
            $scopeNote = if ($coHeldSurvivors.Count -gt 0) {
                $survivorNames = ($coHeldSurvivors | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
                $remainVerb = if ($coHeldSurvivors.Count -gt 1) { 'remain' } else { 'remains' }
                " The consolidation covers only the three named licenses; co-held $survivorNames $remainVerb separate cost on top of the bundle."
            } else { "" }
            $delta = [math]::Round($alaCarte - $bundleCost, 2)
            # $bundleCost guard: a missing bundle price (returns 0) would make delta equal the
            # full a-la-carte cost and inflate savings by 100%.
            if ($bundleCost -gt 0 -and $delta -gt 0) {
                $annSave = [math]::Round($delta * 12, 2)
                $rec = [Recommendation]::new()
                if ($isNoTeamsE3) {
                    $rec.Text = "$(Resolve-SkuFriendlyName $o365E3Sku) + EMS E3 + Windows E3 = $([char]0x20AC)$($alaCarte.ToString('N2'))/mo. $(Resolve-SkuFriendlyName $bundleSku) is $([char]0x20AC)$($bundleCost.ToString('N2'))/mo -- consolidating to the unified no-Teams bundle keeps the current Teams position and may be worth considering. Potential savings: $([char]0x20AC)$($delta.ToString('N2'))/mo ($([char]0x20AC)$($annSave.ToString('N2'))/yr).$scopeNote"
                } else {
                    $rec.Text = "O365 E3 + EMS E3 + Windows E3 = $([char]0x20AC)$($alaCarte.ToString('N2'))/mo. M365 E3 is $([char]0x20AC)$($bundleCost.ToString('N2'))/mo -- consolidating to the unified bundle is an option. Potential savings: $([char]0x20AC)$($delta.ToString('N2'))/mo ($([char]0x20AC)$($annSave.ToString('N2'))/yr).$scopeNote"
                }
                $rec.Savings = $annSave; $rec.Confidence = 'High'; $rec.Tier = 2
                return $rec
            }
        }

        if ($hasO365E5 -and $hasEmsE5 -and $hasWinE5) {
            $o365E5Sku = @($ctx.SkuList | Where-Object { $_ -in $o365E5Skus }) | Select-Object -First 1
            $alaCarte = (Get-SkuMonthlyPrice $o365E5Sku) + (Get-SkuMonthlyPrice "EMSPREMIUM") + (Get-SkuMonthlyPrice "WIN10_VDA_E5")
            $bundleCost = Get-SkuMonthlyPrice "SPE_E5"
            # Batch 2 (co-held disclosure): the stack arithmetic above covers exactly the
            # three named licenses -- any other paid SKU this user holds survives the
            # consolidation as separate cost unless the target bundle happens to include
            # it (SuiteIncludes, alias-resolved -- 085's idiom). Name the survivors so
            # "the unified bundle" is not read as absorbing the whole account.
            $bundleIncludes185 = if ($tenant.SkuData -and $tenant.SkuData.SuiteIncludes -and $tenant.SkuData.SuiteIncludes.ContainsKey('SPE_E5')) { @($tenant.SkuData.SuiteIncludes['SPE_E5']) } else { @() }
            $aliases185 = if ($tenant.SkuData -and $tenant.SkuData.SkuCoverageAliases) { $tenant.SkuData.SkuCoverageAliases } else { @{} }
            $stackMembers = @($o365E5Sku, 'EMSPREMIUM', 'WIN10_VDA_E5')
            $coHeldSurvivors = @($ctx.SkuList | Where-Object {
                $sku = $_
                $canonical = if ($aliases185.ContainsKey($sku)) { $aliases185[$sku] } else { $null }
                ($sku -notin $stackMembers) -and ((Get-SkuMonthlyPrice $sku) -gt 0) -and
                -not (($bundleIncludes185 -contains $sku) -or ($canonical -and $bundleIncludes185 -contains $canonical))
            })
            $scopeNote = if ($coHeldSurvivors.Count -gt 0) {
                $survivorNames = ($coHeldSurvivors | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
                $remainVerb = if ($coHeldSurvivors.Count -gt 1) { 'remain' } else { 'remains' }
                " The consolidation covers only the three named licenses; co-held $survivorNames $remainVerb separate cost on top of the bundle."
            } else { "" }
            $delta = [math]::Round($alaCarte - $bundleCost, 2)
            if ($bundleCost -gt 0 -and $delta -gt 0) {
                $annSave = [math]::Round($delta * 12, 2)
                $rec = [Recommendation]::new()
                $rec.Text = "O365 E5 + EMS E5 + Windows E5 = $([char]0x20AC)$($alaCarte.ToString('N2'))/mo. M365 E5 is $([char]0x20AC)$($bundleCost.ToString('N2'))/mo -- consolidating to the unified bundle is an option. Potential savings: $([char]0x20AC)$($delta.ToString('N2'))/mo ($([char]0x20AC)$($annSave.ToString('N2'))/yr).$scopeNote"
                $rec.Savings = $annSave; $rec.Confidence = 'High'; $rec.Tier = 2
                return $rec
            }
        }

        return $null
    }
}
