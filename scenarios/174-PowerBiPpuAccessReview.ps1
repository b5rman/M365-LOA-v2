# 174-PowerBiPpuAccessReview.ps1 - Power BI Pro holder with confirmed use of Premium Per User content
#
# The follow-up to audit finding 34. 177 accuses an account with NO live Power BI Pro; this
# file looks at the account that HAS one. Premium Per User content needs a Premium Per User
# licence from every consumer (Learn, service-premium-per-user-faq), and Power BI Pro alone
# does not open it. So a Pro holder whose confirmed activity points at such content, and for
# whom the audit finds no Premium Per User entitlement, is worth a look.
#
# IT CARRIES AN ESTIMATED COMPLIANCE COST, NOT A PROVEN GAP (owner decision, December 2026).
# The estimate is what continued access would cost with the Premium Per User add-on on top of
# the Power BI Pro licence the account keeps. The service enforces the rule when the content
# is opened: a Pro holder is offered a trial there (Learn,
# powerbi-implementation-planning-subscriptions-licenses-trials). A confirmed event therefore
# has ordinary explanations the audit cannot tell apart -- a running trial, a licence that
# changed since, a workspace that was in another mode on the day. Three different clocks
# meet on this card: the event is from the log's window, the workspace mode and the licence
# assignment are today's. Hence Confidence is never above Medium, the card says what it could
# not confirm, Savings is always 0, there are no FlaggedSkus, and the category is its own.
#
# EVIDENCE is the collector's Get-PbiPpuAccessEvidence, the one predicate 176 also reads:
#   direct  a CONFIRMED viewer or author event in a workspace the inventory resolves as
#           Premium Per User;
#   model   a CONFIRMED report view whose data model sits in such a workspace, wherever the
#           report itself lives (F64+ capacity included).
# An event of unreadable status confirms neither (the IsSuccess rule of finding 34), and a
# model is confirmed only by the row that names it.
#
# ENTITLEMENT is Get-LoaPbiProBaseState, and only 'LivePro' reaches the card. A full Premium
# Per User licence or the add-on belongs to 175 and 178. The trial SKU is excluded: the
# partnumber says neither that a trial runs nor what it grants today. An unknown paid bundle
# and a switched-off plan that cannot be attributed are silent. A single bundled Pro that is
# switched off stays 177's.
#
# THE FIGURE IS DECIDED LAST. The add-on only means something on top of a Power BI Pro licence
# the account KEEPS, and this file runs before most scenarios that could take that licence
# away. So the card is born withheld (Review, both amounts 0, RemediationIneligible) and hands
# its typed inputs to Complete-LoaPbiPpuAccessReview in Metadata.PpuReview. The engine calls
# that once every scenario has run; it books the amount only where a Pro base survives. A run
# that never reaches it prints and books nothing. An unpriced add-on hands over nothing.
#
# Priority 174 puts this file ahead of 176 (the card itself is emitted at the deferred 9999), which then drops its own Premium Per User
# blocker for the workspaces named in Metadata.CoveredPpuWorkspaceIds and keeps every other
# blocker. 176 reads the card from priorResults, never a prediction that it will fire.
@{
    Tag = 'PBI_PPU_ACCESS_REVIEW'; Category = 'Power BI PPU Access Review'; Tier = 3; Confidence = 'Review'; Priority = 174
    DependsOn = @('PbiActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        # -- population gates (177's list) -------------------------------------------------
        if (-not $ctx.IsAccountEnabled) { return $null }
        if (-not $ctx.IsLicensed) { return $null }
        if ($ctx.IsRoomOrEquipment -or $ctx.IsPhoneResource -or $ctx.IsSharedMailbox) { return $null }
        if ($ctx.IsGuest) { return $null }
        # A seat another assessment already claims for full removal will hold no Power BI
        # Pro to step up from. Savings-aware: a removal held at EUR 0 is not a claim.
        if (Test-AnyFullRemovalClaimed $priorResults) { return $null }

        # -- the evidence -------------------------------------------------------------------
        $pbiProfile174 = $null
        if ($null -ne $tenant -and $tenant.ContainsKey('PbiActivityProfile') -and $tenant.PbiActivityProfile -and
            $tenant.PbiActivityProfile.ContainsKey($ctx.UPN)) {
            $pbiProfile174 = $tenant.PbiActivityProfile[$ctx.UPN]
        }
        if ($null -eq $pbiProfile174) { return $null }

        $wsMap174 = $null
        if ($null -ne $tenant -and $tenant.ContainsKey('PbiWorkspaceMap') -and $tenant.PbiWorkspaceMap) { $wsMap174 = $tenant.PbiWorkspaceMap }
        $dsMap174 = $null
        if ($null -ne $tenant -and $tenant.ContainsKey('PbiDatasetMap') -and $tenant.PbiDatasetMap) { $dsMap174 = $tenant.PbiDatasetMap }
        $evidence174 = Get-PbiPpuAccessEvidence -UserProfile $pbiProfile174 -WorkspaceMap $wsMap174 -DatasetMap $dsMap174
        if (-not $evidence174.HasEvidence) { return $null }

        # -- the entitlement ----------------------------------------------------------------
        $skuData174 = if ($null -ne $tenant -and $tenant.ContainsKey('SkuData')) { $tenant.SkuData } else { $null }
        $disabled174 = $null
        if ($null -ne $tenant -and $tenant.ContainsKey('UserDisabledPlansMap') -and $tenant.UserDisabledPlansMap -and
            $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) {
            $disabled174 = $tenant.UserDisabledPlansMap[$ctx.UPN]
        }
        $base174 = Get-LoaPbiProBaseState -SkuList @($ctx.SkuList) -SkuData $skuData174 -DisabledPlans $disabled174
        if ($base174.State -ne 'LivePro') { return $null }

        # -- window and completeness (177's reads) ------------------------------------------
        $days174 = 27
        if ($null -ne $tenant -and $tenant.ContainsKey('PbiActivityWindowDays')) {
            $parsed174 = 0
            if ([int]::TryParse("$($tenant.PbiActivityWindowDays)", [ref]$parsed174) -and $parsed174 -ge 1) { $days174 = $parsed174 }
        }
        $complete174 = $null -ne $tenant -and $tenant.ContainsKey('PbiActivityComplete') -and ($tenant.PbiActivityComplete -eq $true)
        $hasCapacity174 = $null -ne $tenant -and $tenant.ContainsKey('HasQualifyingPbiCapacity') -and ($tenant.HasQualifyingPbiCapacity -eq $true)

        # Licence change inside the window: 177's parse verbatim (the UTC calendar date the
        # field already is; never .ToUniversalTime()).
        $licChanged174 = $false
        if (-not [string]::IsNullOrWhiteSpace([string]$ctx.LastLicenseChange)) {
            $licDate174 = [datetime]::MinValue
            $licStyles174 = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
            if ([datetime]::TryParse([string]$ctx.LastLicenseChange, [System.Globalization.CultureInfo]::InvariantCulture, $licStyles174, [ref]$licDate174)) {
                if ($licDate174 -ge [datetime]::UtcNow.AddDays(-$days174)) { $licChanged174 = $true }
            }
        }

        # -- the card -----------------------------------------------------------------------
        # Short sentences, one fact each, capital first and period last (the bullet splitter).
        $facts174 = Get-PbiSharedConsumptionFacts -UserProfile $pbiProfile174 -WorkspaceMap $wsMap174
        $events174 = [int]$facts174.ConsumptionEventCount

        $joinNames174 = {
            param([string[]]$Names, [int]$Count)
            $items = @($Names)
            if ($Count -gt $items.Count) { $items = @($items) + @("$($Count - $items.Count) more") }
            if ($items.Count -eq 0) { return '' }
            if ($items.Count -eq 1) { return "$($items[0])" }
            if ($items.Count -eq 2) { return "$($items[0]) and $($items[1])" }
            return (@($items[0..($items.Count - 2)]) -join ', ') + " and $($items[-1])"
        }

        $parts174 = [System.Collections.Generic.List[string]]::new()
        $parts174.Add("This account recorded $(Get-LoaCountPhrase -Count $events174 -Singular 'Power BI event') in the last $days174 days.")
        if ($evidence174.HasDirect) {
            $directList174 = & $joinNames174 $evidence174.DirectWorkspaceNames $evidence174.DirectWorkspaceCount
            $directWhere174 = if ($evidence174.DirectWorkspaceCount -eq 1) { 'a workspace that currently requires' } else { "$(Get-LoaCountPhrase -Count $evidence174.DirectWorkspaceCount -Singular 'workspace') that currently require" }
            $parts174.Add("The activity log records Power BI use in $directWhere174 Premium Per User: $directList174.")
        }
        if ($evidence174.HasModel) {
            $modelList174 = & $joinNames174 $evidence174.ModelWorkspaceNames $evidence174.ModelWorkspaceCount
            $modelLead174 = if ($evidence174.HasDirect) { 'It also records' } else { 'The activity log records' }
            $parts174.Add("$modelLead174 a report view whose underlying data model is currently in a Premium Per User workspace: $modelList174.")
        }

        if ($licChanged174) {
            $parts174.Add("This account currently has Power BI Pro and no Premium Per User license, and its licenses changed during the period.")
        } else {
            $parts174.Add("This account has Power BI Pro and no Premium Per User license.")
        }
        $parts174.Add("The assessment could not confirm ongoing Premium Per User access.")
        $parts174.Add("A trial or a change in licensing or workspace configuration may explain the activity.")
        $parts174.Add("Consider checking whether continued access is needed and what entitlement covers it.")

        # Tenant capacity is evidence about the tenant, not about this content: the report
        # AND its data model would both have to sit there, so the alternative is named with
        # its condition and never as free.
        if ($hasCapacity174) {
            $parts174.Add("Alternatively, moving that content together with its data model to F64+ or Premium capacity removes the per-user requirement; such a move has its own cost and refresh steps.")
        }
        if (-not $complete174) {
            $parts174.Add("The activity log was only partly read; the events above are real, the count may be low.")
        }

        # The estimate, read from the catalogue once. An unpriced add-on is named as such and
        # never shown as free, and the full licence is no fallback: this account has its Pro base.
        $addonAnnual174 = [decimal][math]::Round((Get-SkuMonthlyPrice 'PBI_PREMIUM_PER_USER_ADDON') * 12, 2)
        $lead174 = $parts174 -join ' '
        $withheld174 = if ($addonAnnual174 -gt 0) {
            # The wording the card keeps unless the final check shows a Pro base survives.
            'The assessment could not confirm that a qualifying Power BI Pro license would remain after the proposed changes.'
        } else {
            'The current price list does not provide an add-on price.'
        }

        $rec = [Recommendation]::new()
        $rec.Tag        = 'PBI_PPU_ACCESS_REVIEW'
        $rec.Category   = 'Power BI PPU Access Review'
        $rec.Text       = "$lead174 $withheld174"
        $rec.Savings    = 0
        $rec.ComplianceCost = 0
        $rec.Confidence = 'Review'
        $rec.Tier       = 2
        # The scenario runs at 174 (ahead of 176); the CARD sits in the deferred group, like 155's
        # advisory. Its cost is conditional on a check the reader still has to make, so it never takes
        # a row's primary category from a co-fired finding, and stays the primary one where it fires alone.
        $rec.Priority   = 9999
        # Provisional: withheld evidence joins no remediation package. The final check lifts it with the amount.
        $rec.Metadata['RemediationIneligible'] = $true
        # What 176 stands down on: the workspaces this card's CONFIRMED evidence names.
        $rec.Metadata['CoveredPpuWorkspaceIds'] = [string[]]@($evidence174.WorkspaceIds)
        if ($addonAnnual174 -gt 0) {
            $rec.Metadata['PpuReview'] = @{
                AnnualCost     = $addonAnnual174
                BaseSkus       = [string[]]@($base174.BaseSkus)
                Complete       = [bool]$complete174
                LicenseChanged = [bool]$licChanged174
                Lead           = $lead174
            }
        }
        if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Days=$days174; Complete=$complete174 } }
        # No FlaggedSkus BY DESIGN: this card proposes no removal and claims no SKU.
        return $rec
    }
}
