# 256-ExoOnlyDowngrade.ps1 - Suite user with email-only activity -> standalone Exchange Online
# Defer-to-all design: every other suite right-sizer that could plausibly claim the same
# email-only profile runs at a lower Priority and is checked here first. Verified 2026-07-05
# against live source (not the original 2026-07-04 design note, which under-listed the
# deference set): 080 (FRONTLINE/FRONTLINE_RESCUE/FRONTLINE_BLOCKED), 090 (TEAMS_UNBUNDLING,
# savings-aware only), 145 (BIZ_DOWNGRADE), 190 (E1_TO_BASIC/E3_TO_E1/E3_TO_BP/APPS_ARBITRAGE),
# and 255 (E3_TO_E1 -- same tag as 190's sub-tag, one check covers both sources).
# 085/195/205/265/276 were checked and confirmed non-overlapping (each requires a signal --
# paid add-ons, F-series SKU, or an already-standalone SKU -- that a suite-holding,
# email-only user would not have).
@{
    Tag = 'EXO_ONLY_DOWNGRADE'; Category = 'Exchange-Only Downgrade'; Tier = 2; Confidence = 'Medium'; Priority = 256
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (Test-DisabledForRemoval $priorResults) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment -or $ctx.IsPhoneResource) { return $null }
        if ($ctx.IsAdmin -and -not $ctx.IsLowPrivAdmin) { return $null }
        if (-not $ctx.ActiveUser) { return $null }

        # Dormancy deference (full correct set -- 040 emits DORMANT_ADMIN/AUTOMATION_ACCOUNT
        # INSTEAD OF plain DORMANT for those sub-cases; DEVICE_ACCOUNT covers kiosk fleets).
        if ($priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('STALE_SIGNIN') -or $priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }

        # Defer to every other suite right-sizer already claiming this user's savings --
        # verified 2026-07-05 by reading each scenario's actual fire conditions/tags/Savings
        # logic directly (not the original design note, which only listed 080/090).
        if ($priorResults.ContainsKey('FRONTLINE') -or $priorResults.ContainsKey('FRONTLINE_RESCUE') -or
            $priorResults.ContainsKey('FRONTLINE_BLOCKED') -or $priorResults.ContainsKey('BIZ_DOWNGRADE') -or
            $priorResults.ContainsKey('E1_TO_BASIC') -or $priorResults.ContainsKey('E3_TO_E1') -or
            $priorResults.ContainsKey('E3_TO_BP') -or $priorResults.ContainsKey('APPS_ARBITRAGE')) { return $null }
        # Savings-aware: 090 also fires TEAMS_UNBUNDLING with Savings=0 in some branches
        # (scenarios/090-TeamsUnbundling.ps1:59-65) -- only defer when it carried real savings.
        if ($priorResults.ContainsKey('TEAMS_UNBUNDLING')) {
            $tuHasSavings = @($priorResults['TEAMS_UNBUNDLING'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0
            if ($tuHasSavings) { return $null }
        }

        # Suite gate -- E1/E3/E5/Business Basic/Standard/Premium families. F-series
        # deliberately excluded (already has its own cheaper bundled Exchange Kiosk tier).
        # Lists copied verbatim 2026-07-05 from modules/Helpers.psm1 $e3Suites/
        # $businessNoSecurity/$businessPremiumSkus/$businessStandardSkus (KEEP-IN-SYNC).
        $e3Suites = @("SPE_E3","ENTERPRISEPACK","MICROSOFT365_E3","M365EDU_A3_FACULTY","M365EDU_A3_STUDENT",
                      "Microsoft_365_E3_(no_Teams)","O365_w/o Teams Bundle_M3",
                      "O365_w/o_Teams_Bundle_E3","Office_365_E3_(no_Teams)")
        $e5Suites = @("SPE_E5","ENTERPRISEPREMIUM","MICROSOFT365_E5")
        $businessNoSecurity = @("O365_BUSINESS_ESSENTIALS","SMB_BUSINESS_ESSENTIALS",
                                "O365_BUSINESS_PREMIUM","SMB_BUSINESS_PREMIUM",
                                "O365_BUSINESS","SMB_BUSINESS",
                                "M365_BUSINESS_BASIC","M365_BUSINESS_STANDARD",
                                "Microsoft_365_Business_Basic_(no Teams)",
                                "Microsoft_365_Business_Basic_EEA_(no_Teams)",
                                "MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS",
                                "Microsoft_365_Business_Standard_EEA_(no_Teams)",
                                "Office_365_w/o_Teams_Bundle_Business_Standard")
        $businessPremiumSkus = @("SPB","Office_365_w/o_Teams_Bundle_Business_Premium",
                                "Microsoft_365_Business_Premium_(no_Teams)")
        $businessStandardSkus = @("O365_BUSINESS_PREMIUM","SMB_BUSINESS_PREMIUM",
                                  "M365_BUSINESS_STANDARD",
                                  "Microsoft_365_Business_Standard_EEA_(no_Teams)",
                                  "MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS",
                                  "Office_365_w/o_Teams_Bundle_Business_Standard")
        $exoOnlySuites = @("STANDARDPACK") + $e3Suites + $e5Suites + $businessNoSecurity + $businessPremiumSkus + $businessStandardSkus
        $userSuite = $ctx.SkuList | Where-Object { $_ -in $exoOnlySuites } | Select-Object -First 1
        if (-not $userSuite) { return $null }

        # Genuinely email-only: zero Teams, zero desktop, zero SharePoint, zero OneDrive.
        # Narrower than 080/145/190/255's "web/mobile-only" gate (which still allows SharePoint/
        # OneDrive/web-Teams usage) by design -- this scenario's whole premise is "nothing but email."
        if ($ctx.TeamsTotal -gt 0 -or $ctx.UsesDesktop -or $ctx.SPTotal -gt 0 -or $ctx.ODTotal -gt 0) { return $null }
        if (-not $ctx.HasAnyActivity) { return $null }

        # Activations-based confidence demotion (mirrors 080-FrontlinePipeline's pattern):
        # a desktop Office activation that exists but shows zero recent USE in the activity
        # window is a real signal the activity report alone can't see. Field names copied
        # verbatim from 080's activation loop ('Product Type'/'Windows'/'Mac').
        $activationsVerifiable = ($tenant.ContainsKey('AvailableData') -and @($tenant.AvailableData) -contains 'ActivationsData')
        $hasDesktopActivation = $false
        $lookups = if ($tenant.ContainsKey('Lookups')) { $tenant.Lookups } else { $null }
        if ($lookups -and $lookups.Activations -and $lookups.Activations.ContainsKey($ctx.UPN)) {
            foreach ($ar in $lookups.Activations[$ctx.UPN]) {
                if ($ar.'Product Type' -match 'Office|Microsoft 365 Apps|M365 Apps') {
                    if (([int]($ar.'Windows' -as [int]) + [int]($ar.'Mac' -as [int])) -gt 0) { $hasDesktopActivation = $true }
                }
            }
        }
        $activationsUncertain = (-not $activationsVerifiable) -or $hasDesktopActivation

        # Archive/hold routing: Plan 1 (EXCHANGESTANDARD) supports neither Litigation Hold
        # nor Exchange Online Archiving, and its mailbox limit is 50 GB -- any of these push
        # the target to Plan 2 (EXCHANGEENTERPRISE) instead.
        $plan2Why = [System.Collections.Generic.List[string]]::new()
        if ($ctx.IsLitigationHold) { [void]$plan2Why.Add("an active litigation hold") }
        if ($ctx.HasArchiveMailbox) { [void]$plan2Why.Add("an active archive mailbox") }
        if ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -ge 50000) { [void]$plan2Why.Add("a mailbox at or above the 50 GB Plan 1 limit") }
        $needsPlan2 = ($plan2Why.Count -gt 0)
        $targetSku = if ($needsPlan2) { 'EXCHANGEENTERPRISE' } else { 'EXCHANGESTANDARD' }
        $routingNote = if ($needsPlan2) { " Plan 2 is the suggested target because the user has $($plan2Why -join ' and ') -- Exchange Online Plan 1 supports neither holds nor archiving and caps at 50 GB." } else { "" }

        $currentPrice = Get-SkuMonthlyPrice $userSuite
        $targetPrice = Get-SkuMonthlyPrice $targetSku
        $grossDelta = $currentPrice - $targetPrice

        # Compliance add-on netting (mirrors 255-E3ToE1Downgrade's pattern). E1 bundles no
        # such add-ons -- skip netting entirely for E1 holders, matching 255's own scoping
        # (which nets only for SPE_E3/MICROSOFT365_E3, excluding the legacy ENTERPRISEPACK
        # that bundles nothing extra). E5-tier bundles Entra P2 (not P1), so the CA line is
        # priced as AAD_PREMIUM_P2 there.
        [decimal]$compAddon = 0; $complianceNote = ""
        $isE5Tier = $userSuite -in $e5Suites
        $isModernE3Tier = $userSuite -in @('SPE_E3', 'MICROSOFT365_E3')
        if ($isE5Tier -or $isModernE3Tier) {
            $depParts = [System.Collections.Generic.List[string]]::new()
            if ($ctx.CaPolicies -and $ctx.CaPolicies -ne '') {
                $p1Sku = if ($isE5Tier) { 'AAD_PREMIUM_P2' } else { 'AAD_PREMIUM' }
                $compAddon += Get-SkuMonthlyPrice $p1Sku
                [void]$depParts.Add("Conditional Access")
            }
            if ($ctx.MdoCoverageNonBuiltIn) {
                $compAddon += Get-SkuMonthlyPrice 'ATP_ENTERPRISE'
                [void]$depParts.Add("Defender for Office 365 coverage")
            }
            if ($compAddon -gt 0) {
                $complianceNote = " Note: $(Resolve-SkuFriendlyName $userSuite) also bundles identity and security add-ons ($($depParts -join ' and ')) not included in a standalone Exchange plan; that cost ($([char]0x20AC)$($compAddon.ToString('N2'))/mo) has been netted out of any savings estimate."
            }
        }

        $netDelta = $grossDelta - $compAddon
        # NOTE: the zero MUST be typed [decimal] -- with a bare int 0 the .NET binder can pick
        # the Math.Max(int, int) overload and silently truncate 314.40 to 314 (verified live
        # on this expression shape, PS 7.5).
        $netAnnualSave = [math]::Max([decimal]0, [math]::Round($netDelta * 12, 2))

        $actNote = if ($ctx.EmailTotal -gt 0) { " ($($ctx.EmailTotal) emails in the reporting period)" } else { "" }
        $rec = [Recommendation]::new()
        $rec.Tag = 'EXO_ONLY_DOWNGRADE'

        if ($netAnnualSave -gt 0 -and -not $activationsUncertain) {
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $userSuite) ($([char]0x20AC)$($currentPrice.ToString('N2'))/mo) but shows activity in email only$actNote -- zero Teams, desktop apps, SharePoint, or OneDrive. $(Resolve-SkuFriendlyName $targetSku) ($([char]0x20AC)$($targetPrice.ToString('N2'))/mo) may be worth considering.$routingNote$complianceNote Potential annual savings: $([char]0x20AC)$($netAnnualSave.ToString('N2'))"
            $rec.Savings = $netAnnualSave; $rec.Confidence = 'Medium'; $rec.Tier = 2
        } else {
            $uncertainNote = if ($hasDesktopActivation) {
                " Desktop Office is activated on at least one Windows/Mac device despite zero desktop app usage in the report window -- a real dependency the activity report cannot see may exist; verify before any change."
            } elseif (-not $activationsVerifiable) {
                " The Office activations report was unavailable for this run, so a desktop Office dependency could not be ruled out -- verify the user's activation count before any change."
            } else { "" }
            $annualCost = [math]::Round($currentPrice * 12, 2)
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $userSuite) ($([char]0x20AC)$($currentPrice.ToString('N2'))/mo) but shows activity in email only$actNote. A standalone $(Resolve-SkuFriendlyName $targetSku) may be worth reviewing.$routingNote$uncertainNote$complianceNote Annual cost: $([char]0x20AC)$($annualCost.ToString('N2'))"
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        }
        return $rec
    }
}
