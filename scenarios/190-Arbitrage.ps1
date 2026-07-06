# 190-Arbitrage.ps1 - License arbitrage opportunities
# Source: M365-LOA.ps1 lines 5735-5982
# E1->Basic, O365 E3->E1, M365 E3->BP, Apps Ent->Biz, plus bundle opportunities
# All cross-family paths gated by TenantFamily != Enterprise and 250-seat safety buffer
@{
    Tag = 'ARBITRAGE'; Category = 'License Arbitrage'; Tier = 2; Confidence = 'Medium'; Priority = 190
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        # Shared mailboxes and room/equipment mailboxes shouldn't carry user licenses
        # at all -- the right finding is shared-mailbox/room cleanup (scenarios 020/160),
        # not arbitrage right-sizing on an identity that should be unlicensed. Mirrors
        # 195-FrankensteinSuite's guard.
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        # Suppress if already flagged for removal by Tier 1
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN')) { return $null }
        $results = [System.Collections.Generic.List[Recommendation]]::new()

        $tenantFamily = if ($tenant.ContainsKey('TenantFamily')) { $tenant.TenantFamily } else { 'Enterprise' }
        $e5AddOns = if ($tenant.SkuData -and $tenant.SkuData.ContainsKey('E5AddOns')) { $tenant.SkuData.E5AddOns } else {
            @("THREAT_INTELLIGENCE","MCOEV","MCOMEETADV","AAD_PREMIUM_P2","INFORMATION_PROTECTION_COMPLIANCE",
              "POWER_BI_PRO","WIN_DEF_ATP","DEFENDER_ENDPOINT_P2","ATA","ADALLOM_STANDALONE",
              "IDENTITY_THREAT_PROTECTION","IDENTITY_THREAT_PROTECTION_FOR_EMS_E5")
        }

        # Tenant capacity flags (from orchestrator via TenantContext)
        $e1ToBasicEligible = if ($tenant.ContainsKey('E1ToBasicEligible')) { $tenant.E1ToBasicEligible } else { $false }
        $e3ToBpEligible = if ($tenant.ContainsKey('E3ToBpEligible')) { $tenant.E3ToBpEligible } else { $false }
        $appsEntToBizEligible = if ($tenant.ContainsKey('AppsEntToBizEligible')) { $tenant.AppsEntToBizEligible } else { $false }
        $businessFamilyInfo = if ($tenant.ContainsKey('BusinessFamilySeatInfo')) { $tenant.BusinessFamilySeatInfo } else { "" }

        # -- E1 -> Business Basic --
        $hasE1 = @($ctx.SkuList | Where-Object { $_ -eq "STANDARDPACK" }).Count -gt 0
        if ($hasE1 -and $e1ToBasicEligible -and (-not $ctx.IsAdmin -or $ctx.IsLowPrivAdmin) -and $tenantFamily -ne 'Enterprise') {
            $enterpriseAddOns = @($ctx.SkuList | Where-Object { $_ -in $e5AddOns })
            if ($enterpriseAddOns.Count -eq 0) {
                $e1Price = Get-SkuMonthlyPrice "STANDARDPACK"
                $bbPrice = Get-SkuMonthlyPrice "O365_BUSINESS_ESSENTIALS"
                $e1Savings = [math]::Round($e1Price - $bbPrice, 2)
                $e1AnnSave = [math]::Round($e1Savings * 12, 2)
                if ($e1Savings -gt 0) {
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'E1_TO_BASIC'
                    $rec.Text = "Has Office 365 E1 ($([char]0x20AC)$($e1Price.ToString('N2'))/mo) but tenant is under the 300-seat Business cap ($businessFamilyInfo). M365 Business Basic ($([char]0x20AC)$($bbPrice.ToString('N2'))/mo) offers identical web/mobile capabilities at a lower price. Potential savings: $([char]0x20AC)$($e1Savings.ToString('N2'))/mo ($([char]0x20AC)$($e1AnnSave.ToString('N2'))/yr)."
                    $rec.Savings = $e1AnnSave; $rec.Confidence = 'Medium'; $rec.Tier = 2
                    $results.Add($rec)
                }
            }
        }

        # -- O365 E3 -> E1 (web/mobile only, mailbox < 50 GB) --
        $hasO365E3 = @($ctx.SkuList | Where-Object { $_ -eq "ENTERPRISEPACK" }).Count -gt 0
        # Defer to 080-FrontlinePipeline (Priority 80, runs first): a web/mobile-only
        # ENTERPRISEPACK user is also FRONTLINE/FRONTLINE_RESCUE/FRONTLINE_BLOCKED
        # territory (ENTERPRISEPACK is in its PremiumSuites list) -- without this
        # suppression the same user gets two contradictory downgrade targets
        # (F3/F1 from 080 AND E1 from here) with double-claimed savings.
        $frontlineClaimed = $priorResults.ContainsKey('FRONTLINE') -or $priorResults.ContainsKey('FRONTLINE_RESCUE') -or
            $priorResults.ContainsKey('FRONTLINE_BLOCKED')
        # No active archive (E1 has limited archive vs E3/E5 Plan 2's auto-expanding
        # up to 1.5 TB) -- mirrors 255-E3ToE1Downgrade's guard. Priority 190 runs
        # before 255, and 255 defers to an already-fired E3_TO_E1, so this scenario
        # must enforce the same data-loss-risk guard itself.
        if ($hasO365E3 -and -not $frontlineClaimed -and $ctx.ArchiveStatus -ne 'Active' -and -not $ctx.UsesDesktop -and ($ctx.UsesWeb -or $ctx.UsesMobile) -and $ctx.M365App -and (-not $ctx.IsAdmin -or $ctx.IsLowPrivAdmin)) {
            if ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -lt 45000) {
                $o365E3Price = Get-SkuMonthlyPrice "ENTERPRISEPACK"
                $o365E1Price = Get-SkuMonthlyPrice "STANDARDPACK"
                $o365E3Save = [math]::Round(($o365E3Price - $o365E1Price) * 12, 2)
                if ($o365E3Save -gt 0) {
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'E3_TO_E1'
                    $rec.Text = "Holds Office 365 E3 ($([char]0x20AC)$($o365E3Price.ToString('N2'))/mo) but uses web/mobile apps only (no desktop activations). Mailbox ($($ctx.MailboxSizeMB) MB) is under E1's 50 GB limit. A downgrade to Office 365 E1 ($([char]0x20AC)$($o365E1Price.ToString('N2'))/mo) may be worth considering. Potential savings: $([char]0x20AC)$(([math]::Round($o365E3Price - $o365E1Price, 2)).ToString('N2'))/mo ($([char]0x20AC)$($o365E3Save.ToString('N2'))/yr)."
                    $rec.Savings = $o365E3Save; $rec.Confidence = 'Medium'; $rec.Tier = 2
                    $results.Add($rec)
                }
            }
        }

        # -- M365 E3 -> Business Premium (under 300-seat cap) --
        $hasM365E3 = @($ctx.SkuList | Where-Object { $_ -eq "SPE_E3" }).Count -gt 0
        if ($hasM365E3 -and $e3ToBpEligible -and (-not $ctx.IsAdmin -or $ctx.IsLowPrivAdmin) -and ($ctx.UsesDesktop -or $ctx.TeamsUsesDesktop) -and $tenantFamily -ne 'Enterprise') {
            $enterpriseAddOnsE3 = @($ctx.SkuList | Where-Object { $_ -in $e5AddOns })
            # Threshold derived from Business Premium's real mailbox quota (90% margin,
            # matching 170-StorageWarnings' convention) rather than a hardcoded 45000 MB
            # -- that literal was calibrated to BP's OLD 50 GB cap and wrongly excluded
            # mailboxes that fit comfortably under BP's 100 GB quota since Microsoft's
            # summer 2026 packaging update (CodeRabbit PR23).
            $bpMailboxThresholdMB = [int][math]::Floor((Get-MailboxQuotaGB -SkuData $tenant.SkuData -Skus @('SPB')) * 1024 * 0.9)
            if ($enterpriseAddOnsE3.Count -eq 0 -and $null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -lt $bpMailboxThresholdMB) {
                $e3Price = Get-SkuMonthlyPrice "SPE_E3"
                $bpPrice = Get-SkuMonthlyPrice "SPB"
                $e3Savings = [math]::Round($e3Price - $bpPrice, 2)
                $e3AnnSave = [math]::Round($e3Savings * 12, 2)
                if ($e3Savings -gt 0) {
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'E3_TO_BP'
                    $rec.Text = "Holds M365 E3 ($([char]0x20AC)$($e3Price.ToString('N2'))/mo). Tenant has spare Business-tier capacity ($businessFamilyInfo) and mailbox is well within Business Premium's mailbox capacity. M365 Business Premium ($([char]0x20AC)$($bpPrice.ToString('N2'))/mo) offers the same apps with better endpoint security at a lower price. Potential savings: $([char]0x20AC)$($e3Savings.ToString('N2'))/mo ($([char]0x20AC)$($e3AnnSave.ToString('N2'))/yr)."
                    $rec.Savings = $e3AnnSave; $rec.Confidence = 'Medium'; $rec.Tier = 2
                    $results.Add($rec)
                }
            }
        }

        # -- Apps Enterprise -> Apps Business --
        # TenantFamily gate: the orchestrator's AppsEntToBizEligible flag (M365-LOA-v08.ps1)
        # only encodes the 250-seat combined-arbitrage eligibility buffer -- it does NOT
        # check TenantFamily, unlike the E1/E3 cross-family paths above which both test
        # $tenantFamily -ne 'Enterprise' directly. Without this check a small Enterprise-
        # committed tenant (few seats, but Enterprise-family SKUs) gets Business-family
        # migration advice it has no Business-tier presence to receive.
        $hasAppsEnt = @($ctx.SkuList | Where-Object { $_ -eq "OFFICESUBSCRIPTION" }).Count -gt 0
        if ($hasAppsEnt -and $appsEntToBizEligible -and $tenantFamily -ne 'Enterprise' -and (-not $ctx.IsAdmin -or $ctx.IsLowPrivAdmin)) {
            $entAppPrice = Get-SkuMonthlyPrice "OFFICESUBSCRIPTION"
            $bizAppPrice = Get-SkuMonthlyPrice "O365_BUSINESS"
            $appArbSavings = [math]::Round(($entAppPrice - $bizAppPrice) * 12, 2)
            if ($appArbSavings -gt 0) {
                $rec = [Recommendation]::new()
                $rec.Tag = 'APPS_ARBITRAGE'
                $rec.Text = "Holds Apps for Enterprise ($([char]0x20AC)$($entAppPrice.ToString('N2'))/mo). Tenant has spare Business-tier capacity ($businessFamilyInfo). Apps for Business ($([char]0x20AC)$($bizAppPrice.ToString('N2'))/mo) includes the same core desktop applications at a lower price, though Apps for Business lacks Shared Computer Activation and a few advanced Excel/virtualization features -- verify no RDS/VDI/shared-computer deployment depends on this before downgrading. Potential savings: $([char]0x20AC)$(([math]::Round($entAppPrice - $bizAppPrice, 2)).ToString('N2'))/mo ($([char]0x20AC)$($appArbSavings.ToString('N2'))/yr)."
                $rec.Savings = $appArbSavings; $rec.Confidence = 'Medium'; $rec.Tier = 2
                $results.Add($rec)
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
