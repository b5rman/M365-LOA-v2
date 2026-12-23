# 142-ComplianceCoverageReview.ps1 - Purview compliance coverage gaps
# Source: M365-LOA.ps1 lines 5575-5593
# Detects: users with Defender coverage but no Purview/compliance capabilities
@{
    Tag = 'COMPLIANCE_COVERAGE'; Category = 'Compliance Coverage Review'; Tier = 3; Confidence = 'Review'; Priority = 142
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if (-not $ctx.Capabilities) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        # Admin accounts are not the right audience for Purview coverage analysis:
        # they aren't authoring business content, aren't the subject of eDiscovery,
        # and aren't a meaningful DLP scope target. Firing here was producing
        # upsell-noise on identities that don't handle the data Purview protects.
        # Audit finding 07: an account whose admin status this run could not confirm is not shown to be a non-admin, so the card stands down for it too.
        if ($ctx.IsAdmin -or (Test-LoaAdminStatusUnresolved -Ctx $ctx)) { return $null }
        # Kiosk-shape accounts (covered by 028-DeviceAccount) are not productivity
        # users; Purview/compliance coverage analysis does not apply.
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }
        # Suppress when a higher-priority sign-in / activity / removal rec already
        # classifies the user. Telling a never-signed-in or dormant user "you have
        # security but no Purview" is upsell noise on top of a Tier-1 removal rec --
        # the customer is going to reclaim the license, not buy more.
        if ($priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('DISABLED_ACCOUNT') -or
            $priorResults.ContainsKey('STALE_SIGNIN') -or
            $priorResults.ContainsKey('AUTOMATION_ACCOUNT')) { return $null }
        # 2026-10-09 route ruling: advice about using or fitting a licence that a booked whole-account route removes is void (Helpers' Test-WholeAccountRouteBooked: savings-aware, no hold-safe reading).
        if (Test-WholeAccountRouteBooked $priorResults) { return $null }

        $caps = $ctx.Capabilities

        # Only fire when user has some Defender coverage but lacks advanced compliance
        $hasAnyDefender = ($caps['MdoP1'] -eq $true -or $caps['MdeP1'] -eq $true -or $caps['MdeP2OrBusiness'] -eq $true)
        if (-not $hasAnyDefender) { return $null }

        # Check for Purview capabilities
        $hasAnyPurview = ($caps['DLP'] -eq $true -or $caps['DlpEmailFiles'] -eq $true -or
                          $caps['AIPPlan1'] -eq $true -or $caps['AIPPlan2'] -eq $true -or
                          $caps['eDiscoveryPremium'] -eq $true -or $caps['InsiderRisk'] -eq $true)
        if ($hasAnyPurview) { return $null }

        # Only fire when a concrete SKU target exists for the recommendation. The previous
        # generic-fallback branch ("DLP, Information Protection, or eDiscovery Premium may
        # apply depending on this user's data handling requirements") had no target SKU and
        # no per-user data signal -- pure upsell scaffolding, contrary to the LOA's
        # reclaim-not-upsell philosophy. Suppressing it here also removes the rec for
        # users on identity-only / security-only stacks where Purview targeting is unclear.
        # Prefix patterns include the EEA (no Teams) and w/o-Teams-Bundle partnumber variants
        # (e.g. Microsoft_365_Business_Standard_EEA_(no_Teams), Office_365_w/o_Teams_Bundle_Business_Premium)
        $onBusiness = @($ctx.SkuList | Where-Object { $_ -match '^(SPB|O365_BUSINESS|SMB_BUSINESS|M365_BUSINESS|MICROSOFT_BUSINESS|Microsoft_365_Business|Office_365_w/o_Teams_Bundle_Business)' }).Count -gt 0
        # BF-150 -- held-OR-canonical (the PR #146/#153 alias rule), with the BF-054
        # exclusions. Two independent defects lived in the old prefix pattern:
        #   (a) '^Microsoft_365_E3' admitted Microsoft_365_E3_Extra_Features, which is an
        #       ADD-ON carrying no base plans (Learn f5b15d67) -- the BF-054 poison, already
        #       excluded at six other sites in this repo. A holder of the add-on ALONE was
        #       given the "E3 already includes DLP for Exchange, SharePoint, and OneDrive"
        #       card about a licence that includes none of those. (In practice the add-on
        #       only ships beside an E3/E5 Original subscription, so the real E3 spelling is
        #       normally co-held and still matches -- pinned by a test.)
        #   (b) the HUB / w/o-Teams-Bundle M3 spellings matched no prefix at all, so genuine
        #       Microsoft 365 E3 holders got no card.
        # The prefix stays as the HELD leg (it also carries the sovereign-cloud
        # SPE_E3_USGOV_* / ENTERPRISEPACK_GOV spellings, which this Savings=0 informational
        # card has always served -- a DIVERGENCE from 140's $isE3, whose USGOV exclusion is
        # money-bearing there because the commercial Defender Suite is not sold in those
        # clouds; nothing is booked here, so narrowing the population was not this fix's job).
        # Education A3 is excluded from the hop for 140's own fourth reason: A3 has its own
        # A3 -> A5 path and this card's E3 arm names an E5 upgrade. That is also
        # behaviour-preserving -- no EDU spelling matched the old prefix either.
        $e3PurviewBases142  = @('SPE_E3','ENTERPRISEPACK')
        $e3NotABaseSuite142 = @('Microsoft_365_E3_Extra_Features')
        $e3EduSpellings142  = @('M365EDU_A3_FACULTY','M365EDU_A3_STUDENT')
        $onE3 = @($ctx.SkuList | Where-Object {
            ($_ -notin $e3NotABaseSuite142) -and ($_ -notin $e3EduSpellings142) -and (
                ($_ -match '^(SPE_E3|ENTERPRISEPACK|MICROSOFT365_E3|Microsoft_365_E3)') -or
                ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $e3PurviewBases142)
            )
        }).Count -gt 0
        if (-not ($onBusiness -or $onE3)) { return $null }

        $rec = [Recommendation]::new()
        if ($onBusiness) {
            $rec.Text = "User has Defender protection but no advanced compliance capabilities (DLP, Information Protection, eDiscovery Premium, Insider Risk). Consider Microsoft Purview add-ons if data protection requirements apply to this user."
        } else {
            $rec.Text = "User has E3-level Defender coverage but no advanced Purview compliance (Teams Chat DLP, Endpoint DLP, auto-labeling, Insider Risk Management, eDiscovery Premium, Advanced Audit). E3 already includes DLP for Exchange, SharePoint, and OneDrive -- an E5 upgrade may be justified if these E5-exclusive workloads are a requirement for this user, or add targeted Purview add-ons."
        }
        $rec.ComplianceCost = 0; $rec.Confidence = 'Review'; $rec.Tier = 3
        return $rec
    }
}
