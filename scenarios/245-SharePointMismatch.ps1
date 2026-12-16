# 245-SharePointMismatch.ps1 - E3/E5 user with zero SharePoint activity
# Matrix: E3/E5 include SharePoint Plan 2; supports downgrade evidence -- gated on the
# SHAREPOINTENTERPRISE service-plan token (via ctx.EffectiveSkuSet) rather than a
# hardcoded suite partnumber list, so every E3/E5 variant (incl. EEA/no-Teams) is
# covered automatically since suiteIncludes already expands each variant to this token.
@{
    Tag = 'SPO_PLAN_MISMATCH'; Category = 'SharePoint Underutilization'; Tier = 2; Confidence = 'Review'; Priority = 245
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }

        # Only E3/E5 enterprise suites with SharePoint Plan 2 -- SHAREPOINTENTERPRISE is
        # the service-plan token every E3/E5 SKU (incl. EEA/no-Teams variants) expands to
        # via suiteIncludes.
        if (-not $ctx.EffectiveSkuSet.Contains('SHAREPOINTENTERPRISE')) { return $null }

        # Check for zero SharePoint activity
        if ($ctx.SPTotal -gt 0) { return $null }

        # Suppress if already flagged for Tier 1 removal or frontline
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or
            $priorResults.ContainsKey('FRONTLINE') -or $priorResults.ContainsKey('FRONTLINE_RESCUE') -or
            $priorResults.ContainsKey('FRONTLINE_BLOCKED')) { return $null }
        # 2026-10-09 route ruling: advice about using or fitting a licence that a booked whole-account route removes is void (Helpers' Test-WholeAccountRouteBooked: savings-aware, no hold-safe reading).
        if (Test-WholeAccountRouteBooked $priorResults) { return $null }

        # Suppress when user is anchored to E5 by active E5-exclusive workloads
        # In these cases "zero SharePoint" is noise — the user needs E5 regardless
        # Task D2 (2026-07-20 deep review Slice 2): ctx.TeamsCalls ("1:1 Call Count") is
        # VoIP/video usage available on ANY Teams license -- it says nothing about whether
        # this user needs PSTN telephony (Phone System/Calling Plan), so reading it as
        # "E5-anchoring" evidence was a category error (raw TeamsCalls read as if it meant
        # something it does not). Test-HasPstnEvidence's authoritative branch (the real
        # getPstnCalls log, when CallRecords.Read.All is granted) is the only signal
        # trusted to anchor this user to the suite; its VoIP/video proxy fallback is not
        # PSTN-relevant evidence and must not suppress this finding.
        $pstnEvidence245 = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
        if ($pstnEvidence245.Authoritative -and $pstnEvidence245.HasUsage) { return $null }  # Confirmed active PSTN calling
        if ($ctx.UsesDesktop) { return $null }                 # Desktop app activations (E3+ feature)
        # Without the apps usage report that line cannot fire for anyone, so the card says the question is open. The report, not
        # this user's row: no row in a report that loaded is a measured zero.
        $desktopOpenNote = if (@($tenant.AvailableData) -notcontains 'M365AppUsageData') {
            " Desktop Office app use could not be checked this run, so it is not known whether this user needs the suite for the desktop apps."
        } else { "" }

        # Resolve the friendly name of the assigned SKU that actually carries SharePoint
        # Plan 2 (data-driven via SuiteIncludes, not a hardcoded partnumber list) so the
        # rec text names the real culprit SKU even for EEA/no-Teams variants.
        $suiteIncludes = if ($tenant -and $tenant.SkuData) { $tenant.SkuData.SuiteIncludes } else { $null }
        $spPlan2Sku = $ctx.SkuList | Where-Object {
            $suiteIncludes -and $suiteIncludes.ContainsKey($_) -and $suiteIncludes[$_] -contains 'SHAREPOINTENTERPRISE'
        } | Select-Object -First 1
        $skuName = Resolve-SkuFriendlyName $spPlan2Sku
        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        $rec = [Recommendation]::new()
        $rec.Text = "Holds $skuName which includes SharePoint Plan 2, but shows zero SharePoint activity (no files viewed, edited, or shared) in the last $rpDays days. If SharePoint collaboration is not part of this user's workflow, a license with fewer collaboration features may be more cost-effective -- this observation may support a broader right-sizing review.$desktopOpenNote"
        $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        return $rec
    }
}
