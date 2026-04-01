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
# Uses per-user activity data (email, Teams chat, external sharing, mailbox size) to
# produce a specific risk profile rather than a generic advisory.
@{
    Tag = 'PURVIEW_UNDERUTILIZED'; Category = 'Compliance Posture Review'; Tier = 3; Confidence = 'Review'; Priority = 285
    DependsOn = @('ActivityData')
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

        # ── Per-user activity profile (shared across all paths) ──
        $odExtShared   = if ($ctx.OneDrive)    { ConvertTo-NumericField $ctx.OneDrive.'Shared Externally File Count' }    else { 0 }
        $spExtShared   = if ($ctx.SharePoint)  { ConvertTo-NumericField $ctx.SharePoint.'Shared Externally File Count' }  else { 0 }
        $totalExtShared = $odExtShared + $spExtShared

        $actProfile = [System.Collections.Generic.List[string]]::new()
        if ($ctx.EmailTotal -gt 0) { [void]$actProfile.Add("$($ctx.EmailTotal) emails") }
        if ($ctx.TeamsChatMsg -gt 0) { [void]$actProfile.Add("$($ctx.TeamsChatMsg) Teams Chat messages") }
        if ($totalExtShared -gt 0) { [void]$actProfile.Add("$totalExtShared files shared externally") }
        if ($ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 5120) {
            $mbGB = [math]::Round($ctx.MailboxSizeMB / 1024, 1)
            [void]$actProfile.Add("${mbGB} GB mailbox")
        }
        $profileNote = if ($actProfile.Count -gt 0) { " Activity in report period: $($actProfile -join ', ')." } else { "" }

        # Low-activity flag: minimal email, no external sharing, negligible Teams chat, non-admin
        $isLowActivity = ($ctx.EmailTotal -lt 30 -and $totalExtShared -eq 0 -and $ctx.TeamsChatMsg -lt 10 -and -not $ctx.IsAdmin)

        # PATH 1: Zero Purview deployment -- no DLP, no labels, no retention
        if (-not $compData.HasAnyPurviewConfig) {
            # E5 workload disruption warnings (downgrade blockers)
            $e5UsageNotes = [System.Collections.Generic.List[string]]::new()
            if ($ctx.TeamsCalls -gt 0) { [void]$e5UsageNotes.Add("Teams Phone ($($ctx.TeamsCalls) calls)") }
            $usageWarning = if ($e5UsageNotes.Count -gt 0) {
                " In use: $($e5UsageNotes -join '; ')."
            } else { "" }

            # Per-user risk signals: what activity this user generates that Purview would cover
            $riskSignals = [System.Collections.Generic.List[string]]::new()
            if ($totalExtShared -gt 10) {
                [void]$riskSignals.Add("$totalExtShared files shared externally -- Information Protection labeling may be relevant")
            }
            if ($ctx.TeamsChatMsg -gt 0) {
                [void]$riskSignals.Add("$($ctx.TeamsChatMsg) Teams Chat messages -- Teams Chat DLP is an E5-exclusive workload not currently deployed")
            }
            if ($ctx.IsAdmin) {
                [void]$riskSignals.Add("admin account -- Advanced Audit and Insider Risk Management are particularly relevant for privileged accounts")
            }
            $riskNote = if ($riskSignals.Count -gt 0) {
                " Risk signals: $($riskSignals -join '; ')."
            } else { "" }

            $lowActNote = if ($isLowActivity) {
                " Low activity profile -- the E5 compliance premium may not be warranted for this user."
            } else { "" }

            $rec = [Recommendation]::new()
            $rec.Tag        = 'PURVIEW_UNDERUTILIZED'
            $rec.Category   = 'Compliance Posture Review'
            $rec.Text       = "No proactive compliance configured (0 DLP, 0 labels, 0 retention).$profileNote$riskNote$usageWarning$lowActNote Do not downgrade to E3 based solely on compliance telemetry -- verify the user does not rely on other E5 workloads (Power BI Pro, Teams Phone, Defender P2/Entra P2) or reactive tools (eDiscovery/Audit Premium)."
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

                # Per-user gap signals: what E5 workloads this user generates that aren't covered
                $gapNotes = [System.Collections.Generic.List[string]]::new()
                if ($ctx.TeamsChatMsg -gt 0) {
                    [void]$gapNotes.Add("This user sent $($ctx.TeamsChatMsg) Teams Chat messages in the report period -- Teams Chat DLP (E5-exclusive) is not deployed")
                }
                if ($totalExtShared -gt 5) {
                    [void]$gapNotes.Add("$totalExtShared files were shared externally -- Information Protection labeling (E5) may be relevant")
                }
                $gapNote = if ($gapNotes.Count -gt 0) { " $($gapNotes -join '. ')." } else { "" }

                $rec = [Recommendation]::new()
                $rec.Tag        = 'PURVIEW_DLP_OVERLAP'
                $rec.Category   = 'Compliance Posture Review'
                $rec.Text       = "Tenant-wide DLP policies are active for $e3Workloads, but these workloads are included in E3 licenses. No tenant-wide Teams Chat or Endpoint DLP policies were detected -- these are the premium workloads that justify E5 Compliance.$gapNote Other E5-exclusive compliance features (eDiscovery Premium, Insider Risk Management, Advanced Audit) may be worth verifying; if not in use, an E3 license with standard DLP may be sufficient."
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
                $rec.Tier       = 3
                $rec.Priority   = 285
                $rec.Savings    = 0

                $actContext = if ($actProfile.Count -gt 0) { " User activity in report period: $($actProfile -join ', ')." } else { "" }

                if ($compData.DlpHasE5Any) {
                    # E5-exclusive workloads (Teams/Endpoint) are targeted but scoped to specific groups
                    $e5Scoped = if ($compData.DlpE5ScopedWorkloads) { $compData.DlpE5ScopedWorkloads } else { "Teams Chat/Endpoint DLP" }
                    $e3Scoped = if ($compData.DlpE3ScopedWorkloads) { $compData.DlpE3ScopedWorkloads } else { "" }
                    $allScoped = @($e5Scoped, $e3Scoped) | Where-Object { $_ } | ForEach-Object { $_ -split ', ' } | Select-Object -Unique
                    $rec.Text       = "The tenant has $($compData.DlpPolicyCount) DLP policies targeting $($allScoped -join ', '), but all are scoped to specific groups or sites (none are tenant-wide). E5-exclusive workloads ($e5Scoped) require E5 licensing for users in scope.$actContext This is a tenant-level observation -- the LOA cannot determine whether this specific user is included in the scoped policy groups. Verifying DLP group membership in the Microsoft Purview compliance portal before any license changes is advisable."
                    $rec.Confidence = 'Review'
                } elseif ($compData.DlpHasE3Any) {
                    # Only E3-level workloads (Exchange/SharePoint/OneDrive) -- no Teams or Endpoint DLP
                    $e3Scoped = if ($compData.DlpE3ScopedWorkloads) { $compData.DlpE3ScopedWorkloads } else { "Exchange/SharePoint/OneDrive" }
                    $rec.Text       = "$($compData.DlpPolicyCount) DLP policies target only E3-level workloads ($e3Scoped) and all are scoped to specific groups or sites. No Teams Chat or Endpoint DLP policies detected -- these are the E5-exclusive workloads that justify the compliance premium.$actContext E5-exclusive features (eDiscovery Premium, Insider Risk, Advanced Audit) may be worth verifying for this user -- if not in use, E3 with standard DLP may be sufficient."
                    $rec.Confidence = 'Review'
                } else {
                    # Policies exist but no recognizable workload locations (edge case)
                    $rec.Text       = "$($compData.DlpPolicyCount) DLP policies exist but none are deployed tenant-wide and no standard workload locations were detected.$actContext Reviewing DLP policy scope to confirm this user is covered may be appropriate -- whether the E5 compliance premium is justified may warrant further assessment."
                    $rec.Confidence = 'Review'
                }
                return $rec
            }
        }

        # DLP count is 0 but labels or retention exist -- partial Purview deployment
        # This is an edge case: has labels/retention but zero DLP. Not necessarily a problem.
        return $null
    }
}
