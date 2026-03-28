# 100-CopilotAdoption.ps1 — Copilot 3-tier adoption pipeline
# Source: M365-LOA.ps1 lines 4996-5110
# 3-tier pipeline: PREREQUISITE MISSING → RECLAIM (no workload) → WATCHLIST (active workloads) → ACTIVE
# Also handles: Security Copilot, Copilot Studio, Teams Premium + Copilot overlap
@{
    Tag = 'COPILOT'; Category = 'Copilot Adoption'; Tier = 2; Confidence = 'Medium'; Priority = 100
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }

        $copilotProductivitySkus = $tenant.SkuData.CopilotProductivitySkus
        $copilotBusinessSkus     = $tenant.SkuData.CopilotBusinessSkus
        $copilotSecuritySkus     = if ($tenant.SkuData.PSObject.Properties['CopilotSecuritySkus']) { $tenant.SkuData.CopilotSecuritySkus } else { @('Microsoft_Security_Copilot') }
        $copilotStudioSkus       = if ($tenant.SkuData.PSObject.Properties['CopilotStudioSkus']) { $tenant.SkuData.CopilotStudioSkus } else { @('COPILOT_STUDIO','COPILOT_STUDIO_VIRAL') }

        $hasCopilotProd     = @($ctx.SkuList | Where-Object { $_ -in $copilotProductivitySkus }).Count -gt 0
        $hasCopilotBusiness = @($ctx.SkuList | Where-Object { $_ -in $copilotBusinessSkus }).Count -gt 0
        $hasCopilotSecurity = @($ctx.SkuList | Where-Object { $_ -in $copilotSecuritySkus }).Count -gt 0
        $hasCopilotStudio   = @($ctx.SkuList | Where-Object { $_ -in $copilotStudioSkus }).Count -gt 0
        $hasCopilotAny      = $hasCopilotProd -or $hasCopilotBusiness -or
            @($ctx.SkuList | Where-Object { $_ -match 'COPILOT' -and $_ -notin $copilotStudioSkus -and $_ -notin $copilotSecuritySkus -and $_ -notin $copilotBusinessSkus -and $_ -notin $copilotProductivitySkus }).Count -gt 0

        if (-not $hasCopilotProd -and -not $hasCopilotBusiness -and -not $hasCopilotAny -and -not $hasCopilotSecurity -and -not $hasCopilotStudio) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # ── Productivity / Business Copilot ──
        if ($hasCopilotProd -or $hasCopilotBusiness -or $hasCopilotAny) {
            $copilotVariant = if ($hasCopilotBusiness) { "M365 Copilot (Business)" } else { "M365 Copilot" }

            # Prerequisite check: Copilot requires E3/E5, Business Standard/Premium, or Education A3/A5
            $copilotBaseSkus = if ($tenant.SkuData.PSObject.Properties['CopilotBaseSkus']) { $tenant.SkuData.CopilotBaseSkus } else {
                @("SPE_E3","SPE_E5","MICROSOFT365_E3","MICROSOFT365_E5","ENTERPRISEPACK","ENTERPRISEPREMIUM",
                  "SPB","O365_BUSINESS_PREMIUM","O365_BUSINESS_ESSENTIALS","Microsoft_365_E3_Extra_Features",
                  "M365EDU_A3_FACULTY","M365EDU_A5_FACULTY","M365EDU_A3_STUDENT","M365EDU_A5_STUUSEBNFT")
            }
            $hasValidBase = @($ctx.SkuList | Where-Object { $_ -in $copilotBaseSkus }).Count -gt 0
            if (-not $hasValidBase) {
                $rec = [Recommendation]::new()
                $rec.Tag = 'COPILOT_PREREQUISITE'; $rec.Category = 'Copilot Adoption'
                $rec.Text = "COPILOT PREREQUISITE MISSING - $copilotVariant assigned but no valid base license (E3/E5, Business Standard/Premium, or Education A3/A5). Copilot will not function. Consider assigning a qualifying base license or reallocating the Copilot license."
                $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
                $results.Add($rec)
            } else {
                # ── 3-tier adoption pipeline ──
                $copilotSku = $ctx.SkuList | Where-Object { $_ -in ($copilotProductivitySkus + $copilotBusinessSkus) } | Select-Object -First 1
                if (-not $copilotSku) {
                    $copilotSku = $ctx.SkuList | Where-Object { $_ -match 'COPILOT' -and $_ -notin $copilotStudioSkus -and $_ -notin $copilotSecuritySkus } | Select-Object -First 1
                }
                $copilotPrice = Get-SkuMonthlyPrice $copilotSku
                $copilotAnnual = [math]::Round($copilotPrice * 12, 2)

                # Check Copilot usage from report
                $copilotRow = $ctx.CopilotUsage
                $copilotActiveApps = [System.Collections.Generic.List[string]]::new()
                $copilotActive = $false

                if ($copilotRow) {
                    $copilotAppCols = @(
                        'Microsoft Teams Copilot Last Activity Date', 'Word Copilot Last Activity Date',
                        'Excel Copilot Last Activity Date', 'PowerPoint Copilot Last Activity Date',
                        'Outlook Copilot Last Activity Date', 'OneNote Copilot Last Activity Date',
                        'Loop Copilot Last Activity Date', 'Copilot Chat Last Activity Date'
                    )
                    foreach ($col in $copilotAppCols) {
                        $val = $null
                        try { $val = $copilotRow.$col } catch { }
                        if ($val -and $val -ne '') {
                            $copilotActive = $true
                            $appName = ($col -replace ' Copilot Last Activity Date','') -replace 'Microsoft ',''
                            $copilotActiveApps.Add($appName)
                        }
                    }
                }

                # Workload readiness: is this user actively using M365 base apps?
                $workloadReady = $ctx.HasAnyActivity

                if ($copilotActive) {
                    # ACTIVE — informational trail
                    $ctx.CopilotActiveApps = ($copilotActiveApps | Sort-Object) -join ", "
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'COPILOT_ACTIVE'; $rec.Category = 'Copilot Active'
                    $rec.Text = "COPILOT ACTIVE - $copilotVariant license assigned, active in: $($ctx.CopilotActiveApps). Monitor adoption depth for ROI."
                    $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
                    $results.Add($rec)
                } elseif (-not $workloadReady) {
                    # RECLAIM — zero Copilot AND zero workload activity
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'COPILOT_RECLAIM'; $rec.Category = 'Copilot Reclaim'
                    $rec.Text = "COPILOT RECLAIM - $copilotVariant ($([char]0x20AC)$($copilotPrice.ToString('N2'))/mo) assigned but zero Copilot activity AND zero M365 workload activity. User shows no readiness for AI-assisted productivity. Consider reallocating to an active user. Savings: $([char]0x20AC)$($copilotPrice.ToString('N2'))/mo ($([char]0x20AC)$($copilotAnnual.ToString('N2'))/yr)."
                    $rec.Savings = $copilotAnnual; $rec.Confidence = 'High'; $rec.Tier = 2
                    $results.Add($rec)
                } else {
                    # WATCHLIST — zero Copilot but active workloads (training candidate)
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'COPILOT_WATCHLIST'; $rec.Category = 'Copilot At Risk'
                    $rec.Text = "COPILOT WATCHLIST - $copilotVariant ($([char]0x20AC)$($copilotPrice.ToString('N2'))/mo) assigned with zero Copilot activity, but user IS active in M365 workloads. Candidate for enablement/training before reclaiming. At-risk spend: $([char]0x20AC)$($copilotPrice.ToString('N2'))/mo ($([char]0x20AC)$($copilotAnnual.ToString('N2'))/yr)."
                    $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
                    $results.Add($rec)
                }
            }

            # ── Teams Premium + Copilot overlap ──
            $hasTeamsPremium = @($ctx.SkuList | Where-Object { $_ -eq "Microsoft_Teams_Premium" }).Count -gt 0
            if ($hasTeamsPremium -and ($hasCopilotProd -or $hasCopilotBusiness)) {
                $tpCost = Get-SkuMonthlyPrice "Microsoft_Teams_Premium"
                $tpAnnual = [math]::Round($tpCost * 12, 2)
                $rec = [Recommendation]::new()
                if ($ctx.TeamsMeetingsOrganized -eq 0) {
                    $rec.Tag = 'AI_ADDON_OVERLAP'; $rec.Category = 'Copilot Adoption'
                    $rec.Text = "AI ADD-ON OVERLAP - has both Teams Premium ($([char]0x20AC)$($tpCost.ToString('N2'))/mo) and Microsoft 365 Copilot. Copilot natively includes Teams Intelligent Recap, and this user organized 0 meetings (no Premium webinar/branding features used). Teams Premium is likely redundant. Annual savings: $([char]0x20AC)$($tpAnnual.ToString('N2'))"
                    $rec.Savings = $tpAnnual; $rec.Confidence = 'High'; $rec.Tier = 2
                } else {
                    $rec.Tag = 'AI_OVERLAP_REVIEW'; $rec.Category = 'Copilot Adoption'
                    $rec.Text = "AI OVERLAP REVIEW - has both Teams Premium ($([char]0x20AC)$($tpCost.ToString('N2'))/mo) and Microsoft 365 Copilot. Copilot includes Teams Intelligent Recap. This user organized $($ctx.TeamsMeetingsOrganized) meeting(s) - review whether Premium's advanced webinar branding is needed. Potential savings: $([char]0x20AC)$($tpCost.ToString('N2'))/mo ($([char]0x20AC)$($tpAnnual.ToString('N2'))/yr)."
                    $rec.Savings = $tpAnnual; $rec.Confidence = 'Review'; $rec.Tier = 2
                }
                $results.Add($rec)
            }
        }

        # ── Security Copilot (SOC analyst tool — metered, not per-user productivity) ──
        if ($hasCopilotSecurity) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'COPILOT_SECURITY'; $rec.Category = 'Copilot Adoption'
            $rec.Text = "COPILOT - Microsoft Security Copilot assigned. Security Copilot is a SOC/security analyst tool billed by Security Compute Units. Review whether this user actively uses Defender/Sentinel investigations."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $results.Add($rec)
        }

        # ── Copilot Studio (admin/developer tool — NOT end-user productivity) ──
        if ($hasCopilotStudio -and -not ($hasCopilotProd -or $hasCopilotBusiness)) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'COPILOT_STUDIO'; $rec.Category = 'Copilot Adoption'
            if ($ctx.LastSignIn -eq "") {
                $rec.Text = "COPILOT STUDIO - Studio license assigned but no sign-in activity detected. Review whether the license is actively used, or consider reallocating."
                $rec.Confidence = 'Medium'
            } else {
                $rec.Text = "COPILOT STUDIO - license assigned. Studio is an admin/developer tool for building chatbots; productivity metrics do not apply. Monitor via Teams admin center."
                $rec.Confidence = 'Review'
            }
            $rec.Savings = 0; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
