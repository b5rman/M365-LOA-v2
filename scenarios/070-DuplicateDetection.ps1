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
            $rec.Text = "DUPLICATE REVIEW - likely redundant with suite: $($duplicateHits -join '; '). User also has unmapped SKU(s) - review coverage manually before removing. Annual overlap cost: $([char]0x20AC)$($dupAnnualWaste.ToString('N2'))"
            $rec.Confidence = 'Review'
        } else {
            $rec.Tag  = 'DUPLICATE'
            $rec.Text = "DUPLICATE COVERAGE - redundant with suite: $($duplicateHits -join '; '). Consider removing the redundant SKU(s). Annual overlap cost: $([char]0x20AC)$($dupAnnualWaste.ToString('N2'))"
            $rec.Confidence = 'High'
        }
        $rec.Savings = $dupAnnualWaste
        $rec.Tier    = 2
        $rec.Metadata = @{ FlaggedSkus = [string[]]@($alreadyFlagged) }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $results.Add($rec)

        # MDO P1 temporal caveat: ATP_ENTERPRISE is being added to E3 in Summer 2026
        if ($alreadyFlagged.Contains("ATP_ENTERPRISE")) {
            $hasE3Suite = @($ctx.SkuList | Where-Object { $_ -match '^(SPE_E3|ENTERPRISEPACK|Microsoft_365_E3|Office_365_E3|O365_w/o)' }).Count -gt 0
            if ($hasE3Suite) {
                $caveat = [Recommendation]::new()
                $caveat.Tag = 'DUPLICATE_NOTE'
                $caveat.Text = "DUPLICATE COVERAGE NOTE - MDO P1 (Defender for Office 365 Plan 1) is being added natively to M365 E3 and O365 E3 starting in Summer 2026. Once the rollout reaches your tenant, the standalone MDO P1 add-on can be safely removed."
                $caveat.Savings = 0; $caveat.Confidence = 'High'; $caveat.Tier = 2
                $results.Add($caveat)
            }
        }

        return $results.ToArray()
    }
}
