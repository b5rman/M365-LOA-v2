# 285-PurviewUnderutilized.ps1 - E5 compliance entitlement vs actual Purview deployment
# Detects: E5 users where the tenant's Purview deployment does not justify the E5 premium.
#
# DLP tier logic (per Microsoft feature matrix):
#   E3 includes: DLP for Exchange, SharePoint, OneDrive (standard workloads)
#   E5 adds:     DLP for Teams Chat, Endpoint DLP (premium workloads)
#
# Sub-tags:
#   PURVIEW_UNDERUTILIZED  - zero DLP + zero labels + zero retention (no Purview at all)
#   PURVIEW_DLP_OVERLAP    - tenant-wide E3 DLP only, no E5-exclusive workloads (Teams/Endpoint)
#   PURVIEW_DLP_SCOPE      - DLP policies exist but narrowly scoped (not tenant-wide)
#
# Requires: ComplianceData from ComplianceCollection.psm1 in TenantContext.
@{
    Tag = 'PURVIEW_UNDERUTILIZED'; Category = 'Compliance Posture Review'; Tier = 3; Confidence = 'Review'; Priority = 285
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        # Gate: need compliance posture data
        if (-not $tenant.ContainsKey('ComplianceData') -or -not $tenant.ComplianceData.Loaded) { return $null }

        # Only flag licensed, enabled, non-resource users
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment -or $ctx.IsPhoneResource) { return $null }
        if ($ctx.IsGuest) { return $null }

        # Only flag users with E5-level compliance capabilities
        if (-not $ctx.Capabilities) { return $null }
        $hasE5Compliance = ($ctx.Capabilities['eDiscoveryPremium'] -eq $true -and
                           $ctx.Capabilities['AuditPremium'] -eq $true -and
                           $ctx.Capabilities['InsiderRisk'] -eq $true)
        if (-not $hasE5Compliance) { return $null }

        $compData = $tenant.ComplianceData

        # PATH 1: Zero Purview deployment -- no DLP, no labels, no retention
        if (-not $compData.HasAnyPurviewConfig) {
            # Check for E5-exclusive workload usage we can detect
            $e5UsageNotes = [System.Collections.Generic.List[string]]::new()
            if ($ctx.TeamsCalls -gt 0) { [void]$e5UsageNotes.Add("Teams Phone: $($ctx.TeamsCalls) calls in report period") }

            $usageWarning = if ($e5UsageNotes.Count -gt 0) {
                " Detected E5 workload usage: $($e5UsageNotes -join '; '). Downgrading would disrupt these services."
            } else { "" }

            $rec = [Recommendation]::new()
            $rec.Tag        = 'PURVIEW_UNDERUTILIZED'
            $rec.Category   = 'Compliance Posture Review'
            $rec.Text       = "PURVIEW UNDERUTILIZED - user holds an E5-equivalent license, but no proactive Purview compliance features are configured tenant-wide (0 DLP policies, 0 sensitivity labels, 0 retention policies).$usageWarning Warning: do not downgrade to Microsoft 365 E3 based solely on compliance telemetry. Full E5 licenses also natively provide Power BI Pro, Teams Phone System, and premium security (Defender P2/Entra ID P2). Before downgrading to realize cost savings, verify the user does not rely on these other workloads or reactive compliance tools (eDiscovery Premium/Audit Premium)."
            $rec.Savings    = 0
            $rec.Confidence = 'Review'
            $rec.Tier       = 3
            $rec.Priority   = 285
            return $rec
        }

        # PATH 2: DLP exists -- check workload tier coverage
        if ($compData.DlpPolicyCount -gt 0) {
            # E5 Teams/Endpoint DLP deployed tenant-wide -- E5 justified, no finding
            if ($compData.DlpHasE5Coverage) { return $null }

            # E3-level DLP deployed tenant-wide, but no E5-exclusive workloads
            if ($compData.DlpHasE3Coverage -and -not $compData.DlpHasE5Coverage) {
                $e3Workloads = if ($compData.DlpE3Workloads) { $compData.DlpE3Workloads } else { "Exchange/SharePoint/OneDrive" }
                $rec = [Recommendation]::new()
                $rec.Tag        = 'PURVIEW_DLP_OVERLAP'
                $rec.Category   = 'Compliance Posture Review'
                $rec.Text       = "PURVIEW DLP OVERLAP - tenant-wide DLP policies are active for $e3Workloads, but these workloads are included in E3 licenses. No tenant-wide Teams Chat or Endpoint DLP policies were detected -- these are the premium workloads that justify E5 Compliance. Consider whether this user utilizes other E5-exclusive compliance features (eDiscovery Premium, Insider Risk Management, Advanced Audit); if not, an E3 license with standard DLP may be sufficient."
                $rec.Savings    = 0
                $rec.Confidence = 'Review'
                $rec.Tier       = 3
                $rec.Priority   = 285
                return $rec
            }

            # DLP policies exist but all narrowly scoped (not tenant-wide for any workload)
            if (-not $compData.DlpHasE3Coverage -and -not $compData.DlpHasE5Coverage) {
                $rec = [Recommendation]::new()
                $rec.Tag        = 'PURVIEW_DLP_SCOPE'
                $rec.Category   = 'Compliance Posture Review'
                $rec.Text       = "PURVIEW DLP SCOPE WARNING - $($compData.DlpPolicyCount) DLP policies exist but none are deployed tenant-wide (all use narrow scoping to specific groups or sites). These policies may not cover all users currently assigned an E5 license. Review DLP policy scope to confirm this user is covered, or consider whether the E5 compliance premium is justified."
                $rec.Savings    = 0
                $rec.Confidence = 'Review'
                $rec.Tier       = 3
                $rec.Priority   = 285
                return $rec
            }
        }

        # DLP count is 0 but labels or retention exist -- partial Purview deployment
        # This is an edge case: has labels/retention but zero DLP. Not necessarily a problem.
        return $null
    }
}
