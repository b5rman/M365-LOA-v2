# 174-PowerBiPpuAccessReview.ps1 - Power BI Pro holder with confirmed use of Premium Per User content
#
# The follow-up to audit finding 34. 177 accuses an account with NO live Power BI Pro; this
# file looks at the account that HAS one. Premium Per User content needs a Premium Per User
# licence from every consumer (Learn, service-premium-per-user-faq), and Power BI Pro alone
# does not open it. So a Pro holder whose confirmed activity points at such content, and for
# whom the audit finds no Premium Per User entitlement, is worth a look.
#
# IT IS A REVIEW, NOT A COMPLIANCE GAP, AND IT BOOKS NOTHING. The service enforces the rule
# when the content is opened: a Pro holder is offered a trial there (Learn,
# powerbi-implementation-planning-subscriptions-licenses-trials). A confirmed event therefore
# has ordinary explanations the audit cannot tell apart -- a running trial, a licence that
# changed since, a workspace that was in another mode on the day. Three different clocks
# meet on this card: the event is from the log's window, the workspace mode and the licence
# assignment are today's. Together they justify checking continued access. They do not prove
# a past breach or an amount owed. Hence Savings 0, ComplianceCost 0, Confidence Review,
# RemediationIneligible, no FlaggedSkus, and a category of its own so the account is never
# counted among the confirmed licensing gaps.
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
# THE ADD-ON FIGURE IS PROSE AND CONDITIONAL, never a booked amount. It is the catalogue's
# price for the step-up on a Power BI Pro licence the account KEEPS, and this file runs
# before most scenarios that could take that licence away. So the card is born without the
# figure and hands the priced wording to Complete-LoaPbiPpuAccessReview, which the engine
# calls after every scenario has run and which shows it only where a Pro base survives.
#
# Priority 174 puts this file ahead of 176 (the card itself is emitted at the deferred 9999), which then drops its own Premium Per User
# blocker for the workspaces named in Metadata.CoveredPpuWorkspaceIds and keeps every other
# blocker. 176 reads the card from priorResults, never a prediction that it will fire.
@{
    Tag = 'PBI_PPU_ACCESS_REVIEW'; Category = 'Power BI PPU Access Review'; Tier = 2; Confidence = 'Review'; Priority = 174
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
            $directVerb174 = if ($evidence174.DirectWorkspaceCount -eq 1) { 'requires' } else { 'require' }
            $parts174.Add("That includes confirmed use of content in $(Get-LoaCountPhrase -Count $evidence174.DirectWorkspaceCount -Singular 'workspace') that currently $directVerb174 Premium Per User: $directList174.")
        }
        if ($evidence174.HasModel) {
            $modelList174 = & $joinNames174 $evidence174.ModelWorkspaceNames $evidence174.ModelWorkspaceCount
            $modelLead174 = if ($evidence174.HasDirect) { 'It also includes' } else { 'That includes' }
            $parts174.Add("$modelLead174 a confirmed report view whose data model currently sits in a Premium Per User workspace: $modelList174.")
        }

        if ($licChanged174) {
            $parts174.Add("This account currently has Power BI Pro and no Premium Per User license, and its licenses changed during the period.")
        } else {
            $parts174.Add("This account has Power BI Pro and no Premium Per User license.")
        }
        $parts174.Add("The assessment could not confirm ongoing Premium Per User access.")
        $parts174.Add("A trial, a license change or a workspace change since those events may explain the activity.")
        $parts174.Add("Consider checking whether continued access is needed and which entitlement covers it.")

        # Tenant capacity is evidence about the tenant, not about this content: the report
        # AND its data model would both have to sit there, so the alternative is named with
        # its condition and never as free.
        if ($hasCapacity174) {
            $parts174.Add("Alternatively, moving that content together with its data model to F64+ or Premium capacity removes the per-user requirement; such a move has its own cost and refresh steps.")
        }
        if (-not $complete174) {
            $parts174.Add("The activity log was only partly read; the events above are real, the count may be low.")
        }

        # The estimate. Read from the catalogue once; an unpriced add-on is named as such and
        # never shown as free. The figure is NOT in the chip form and is not a booked amount.
        $addonAnnual174 = [math]::Round((Get-SkuMonthlyPrice 'PBI_PREMIUM_PER_USER_ADDON') * 12, 2)
        $pricedText174 = ''
        if ($addonAnnual174 -gt 0) {
            $eur174 = [char]0x20AC
            $pricedParts174 = [System.Collections.Generic.List[string]]::new($parts174)
            $pricedParts174.Add("If a step-up is needed and Power BI Pro is retained, the Premium Per User add-on would cost about $eur174$($addonAnnual174.ToString('N2', [cultureinfo]::InvariantCulture)) per year at the configured price.")
            $pricedParts174.Add("This estimate is not included in compliance costs.")
            $pricedText174 = ($pricedParts174 -join ' ')
            # The wording the card keeps unless the post-pass shows a Pro base survives.
            $parts174.Add("No add-on estimate is shown, because another assessment may change this account's Power BI Pro license.")
        } else {
            $parts174.Add("The current price list does not provide a price for the Premium Per User add-on.")
        }

        $rec = [Recommendation]::new()
        $rec.Tag        = 'PBI_PPU_ACCESS_REVIEW'
        $rec.Category   = 'Power BI PPU Access Review'
        $rec.Text       = ($parts174 -join ' ')
        $rec.Savings    = 0
        $rec.ComplianceCost = 0
        $rec.Confidence = 'Review'
        $rec.Tier       = 2
        # The scenario runs at 174 (ahead of 176); the CARD sits in the deferred group, like 155's
        # advisory: it books nothing, so it never takes a row's primary category, tier or confidence
        # from a co-fired finding, and stays the primary one where it fires alone.
        $rec.Priority   = 9999
        # A review of evidence, so no remediation package may act on it (R1), priced or not.
        $rec.Metadata['RemediationIneligible'] = $true
        # What 176 stands down on: the workspaces this card's CONFIRMED evidence names.
        $rec.Metadata['CoveredPpuWorkspaceIds'] = [string[]]@($evidence174.WorkspaceIds)
        if (-not [string]::IsNullOrWhiteSpace($pricedText174)) {
            $rec.Metadata['PpuReviewPricedText'] = $pricedText174
            $rec.Metadata['PpuReviewBaseSkus'] = [string[]]@($base174.BaseSkus)
        }
        if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Days=$days174; Complete=$complete174 } }
        # No FlaggedSkus BY DESIGN (160:209 rule): this card books nothing and claims no SKU.
        return $rec
    }
}
