# 140-SecurityGap.ps1 - Security & Compliance coverage gaps and upsells
# Source: M365-LOA.ps1 lines 5505-5635
@{
    Tag = 'SECURITY_GAP'; Category = 'Security Gap'; Tier = 3; Confidence = 'Review'; Priority = 140
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if (-not $ctx.Capabilities) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }
        # Kiosk-shape accounts (covered by 028-DeviceAccount) are not productivity
        # users; Defender-stack gap analysis does not apply.
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $userCaps = $ctx.Capabilities
        $businessNoSecurity = $tenant.SkuData.BusinessNoSecurity
        $businessPremiumSkus = $tenant.SkuData.BusinessPremiumSkus

        $onBusinessNoSec = @($ctx.SkuList | Where-Object { $_ -in $businessNoSecurity }).Count -gt 0
        $onBusinessPrem  = @($ctx.SkuList | Where-Object { $_ -in $businessPremiumSkus }).Count -gt 0

        $hasFullDefenderStack = ($userCaps.MdoP2 -and $userCaps.MdeP2OrBusiness -and $userCaps.Mdi -and $userCaps.MdcApps)
        $hasAnyDefenderCap = ($userCaps.MdoP1 -or $userCaps.MdoP2 -or $userCaps.MdeP1 -or $userCaps.MdeP2OrBusiness)
        $hasFlwDefender = @($ctx.SkuList | Where-Object { $_ -in $tenant.SkuData.FlwDefenderSkus }).Count -gt 0

        if (-not $hasFullDefenderStack) {
            # No protection at all
            if ($onBusinessNoSec -and -not $hasAnyDefenderCap -and -not $onBusinessPrem -and -not $hasFlwDefender) {
                $bizSku = ($ctx.SkuList | Where-Object { $_ -in $businessNoSecurity } | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
                # Defender Suite for Business is an add-on to Microsoft 365 Business Premium ONLY.
                # Recommending it for Business Basic/Standard users is misleading -- those users
                # must first upgrade to Business Premium. List standalone Defender for Business
                # as the directly-attachable option, and surface the upgrade path explicitly.
                $rec = [Recommendation]::new()
                $rec.Tag = 'SECURITY_GAP'
                $rec.Text = "$bizSku includes no endpoint or email threat protection. Options: (1) upgrade to Microsoft 365 Business Premium (adds Defender for Business, MDO P1, Intune, Entra ID P1), or (2) add standalone Defender for Business. Note: the Microsoft Defender Suite for Business Premium add-on (Entra P2, Defender for Identity, Endpoint P2, MDO P2, Cloud Apps) requires Business Premium as the base license, so option (1) is the prerequisite for that upgrade path."
                $rec.ComplianceCost = 0; $rec.Confidence = 'Review'; $rec.Tier = 3
                $results.Add($rec)
            }

            # DEFENDER_REVIEW: arbitrage analysis on stacked standalone Defender add-ons.
            #
            # An LOA is about right-sizing and reclaim, not security upsell. The previous
            # logic fired DEFENDER_REVIEW for any user with partial Defender coverage
            # (~658 firings in the Protection Unit tenant) and recommended adding the
            # missing capabilities -- pure upsell framing with no number to act on.
            #
            # New logic: only fire when the user holds >=2 atomic Defender add-ons stacked
            # on a base where Defender Suite consolidation is realistic (M365 E3 / SPB).
            # Compute the actual arbitrage between the stack cost and the equivalent
            # Defender Suite cost, and surface the delta as a real LOA finding.
            #
            # Users on Business Basic / Standard / EXO Plan 1 with stacked add-ons: no
            # consolidation path without a base upgrade, so don't fire here -- that's
            # out of LOA scope. Users on SPB/E3 with 0-1 add-ons: nothing to arbitrage,
            # don't fire (drops the previous upsell-noise firings).
            # SKU partnumbers per Microsoft Learn licensing-service-plan-reference.
            # MDE_LITE is a service-plan name (not a user-purchasable SKU), so it never
            # appears in $ctx.SkuList -- the actual P1 SKU is DEFENDER_ENDPOINT_P1.
            $atomicDefenderAddOns = @(
                'MDATP_XPLAT', 'WIN_DEF_ATP', 'DEFENDER_ENDPOINT_P1',
                'ATP_ENTERPRISE', 'THREAT_INTELLIGENCE',
                'ATA',
                'ADALLOM_STANDALONE', 'ADALLOM_O365',
                'AAD_PREMIUM_P2'
            )
            $userAddOns = @($ctx.SkuList | Where-Object { $_ -in $atomicDefenderAddOns })
            if ($userAddOns.Count -ge 2) {
                $isE3 = @($ctx.SkuList | Where-Object { $_ -match '^(SPE_E3|ENTERPRISEPACK|MICROSOFT365_E3)' }).Count -gt 0
                $isSPB = ($ctx.SkuList -contains 'SPB')
                $suiteSku = $null
                $suiteName = $null
                if ($isE3) {
                    $suiteSku  = 'IDENTITY_THREAT_PROTECTION'
                    $suiteName = 'Microsoft Defender Suite (E3 base)'
                } elseif ($isSPB) {
                    $suiteSku  = 'M365_DEFENDER_SUITE_BUSINESS'
                    $suiteName = 'Defender Suite for Business Premium'
                }
                if ($suiteSku) {
                    # Friendly product names per Microsoft Learn licensing-service-plan-reference
                    # (single source of truth -- do NOT inject P-tier markers Microsoft does not use).
                    $defenderProductNames = @{
                        'MDATP_XPLAT'          = 'Microsoft Defender for Endpoint P2'
                        'WIN_DEF_ATP'          = 'Microsoft Defender for Endpoint'
                        'DEFENDER_ENDPOINT_P1' = 'Microsoft Defender for Endpoint P1'
                        'ATP_ENTERPRISE'       = 'Microsoft Defender for Office 365 (Plan 1)'
                        'THREAT_INTELLIGENCE'  = 'Microsoft Defender for Office 365 (Plan 2)'
                        'ATA'                  = 'Microsoft Defender for Identity'
                        'ADALLOM_STANDALONE'   = 'Microsoft Defender for Cloud Apps'
                        'ADALLOM_O365'         = 'Microsoft Defender for Cloud Apps for Office 365'
                        'AAD_PREMIUM_P2'       = 'Microsoft Entra ID P2'
                    }
                    # Suite-vs-stack capability map (internal tracking -- not user-visible text).
                    # MDATP_XPLAT and WIN_DEF_ATP both deliver the WINDEFATP service plan
                    # (full MDE feature set), so both cover the Suite's MDE-P2 capability.
                    # DEFENDER_ENDPOINT_P1 only delivers MDE_LITE (P1 features) -- does NOT
                    # cover MDE-P2, so leaving it out of the cover-map is intentional.
                    $suiteCapsOrder = @('Defender for Office 365 P2','Defender for Identity','Defender for Cloud Apps','Defender for Endpoint P2','Entra ID P2')
                    $atomicCovers = @{
                        'THREAT_INTELLIGENCE' = 'Defender for Office 365 P2'
                        'MDATP_XPLAT'         = 'Defender for Endpoint P2'
                        'WIN_DEF_ATP'         = 'Defender for Endpoint P2'
                        'ATA'                 = 'Defender for Identity'
                        'ADALLOM_STANDALONE'  = 'Defender for Cloud Apps'
                        'ADALLOM_O365'        = 'Defender for Cloud Apps'
                        'AAD_PREMIUM_P2'      = 'Entra ID P2'
                    }
                    [decimal]$stackAnnual = 0
                    $stackNames = @()
                    $alreadyCovered = [System.Collections.Generic.HashSet[string]]::new()
                    foreach ($a in $userAddOns) {
                        $price = [decimal](Get-SkuMonthlyPrice $a)
                        if ($price -gt 0) {
                            $stackAnnual += [math]::Round($price * 12, 2)
                            $stackNames  += if ($defenderProductNames.ContainsKey($a)) { $defenderProductNames[$a] } else { $a }
                        }
                        if ($atomicCovers.ContainsKey($a)) { [void]$alreadyCovered.Add($atomicCovers[$a]) }
                    }
                    $gainCaps = @($suiteCapsOrder | Where-Object { -not $alreadyCovered.Contains($_) })
                    $gainCapsText = if ($gainCaps.Count -gt 0) { $gainCaps -join ', ' } else { 'no additional capabilities beyond what the current stack already provides' }
                    [decimal]$suitePrice  = [decimal](Get-SkuMonthlyPrice $suiteSku)
                    [decimal]$suiteAnnual = [math]::Round($suitePrice * 12, 2)
                    if ($stackAnnual -gt 0 -and $suiteAnnual -gt 0 -and $stackNames.Count -ge 2) {
                        $delta = [math]::Round($stackAnnual - $suiteAnnual, 2)
                        $E = [char]0x20AC
                        $rec = [Recommendation]::new()
                        $rec.Tag      = 'DEFENDER_REVIEW'
                        $rec.Category = 'Defender Coverage Review'
                        $rec.Tier     = 2
                        $rec.ComplianceCost = 0
                        if ($delta -gt 0) {
                            # Positive arbitrage -- consolidating saves money AND extends coverage
                            $gainPhrase = if ($gainCaps.Count -gt 0) { "and adds $gainCapsText" } else { 'with no new capabilities lost' }
                            $rec.Text       = "Defender add-on stack: $($stackNames -join ' + ') = $E$($stackAnnual.ToString('N2'))/yr. $suiteName ($E$($suiteAnnual.ToString('N2'))/yr) covers the same capabilities $gainPhrase. Consolidating saves $E$($delta.ToString('N2'))/yr."
                            $rec.Savings    = $delta
                            $rec.Confidence = 'High'
                        } else {
                            # Negative arbitrage -- stack is the cheaper path, suite would extend coverage
                            $extra = [math]::Abs($delta)
                            $rec.Text       = "Defender add-on stack: $($stackNames -join ' + ') = $E$($stackAnnual.ToString('N2'))/yr. $suiteName ($E$($suiteAnnual.ToString('N2'))/yr) would extend to $gainCapsText for $E$($extra.ToString('N2'))/yr more. Current stack is the cheaper path if those are not needed."
                            $rec.Savings    = 0
                            $rec.Confidence = 'Review'
                        }
                        $results.Add($rec)
                    }
                }
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
