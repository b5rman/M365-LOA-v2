# 245-SharePointMismatch.ps1 - user holding SharePoint Plan 2 (in a suite or standalone) with zero SharePoint activity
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

        # SHAREPOINTENTERPRISE is the service-plan token every suite with SharePoint Plan 2
        # (incl. EEA/no-Teams variants) expands to via suiteIncludes. It is also the part number
        # of the standalone SharePoint Online (Plan 2), so its holder passes here without a suite.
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

        # Resolve the friendly name of the assigned SKU that actually carries SharePoint
        # Plan 2 (data-driven via SuiteIncludes, not a hardcoded partnumber list) so the
        # rec text names the real culprit SKU even for EEA/no-Teams variants. A suite whose own
        # SharePoint plan is switched off does not supply it ($null: nothing recorded as off).
        $suiteIncludes = if ($tenant -and $tenant.SkuData) { $tenant.SkuData.SuiteIncludes } else { $null }
        $spPlan2Sku = $ctx.SkuList | Where-Object {
            if (-not ($suiteIncludes -and $suiteIncludes.ContainsKey($_) -and $suiteIncludes[$_] -contains 'SHAREPOINTENTERPRISE')) { return $false }
            $ownSet = Get-LoaLicenseEffectiveSet -Ctx $ctx -Tenant $tenant -Sku $_
            $null -eq $ownSet -or $ownSet.Contains('SHAREPOINTENTERPRISE')
        } | Select-Object -First 1
        $standalone = -not $spPlan2Sku -and $ctx.SkuList -contains 'SHAREPOINTENTERPRISE'

        # Suppress when user is anchored to E5 by active E5-exclusive workloads
        # In these cases "zero SharePoint" is noise — the user needs E5 regardless
        # A standalone SharePoint license is not anchored by either: calls and desktop apps do not use it.
        # Task D2 (2026-07-20 deep review Slice 2): ctx.TeamsCalls ("1:1 Call Count") is
        # VoIP/video usage available on ANY Teams license -- it says nothing about whether
        # this user needs PSTN telephony (Phone System/Calling Plan), so reading it as
        # "E5-anchoring" evidence was a category error (raw TeamsCalls read as if it meant
        # something it does not). Test-HasPstnEvidence's authoritative branch (the real
        # getPstnCalls log, when CallRecords.Read.All is granted) is the only signal
        # trusted to anchor this user to the suite; its VoIP/video proxy fallback is not
        # PSTN-relevant evidence and must not suppress this finding.
        $pstnEvidence245 = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
        if (-not $standalone -and $pstnEvidence245.Authoritative -and $pstnEvidence245.HasUsage) { return $null }  # Confirmed active PSTN calling
        if (-not $standalone -and $ctx.UsesDesktop) { return $null }  # Desktop app use from the apps usage report (E3+ feature)

        # ConsultantReview's Format-ReviewClause matches both leads word for word and throws on any other;
        # AssessmentText quotes the suite lead only. Change them together.
        $lead = if ($standalone) { "Holds $(Resolve-SkuFriendlyName 'SHAREPOINTENTERPRISE')" }
                else { "Holds $(Resolve-SkuFriendlyName $spPlan2Sku) which includes SharePoint Plan 2" }

        # Without the apps usage report the UsesDesktop line cannot fire for anyone, so the card says the question is open. The
        # report, not this user's row: no row in a report that loaded is a measured zero. The question is about a suite, so a
        # standalone license does not raise it. The activations report cannot answer it: it counts the computers Office was
        # activated on, not use. Its count is stated where there is one; none listed is not proof (shared computers).
        $desktopOpenNote = ""
        if (-not $standalone -and @($tenant.AvailableData) -notcontains 'M365AppUsageData') {
            $activations = if (@($tenant.AvailableData) -contains 'ActivationsData') { Get-DesktopActivationCount -Lookups $tenant.Lookups -Upn $ctx.UPN } else { 0 }
            if ($activations -gt 0) {
                $desktopOpenNote = " The activations report lists $(Get-LoaCountPhrase -Count $activations -Singular 'desktop activation') for this account, which does not show recent use."
            }
            # AssessmentText matches this sentence at the END of the card: keep it last.
            $desktopOpenNote += " Desktop Office app use could not be checked this run, so it is not known whether this user needs the suite for the desktop apps."
        }
        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        $rec = [Recommendation]::new()
        $rec.Text = "$lead, but shows zero SharePoint activity (no files viewed, edited, or shared) in the last $rpDays days. If SharePoint collaboration is not part of this user's workflow, a license with fewer collaboration features may be more cost-effective -- this observation may support a broader right-sizing review.$desktopOpenNote"
        $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        return $rec
    }
}
