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
        # A full-cost Tier-1 removal (030/040) already claims the user's entire AnnualCost,
        # so a partial duplicate-removal rec on the same row would be contradictory.
        # STALE_SIGNIN is deliberately excluded from this check -- see
        # Test-FullCostRemovalClaimed's docstring.
        if (Test-FullCostRemovalClaimed $priorResults) { return $null }
        if ($ctx.SkuList.Count -lt 2) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }

        $suiteIncludes      = $tenant.SkuData.SuiteIncludes
        $skuCoverageAliases = $tenant.SkuData.SkuCoverageAliases
        $disabledPlans      = if ($tenant.UserDisabledPlansMap -and $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) { $tenant.UserDisabledPlansMap[$ctx.UPN] } else { $null }

        $duplicateHits  = [System.Collections.Generic.List[string]]::new()
        $alreadyFlagged = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

        # Process the biggest held suite (most SuiteIncludes components) FIRST -- a proxy
        # for "most durable / least likely itself redundant". Without this, a real-tenant
        # audit found a case where a standalone SKU (e.g. Entra ID P1) got attributed to
        # an intermediate suite (e.g. EMS) that is ALSO flagged for removal in the same
        # rec (fully covered by an even bigger suite, e.g. M365 E3) purely because of
        # ctx.SkuList's native ordering -- factually true but confusing, since the rec
        # never states the redundant SKU remains independently covered by the surviving
        # bigger suite. Sorting deterministically lets the bigger suite claim the direct
        # Pass-1 match first; $alreadyFlagged then skips re-processing, so cost totals are
        # unaffected -- this changes attribution wording only, never $dupCost.
        # CodeRabbit (PR #47): Sort-Object is NOT stable by default in PowerShell (needs
        # -Stable, added 6.2.0+, to guarantee equal-key items keep their input order) --
        # without it, two suites tied on component count (e.g. SPE_E5/SPE_E5_CALLINGMINUTES,
        # both 33) could be attributed inconsistently run to run. -Stable makes the
        # documented determinism guarantee real rather than an implementation-detail
        # coincidence.
        $suiteCandidates = @($ctx.SkuList | Where-Object { $suiteIncludes.ContainsKey($_) } |
            Sort-Object -Property @{ Expression = { $suiteIncludes[$_].Count } } -Descending -Stable)

        foreach ($sku in $suiteCandidates) {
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
                # Defer to 026-NonHumanAddon (Priority 26 < 70): it claims interactive add-ons
                # (Copilot/Visio/Power BI Pro/Project) on non-human accounts first, so e.g. a
                # standalone POWER_BI_PRO next to an E5 shared mailbox isn't also counted here
                # as suite-covered.
                if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('NON_HUMAN_ADDON') -Sku $otherSku) { continue }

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

        # MDO P1 rollout-timing caveat for E3 users carrying standalone MDO P1.
        # Microsoft's December 2025 packaging update adds MDO P1 to M365 E3 / O365 E3,
        # with the rollout completing August 1, 2026 -- the E3 suiteIncludes now carry
        # ATP_ENTERPRISE, so the duplicate-detection branch above flags the standalone
        # add-on. Individual tenants may not have the service plan provisioned until
        # the rollout completes, so the claim ships with a verify-before-acting note.
        if ($alreadyFlagged.Contains("ATP_ENTERPRISE")) {
            $hasE3Suite = @($ctx.SkuList | Where-Object { $_ -match '^(SPE_E3|ENTERPRISEPACK|Microsoft_365_E3|Office_365_E3|O365_w/o)' }).Count -gt 0
            if ($hasE3Suite) {
                $caveat = [Recommendation]::new()
                $caveat.Tag = 'DUPLICATE_NOTE'
                $caveat.Text = "Microsoft's December 2025 packaging update adds MDO P1 to M365 E3 / O365 E3 (rollout completes August 1, 2026), which makes a standalone MDO P1 add-on redundant. Verify the Defender for Office 365 P1 service plan is already present on this tenant's E3 (Message Center / service plan list) before removing the standalone add-on."
                $caveat.Savings = 0; $caveat.Confidence = 'Review'; $caveat.Tier = 2
                $results.Add($caveat)
            }
        }

        return $results.ToArray()
    }
}
