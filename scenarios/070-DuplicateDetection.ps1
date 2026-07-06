# 070-DuplicateDetection.ps1 - Duplicate suite coverage detection
# Source: M365-LOA.ps1 lines 4564-4630
# Detects: standalone SKUs that are already included in an assigned suite.
# Includes: alias resolution, suite-covers-suite, disabled plan awareness.

@{
    Tag        = 'DUPLICATE'
    Category   = 'Duplicate Coverage'
    Tier       = 2
    Confidence = 'High'
    Priority   = 70
    DependsOn  = @()
    Evaluate   = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if (-not $ctx.IsLicensed) { return $null }
        # Defer to 010 when it claimed this account for license removal (not SHARED_MAILBOX_HOLD).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Defer to 050-NoActivity (Priority 50): a user already flagged for FULL license
        # removal (zero workload activity) must not also get a partial duplicate-removal rec.
        if ($priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC')) { return $null }
        # Same rationale for the full-cost Tier-1 removals from 030/040 (DORMANT_ADMIN and
        # AUTOMATION_ACCOUNT are emitted INSTEAD OF plain DORMANT for those sub-cases):
        # they already claim the user's entire AnnualCost, so a partial duplicate-removal
        # rec on the same row is contradictory. STALE_SIGNIN is deliberately NOT listed --
        # it is a savings-0 hygiene review on a workload-ACTIVE user, and a structural
        # duplicate finding stays valid and actionable there.
        if ($priorResults.ContainsKey('DORMANT') -or $priorResults.ContainsKey('DORMANT_ADMIN') -or
            $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or $priorResults.ContainsKey('NEVER_SIGNED_IN')) { return $null }
        if ($ctx.SkuList.Count -lt 2) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }

        $suiteIncludes      = $tenant.SkuData.SuiteIncludes
        $skuCoverageAliases = $tenant.SkuData.SkuCoverageAliases
        $disabledPlans      = if ($tenant.UserDisabledPlansMap -and $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) { $tenant.UserDisabledPlansMap[$ctx.UPN] } else { $null }

        $duplicateHits  = [System.Collections.Generic.List[string]]::new()
        $alreadyFlagged = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

        foreach ($sku in $ctx.SkuList) {
            if (-not $suiteIncludes.ContainsKey($sku)) { continue }
            $enabledComponents = @($suiteIncludes[$sku] | Where-Object {
                -not $disabledPlans -or -not $disabledPlans.Contains($_)
            })
            if ($enabledComponents.Count -eq 0) { continue }
            $parentComponents = [System.Collections.Generic.HashSet[string]]::new(
                [string[]]$enabledComponents, [StringComparer]::OrdinalIgnoreCase)

            foreach ($otherSku in $ctx.SkuList) {
                if ($otherSku -eq $sku) { continue }
                if ($alreadyFlagged.Contains($otherSku)) { continue }
                if ((Get-SkuMonthlyPrice $otherSku) -le 0) { continue }

                # Pass 1: Direct standalone match (with chained alias resolution)
                $canonical = if ($skuCoverageAliases.ContainsKey($otherSku)) { $skuCoverageAliases[$otherSku] } else { $otherSku }
                $canonical2 = if ($canonical -ne $otherSku -and $skuCoverageAliases.ContainsKey($canonical)) { $skuCoverageAliases[$canonical] } else { $null }
                if ($parentComponents.Contains($otherSku) -or $parentComponents.Contains($canonical) -or ($null -ne $canonical2 -and $parentComponents.Contains($canonical2))) {
                    $duplicateHits.Add("$(Resolve-SkuFriendlyName $otherSku) (included in $(Resolve-SkuFriendlyName $sku))")
                    [void]$alreadyFlagged.Add($otherSku)
                    continue
                }

                # Pass 2: Suite-covers-suite
                if ($suiteIncludes.ContainsKey($otherSku)) {
                    $childComponents = $suiteIncludes[$otherSku]
                    $allCovered = $true
                    foreach ($comp in $childComponents) {
                        $compCanonical = if ($skuCoverageAliases.ContainsKey($comp)) { $skuCoverageAliases[$comp] } else { $comp }
                        $compCanonical2 = if ($compCanonical -ne $comp -and $skuCoverageAliases.ContainsKey($compCanonical)) { $skuCoverageAliases[$compCanonical] } else { $null }
                        if (-not $parentComponents.Contains($comp) -and -not $parentComponents.Contains($compCanonical) -and ($null -eq $compCanonical2 -or -not $parentComponents.Contains($compCanonical2))) {
                            $allCovered = $false
                            break
                        }
                    }
                    if ($allCovered) {
                        $duplicateHits.Add("$(Resolve-SkuFriendlyName $otherSku) (fully covered by $(Resolve-SkuFriendlyName $sku))")
                        [void]$alreadyFlagged.Add($otherSku)
                    }
                }
            }
        }

        if ($duplicateHits.Count -eq 0) { return $null }

        [decimal]$dupCost = 0
        foreach ($dupSku in $alreadyFlagged) { $dupCost += Get-SkuMonthlyPrice $dupSku }
        $dupAnnualWaste = [math]::Round($dupCost * 12, 2)

        $rec = [Recommendation]::new()
        if ($ctx.HasUnknownSku) {
            $rec.Tag  = 'DUPLICATE_REVIEW'
            $rec.Text = "Likely redundant with suite: $($duplicateHits -join '; '). User also has unmapped SKU(s) -- review coverage manually before removing. Annual overlap cost: $([char]0x20AC)$($dupAnnualWaste.ToString('N2'))"
            $rec.Confidence = 'Review'
        } else {
            $rec.Tag  = 'DUPLICATE'
            $rec.Text = "Redundant with suite: $($duplicateHits -join '; '). The redundant SKU(s) may be candidates for removal. Annual overlap cost: $([char]0x20AC)$($dupAnnualWaste.ToString('N2'))"
            $rec.Confidence = 'High'
        }
        $rec.Savings = $dupAnnualWaste
        $rec.Tier    = 2
        $rec.Metadata = @{ FlaggedSkus = [string[]]@($alreadyFlagged) }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $results.Add($rec)

        # MDO P1 forward-looking caveat for E3 users carrying standalone MDO P1.
        # As of audit date 2026-05-08, current Microsoft service descriptions do not
        # list M365 E3 / O365 E3 as MDO entitlements -- our suiteIncludes reflects
        # that. If Microsoft adds MDO P1 to E3 in the future (a long-discussed but
        # unconfirmed rollout), restore ATP_ENTERPRISE to the E3 suiteIncludes so
        # the duplicate-detection branch above naturally flags it; this caveat
        # remains here so the rec text is ready when that happens.
        if ($alreadyFlagged.Contains("ATP_ENTERPRISE")) {
            $hasE3Suite = @($ctx.SkuList | Where-Object { $_ -match '^(SPE_E3|ENTERPRISEPACK|Microsoft_365_E3|Office_365_E3|O365_w/o)' }).Count -gt 0
            if ($hasE3Suite) {
                $caveat = [Recommendation]::new()
                $caveat.Tag = 'DUPLICATE_NOTE'
                $caveat.Text = "If Microsoft adds MDO P1 entitlement to M365 E3 / O365 E3 in the future, the standalone MDO P1 add-on may become removable. Verify entitlement in your tenant (Message Center / Product Terms / service plan list) before acting."
                $caveat.Savings = 0; $caveat.Confidence = 'Review'; $caveat.Tier = 2
                $results.Add($caveat)
            }
        }

        return $results.ToArray()
    }
}
