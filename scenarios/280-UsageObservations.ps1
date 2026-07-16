# 280-UsageObservations.ps1 - Per-workload usage observations for non-suite users
# Source: M365-LOA.ps1 lines 6040-6111
# Informational notes for standalone license users with low usage or unusual patterns.
# Only emits for non-suite users where the observation leads to a concrete standalone action.
# Suite users are excluded because you cannot remove a single workload from a suite.
@{
    Tag = 'USAGE_OBSERVATION'; Category = 'Usage Observation'; Tier = 2; Confidence = 'Review'; Priority = 280
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        # Admin identities don't fit any of this scenario's productivity-user heuristics:
        # NO_APP_CLIENT (admins use admin portals, not Outlook desktop), LOW_EXCHANGE /
        # LOW_TEAMS (admin accounts aren't used for normal email/Teams volume), and
        # WEB_MOBILE_ONLY (admin licensing isn't right-sized on a "web vs desktop"
        # axis). The earlier identity-only guard only caught admins with zero paid
        # non-identity SKUs; admins on EXCHANGESTANDARD etc. slipped through.
        if ($ctx.IsAdmin) { return $null }
        # Kiosk-shape accounts (covered by 028-DeviceAccount) have no productivity
        # workload entitlement; per-workload usage observations do not apply.
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }
        # Suppress when a higher-priority sign-in / activity rec already classifies
        # the user. Workload observations like LOW_EXCHANGE / NO_APP_CLIENT become
        # tautological when the headline rec already says 'never signed in / dormant /
        # no activity / disabled' -- the absence of activity is the reason the
        # headline rec fires. Stacking three more recs on top is noise for the
        # consultant.
        # DORMANT_ADMIN / AUTOMATION_ACCOUNT included: 040 emits these INSTEAD OF
        # plain DORMANT for those sub-cases, so the DORMANT key alone misses them.
        if ($priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('DISABLED_ACCOUNT') -or
            $priorResults.ContainsKey('STALE_SIGNIN')) { return $null }

        # Only fire for non-suite (standalone) licenses where per-workload notes are actionable
        $suiteIncludes = if ($tenant -and $tenant.SkuData) { $tenant.SkuData.SuiteIncludes } else { @{} }
        $isSuiteLicense = @($ctx.SkuList | Where-Object { $suiteIncludes.ContainsKey($_) }).Count -gt 0
        if ($isSuiteLicense) { return $null }

        # Identity-only license suppression
        $identityOnlySkus = [System.Collections.Generic.HashSet[string]]::new(
            [string[]]@('AAD_PREMIUM','AAD_PREMIUM_P2','ENTRA_ID_GOVERNANCE','ENTRA_SUITE',
                        'EMS','EMSPREMIUM','IDENTITY_THREAT_PROTECTION','IDENTITY_THREAT_PROTECTION_FOR_EMS_E5'),
            [StringComparer]::OrdinalIgnoreCase)
        # HashSet fallback via New-Object, not [Type]::new() -- see 100-CopilotAdoption.ps1's
        # CopilotQualifyingSkus fallback for the PowerShell 7.6.2 quirk this avoids.
        $freeSkuSet = if ($tenant -and $tenant.SkuData) { $tenant.SkuData.FreeSkuSet } else { New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase) }
        $paidNonIdentitySkus = @($ctx.SkuList | Where-Object { -not $identityOnlySkus.Contains($_) -and -not $freeSkuSet.Contains($_) })
        $isIdentityOnly = ($paidNonIdentitySkus.Count -eq 0 -and ($ctx.IsAdmin -or $ctx.PimEligibleRoles -or $ctx.PimActiveRoles))
        if ($isIdentityOnly) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # No desktop apps but has desktop entitlement
        $hasDesktopEntitlement = $false
        if ($tenant -and $tenant.SkuData -and $tenant.SkuData.ContainsKey('PlanCapabilities')) {
            foreach ($sku in $ctx.SkuList) {
                $caps = if ($tenant.SkuData.PlanCapabilities.ContainsKey($sku)) { $tenant.SkuData.PlanCapabilities[$sku] } else { $null }
                if ($caps -and $caps.ContainsKey('DesktopApps') -and $caps['DesktopApps'] -eq $true) {
                    $hasDesktopEntitlement = $true; break
                }
            }
        }

        if (-not $ctx.UsesDesktop -and -not $ctx.UsesWeb -and -not $ctx.UsesMobile -and
            $ctx.ActiveUser -and $ctx.HasAnyActivity -and -not $isIdentityOnly) {
            # RC2 (finding #90): UsesDesktop/UsesWeb/UsesMobile are derived solely from the
            # m365AppDetail report, which is NOT covered by this scenario's
            # DependsOn=ActivityData token -- if that report failed, all three flags read
            # false for every user and this branch would assert a confirmed "no app activity"
            # zero on unmeasured data. M365AppUsageData (Helpers.psm1 Get-AvailableDataTokens)
            # surfaces whether that specific report actually downloaded.
            $m365AppMeasured = $tenant -and ($tenant.AvailableData -contains 'M365AppUsageData')
            $rec = [Recommendation]::new()
            $rec.Tag = 'NO_APP_CLIENT'; $rec.Category = 'Usage Observation'
            if ($m365AppMeasured) {
                $rec.Text = "No M365 desktop, web, or mobile app activity detected - workload activity (email, Teams, OneDrive, SharePoint) may be occurring via delegated access, forwarding, or background sync."
            } else {
                $rec.Text = "M365 desktop/web/mobile app usage could not be measured this run (the M365 Apps usage report was unavailable), even though other workload activity (email, Teams, OneDrive, SharePoint) was detected -- verify actual app usage before treating this as delegated access, forwarding, or background sync."
            }
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $results.Add($rec)
        } elseif ($ctx.NoDesktopApps -and $hasDesktopEntitlement) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'WEB_MOBILE_ONLY'; $rec.Category = 'Usage Observation'
            $rec.Text = "No desktop apps used - uses web/mobile only. A web-only license may be sufficient."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $results.Add($rec)
        }

        # Low workload-specific activity
        if ($ctx.EmailIntensity -eq "Low" -and $ctx.HasExchangeEntitlement -and $ctx.Email) {
            $mbNote = if ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -ge 100) {
                " but mailbox contains $([math]::Round($ctx.MailboxSizeMB / 1024, 1)) GB of data"
            } else { "" }
            $rec = [Recommendation]::new()
            $rec.Tag = 'LOW_EXCHANGE'; $rec.Category = 'Usage Observation'
            $rec.Text = "Low Exchange activity ($($ctx.EmailSend) sent, $($ctx.EmailReceive) received)$mbNote. The current Exchange plan may be worth reviewing."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($ctx.TeamsIntensity -eq "Low" -and $ctx.HasTeamsEntitlement -and $ctx.Teams) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'LOW_TEAMS'; $rec.Category = 'Usage Observation'
            $rec.Text = "Low Teams activity ($($ctx.TeamsTotal) actions). A full Teams license may not be needed."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
