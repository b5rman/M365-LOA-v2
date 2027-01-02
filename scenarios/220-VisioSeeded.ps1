# 220-VisioSeeded.ps1 - Visio Plan 1 redundant with seeded Visio in M365
# Source: M365-LOA.ps1 lines 4815-4829
@{
    Tag = 'VISIO_SEEDED'; Category = 'Visio Overlap'; Tier = 2; Confidence = 'Medium'; Priority = 220
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer to 010 when it claimed this account for license removal (not SHARED_MAILBOX_HOLD).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Suppress if already flagged for removal/right-sizing by a Tier 1 finding -- a
        # dormant/no-activity/never-signed-in user already recommended for full license
        # removal must not also get a "keep the suite, drop Visio" contradictory rec.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if ((Test-DormancyRemovalPresent $priorResults -HoldSafe) -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }
        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up; found in round 1):
        # 130 books this whole stack, Visio included, against one Exchange plan, so a Visio
        # reclaim beside it books euros that replacement already counts -- Visio Plan 1 beside
        # Business Standard on a POP3-only account using Office on the web (so 095 leaves the
        # Visio licence unclaimed) read 162.48 + 51.60 on a 204.48 stack. Savings-aware.
        if (Test-LegacyServiceReplacementBooked $priorResults) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135's Mail
        # Contact conversion frees this whole stack, Visio included, so a Visio reclaim beside it
        # books euros the conversion already counts. Savings-aware.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-ForwardingReclaimBooked $priorResults -HoldSafe) { return $null }
        # GUEST_REVIEW (2026-10-05, the stand-downs beside a booked guest review): 125's guest review
        # books replacing this whole stack, Visio included, and runs first; its increment arm stamps
        # no FlaggedSkus, so nothing nets it here. A Visio reclaim beside it counted the same euros
        # again -- Visio Plan 1 beside Business Standard on an active licensed guest read 162.48 +
        # 51.60 on a 204.48 stack (52 sweep seats). Savings-aware: beside a guest review that books
        # nothing (an unpriced or dearer replacement, or licences another card already claims) the
        # card stays live.
        if ($priorResults.ContainsKey('GUEST_REVIEW') -and
            (@($priorResults['GUEST_REVIEW'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        # SHARED_MAILBOX and SHARED_MBX_CANDIDATE (2026-10-05, found by the same-seat guard on this
        # round's Visio stack): 020's shared-mailbox removal and 030/040's conversion to a shared
        # mailbox each take this whole stack away, Visio included, and neither is in the list above
        # (030 and 040 emit the conversion INSTEAD of their dormancy tags). Beside 020's Tier-2 arm,
        # which keeps a Defender for Office 365 P1 add-on, the reclaim counted the same euros again:
        # 183.72 + 51.60 on a 204.48 stack. Savings-aware: the 240 idiom for the first, Helpers'
        # default reading for the second (a hedged or blocked conversion claims nothing).
        if ($priorResults.ContainsKey('SHARED_MAILBOX') -and
            (@($priorResults['SHARED_MAILBOX'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        if (Test-SharedMbxConversionClaimed $priorResults) { return $null }

        $visioSku220 = $ctx.SkuList | Where-Object { (Get-LoaCommercialSku -Sku $_) -eq 'VISIOONLINE_PLAN1' } | Select-Object -First 1
        if (-not $visioSku220) { return $null }

        # Single-claimant: 095-Shelfware (Priority 95) may already have claimed the
        # Plan-1's full annual cost as zero-activity INACTIVE_ADDON, and 070 may have
        # claimed it as DUPLICATE (FlaggedSkus names it in both cases). Firing the
        # seeded-overlap rec on top would claim the same euros a second time.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('INACTIVE_ADDON', 'DUPLICATE', 'DUPLICATE_REVIEW', 'NON_HUMAN_ADDON', 'NON_HUMAN_PREMIUM') -Sku $visioSku220 -HoldSafe) { return $null }

        # Broader canonical set: any Microsoft 365 commercial subscription ships the seeded
        # "Visio in Microsoft 365" web app (learn.microsoft.com/microsoft-365/admin/activity-reports/visio-activity),
        # not just the core E3/E5 suites -- includes EEA no-Teams, F-series, and Business variants.
        $visioSeededSuites = if ($tenant -and $tenant.SkuData -and $tenant.SkuData.VisioSeededSuites) {
            $tenant.SkuData.VisioSeededSuites
        } else {
            @("SPE_E3","SPE_E5","ENTERPRISEPACK","ENTERPRISEPREMIUM","STANDARDPACK")
        }
        $hasSeededSuite = @($ctx.SkuList | Where-Object { $_ -in $visioSeededSuites }).Count -gt 0
        if (-not $hasSeededSuite) { return $null }
        if ($ctx.SPViewed -ge 5) { return $null }  # Likely active Visio user

        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        $visioCost = Get-SkuMonthlyPrice $visioSku220
        $visioAnnual = [math]::Round($visioCost * 12, 2)

        # RC2 (finding #74): SPViewed is the SharePoint activity report's "Viewed Or Edited
        # File Count" (any file type, SharePoint sites only) -- it cannot see Visio for the
        # web diagrams saved to OneDrive for Business (per Microsoft's Visio service
        # description, web diagrams save to "SharePoint or OneDrive for Business"). A
        # genuinely active Plan-1 user working out of OneDrive would show "low SharePoint
        # activity" and get flagged for full-cost reclaim with no caveat. This tool collects
        # no dedicated Visio activity report either (see 095-Shelfware's identical blind
        # spot). Demote to Review and name the gap; Savings stays visible (a real,
        # SKU-priced delta -- not a structurally unverifiable premise like the EXO-
        # connection-state class of RC2 fixes).
        $rec = [Recommendation]::new()
        # Task S5: the blind-spot clause was a 45-word run-on hanging off the evidence
        # sentence. Split into evidence / blind spot / verify -- every RC2 fact kept
        # (OneDrive-hosted diagrams, the SharePoint-only count, the admin-center check),
        # and the savings sentence stays LAST so extractAmount still chips it.
        # THREE states of the SharePoint count, and "Low SharePoint activity (0 files ...)" was the
        # right words for only the first: the file count is 0 both when the account's row of the
        # SharePoint activity report reads 0 and when the report has no row for the account at all
        # (UserContext starts the counters at 0 and fills them only "if ($sp)"). A positive count
        # keeps the old words; a zero from the account's own row says nothing was viewed or edited; an
        # absent row says only that the report holds no row, and draws no conclusion from it (the repo
        # reads that case two ways -- a user absent from a report that DID load is a measured zero, and
        # UserContext stamps the SharePointActivity marker for the same case -- so the card claims
        # neither). With no count in the lead, the OneDrive sentence says "a SharePoint-only count"
        # rather than "this" one. Text only: the figure, tier and confidence are set below and do not
        # read this. The money sentence stays LAST (its chip).
        $spRowAbsent220 = ($ctx.SPViewed -le 0) -and (Test-ActivityReportRowAbsent -Ctx $ctx -Source SharePoint)
        $spLead220 = if ($ctx.SPViewed -gt 0) {
            "Low SharePoint activity ($(Get-LoaCountPhrase -Count $ctx.SPViewed -Singular 'file') in the last $rpDays days) suggests the seeded web app may be sufficient."
        } elseif ($spRowAbsent220) {
            'The SharePoint activity report holds no row for this account.'
        } else {
            "No SharePoint files were viewed or edited in the last $rpDays days, which suggests the seeded web app may be sufficient."
        }
        $spCountWord220 = if ($spRowAbsent220) { 'a' } else { 'this' }
        $rec.Text = "Visio Plan 1 ($([char]0x20AC)$($visioCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo) alongside a Microsoft 365 suite that already includes the 'Visio in Microsoft 365' web app. $spLead220 Actual Visio usage is not measured by the reports this tool collects -- web diagrams can also save to OneDrive, which $spCountWord220 SharePoint-only count does not cover. Confirm via the Visio activity report in the admin center before acting. Annual savings: $([char]0x20AC)$($visioAnnual.ToString('N2', [cultureinfo]::InvariantCulture))"
        $rec.Savings = $visioAnnual; $rec.Confidence = 'Review'; $rec.Tier = 2
        return $rec
    }
}
