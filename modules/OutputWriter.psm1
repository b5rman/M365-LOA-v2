# OutputWriter.psm1 - CSV output generation for M365-LOA v0.8
# Produces M365_LicenseOptimization, M365_SkuInventory, M365_LicenseGroups,
# and M365_ServicePlanDetail CSV files matching the monolith's column contract.

using module .\Classes.psm1

# Winner selection (lowest Priority, first-encountered wins ties) lives in Helpers.psm1's
# exported Get-WinningRecommendation -- the canonical single implementation shared with
# ScenarioEngine's Get-PrimaryCategory. Normally it resolves through the session state
# exactly like Get-CopilotActiveApps (PR #52): the orchestrator and every test file import
# Helpers first. The guard below covers a STANDALONE import of this module (ExcelWriter's
# PR #95 idiom), and unlike ExcelWriter's it DOES use -Force: a session holding a stale
# pre-v0.9.138 Helpers (loaded, but without Get-WinningRecommendation) makes a plain
# Import-Module a no-op, leaving Build-UserRow broken for every row. -Force is safe HERE
# because this branch only executes when the loaded Helpers provably lacks the function --
# an orchestrator run force-imports a fresh Helpers before this module, so its logging
# state is never reset by this guard. Still never -Global.
# The guard names EVERY Helpers function this module calls that a stale Helpers can lack: Get-WinningRecommendation (v0.9.138),
# Test-SkuIsTenantLevel (Export-SkuInventoryCsv prices a tenant-level subscription on its units, 2026-10-12), Get-SkuRetiredDate
# (Export-SkuInventoryCsv writes the Retired column, 2026-10-13) and Test-HoldsCopilotLicence (Build-UserRow blanks the Copilot
# audit-log columns of an account that holds no Copilot licence, 2026-10-19), Get-LoaPaidPool (Export-SkuInventoryCsv writes the
# paid/trial split) and Get-LoaHoldEvidenceLabel (Build-UserRow writes the Mailbox Hold Evidence column, 2026-11-29),
# Get-LoaSharedActivationEvidenceLabel (the Shared Computer Activation Evidence column, 2027-01-01). A session that
# holds a Helpers from before any one of them has the earlier ones, and a guard that names fewer would let it through to a call that
# does not exist.
if (-not (Get-Command Get-WinningRecommendation -ErrorAction SilentlyContinue) -or -not (Get-Command Test-SkuIsTenantLevel -ErrorAction SilentlyContinue) -or -not (Get-Command Get-SkuRetiredDate -ErrorAction SilentlyContinue) -or -not (Get-Command Test-HoldsCopilotLicence -ErrorAction SilentlyContinue) -or -not (Get-Command Get-LoaPaidPool -ErrorAction SilentlyContinue) -or -not (Get-Command Get-LoaHoldEvidenceLabel -ErrorAction SilentlyContinue) -or -not (Get-Command Get-LoaCaEvidenceView -ErrorAction SilentlyContinue) -or -not (Get-Command Get-LoaSharedActivationEvidenceLabel -ErrorAction SilentlyContinue)) {
    if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
        Import-LoaMemoryModule 'modules/Helpers.psm1'
    } else {
        Import-Module "$PSScriptRoot\Helpers.psm1" -Force -DisableNameChecking
    }
}

function Build-UserRow {
    <#
    .SYNOPSIS
        Builds a PSCustomObject row for a single user (M365_LicenseOptimization CSV).
    .PARAMETER Context
        The [UserContext] for this user.
    .PARAMETER Recommendations
        Array of [Recommendation] objects from Invoke-Scenarios.
    .PARAMETER PrimaryCategory
        The winning category from Get-PrimaryCategory.
    .PARAMETER SkuInventoryData
        Hashtable from Get-TenantSkuInventory (for Cloud PC lookups, trial flags, etc.).
    .PARAMETER ReportPeriod
        Graph usage report period the orchestrator was run with (D7/D30/D90/D180). Currently
        UNUSED inside this function and retained only for call-site compatibility (the
        orchestrator passes it). It used to drive a 'Cloud PC Total Hours (Nd)' column header,
        which BF-172 removed: the aggregated Cloud PC connection report is requested with
        select/top/skip only -- no timespan filter -- so its hours follow neither -ReportPeriod
        nor any window this tool chooses, and a period-derived label asserted otherwise.
        Optional -- defaults to 'D90'.
    .OUTPUTS
        PSCustomObject with all 129 CSV columns (column 94 is 'All Tags', column 95 is 'Assessment Tier', columns 96-97 are 'CA Policy Scope' / 'DLP User Scope', column 98 is 'Savings Breakdown', column 99 is 'Mailbox Location', columns 100-103 are 'Power BI Role' / 'Power BI Events' / 'Power BI Last Activity' / 'Power BI Clients', column 104 is 'Power BI Entitlement', column 105 is 'Guest Invitation', column 106 is 'Archive Size (MB)', column 107 is 'Unassessed Licence Cost (EUR)', column 108 is 'Unassessed Licence Claimed (EUR)', columns 109-121 are the thirteen audit-log evidence columns, 'Power Apps Launches' to 'Copilot Other Interactions', column 122 is 'Microsoft First-Party Agent Interactions', column 123 is 'Remediation Ineligible Tags', column 124 is 'Mailbox Hold Evidence', column 125 is 'Telephone Activity Evidence', column 126 is 'Copilot Plan Evidence', column 127 is 'Azure Virtual Desktop Evidence', column 128 is 'Booked Move Plans' and column 129 is 'Shared Computer Activation Evidence').
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][UserContext]$Context,
        [Parameter()][Recommendation[]]$Recommendations,
        [Parameter()][string]$PrimaryCategory,
        [Parameter()][hashtable]$SkuInventoryData = @{},
        [Parameter()][string]$ReportPeriod = 'D90',
        [Parameter()][hashtable]$ComplianceData = @{}
    )

    $ctx = $Context
    $caView = Get-LoaCaEvidenceView $ctx
    $missingText = $ctx.MissingDataSourcesStr
    if ($caView.Source -eq 'Mapped' -and $missingText) {
        # Downstream CSV readers cannot recover missing general/risk evidence
        # from a scoped marker. Validate the final string after DLP stamping.
        $tokens = @($missingText -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Unique)
        foreach ($kind in 'General','Risk') {
            if ("EntraCAScoped$kind" -cin $tokens -and "EntraCA$kind" -cnotin $tokens -and
                [string]::IsNullOrWhiteSpace($caView[$kind].Labels)) {
                throw "Incomplete scoped $kind evidence at CSV export."
            }
        }
        $missingText = $tokens -join '; '
    }
    $upn = $ctx.UPN

    # -- Assessment text (pipe-joined) --
    # Text and tags must stay 1:1 by position: the heatmap/remediation renderers split
    # 'Assessment' on ' | ' and 'All Tags' on ';' and zip them pairwise. Both joins
    # therefore draw from the SAME Tag-filtered array -- a rec with an empty Tag
    # (impossible after ScenarioEngine's Tag backfill, but not enforced at this boundary)
    # must drop from BOTH columns or neither, never shift the alignment.
    $taggedRecs = @(if ($Recommendations) { $Recommendations | Where-Object { $_.Tag } })
    $recommendationText = if ($taggedRecs.Count -gt 0) {
        ($taggedRecs | ForEach-Object { $_.Text }) -join " | "
    } elseif (@($ctx.SkuList | Where-Object { $_ -and $_ -ne '[UNLICENSED]' -and $_ -ne '[NOT IN DIRECTORY]' }).Count -eq 0) {
        # An account with no licence has nothing to assess. The licensed sentence below read as a
        # statement about it -- "active user" on a sign-in-blocked account (2026-10-01).
        if ($ctx.IsAccountEnabled) { "No Findings - no license assigned." } else { "No Findings - sign-in blocked and no license assigned." }
    } else {
        "No Findings - active user with matching license profile."
    }

    # -- Winning recommendation (lowest Priority, same rule as Get-PrimaryCategory) --
    # Shared by primaryTier and recConfidence below -- both read a property off the
    # SAME winning rec, so compute it once here rather than re-deriving it twice.
    $winningRec = Get-WinningRecommendation -Recommendations $Recommendations

    # -- Primary recommendation Tier --
    # Carried in the CSV so post-processors (heatmap auto-tile) render a category under its
    # actual Tier instead of a hardcoded default -- eliminates the auto-tile drift class
    # where Tier-1/Tier-3 categories without a predefined tile rendered as Tier 2 (crit gap 2).
    $primaryTier = if ($winningRec) { $winningRec.Tier } else { '' }

    # -- Estimated savings (Tier-1 MAX/supersede override, or sum of Tier 2 partials) --
    $userEstimatedSavings = [decimal]0
    $userEstimatedCompCost = [decimal]0
    $userTier1Savings = $false
    [decimal]$userNoActRightsizeSave = -1  # -1 = not set; 0 = explicitly no savings; >0 = right-size amount
    $hasNoActRightsizeMeta = $false
    # The Dynamics 365 cost a sign-in route CLAIMED into the figure (Metadata.ClaimsUnassessedCost on a Tier-1 rec, Helpers'
    # Add-UnassessedLicenceClaim): it lifts the cap below by exactly that amount and is column 108. 0 when no Tier-1 rec claims one.
    [decimal]$claimedUnassessed = 0

    if ($Recommendations) {
        foreach ($rec in $Recommendations) {
            if ($rec.Tier -le 2) { $userEstimatedSavings += $rec.Savings }
            $userEstimatedCompCost += $rec.ComplianceCost
        }
        # Track NO ACTIVITY right-sizing savings (CPC->E3 or standard->E1+compliance).
        # The WINNING (lowest-Priority) rec AMONG THOSE CARRYING THIS METADATA KEY wins --
        # today only 050 sets it, but a second scenario adopting the key must not silently
        # regress to last-writer-wins (same shared helper as primaryTier/recConfidence above).
        # Tier-1 carriers ONLY (review round before the run-20260903_135829 PR): the hatch exists
        # to force an exact figure for 050's own TIER-1 card. Since that PR, 050's released
        # Cloud PC arm carries an exact-zero hatch at TIER 2 (kept as the right-size marker;
        # Test-AnyFullRemovalClaimed already reads a Savings-0 card as a non-claim); if any OTHER
        # Tier-1 rec co-fires on that seat -- 125-GuestReview on a licensed guest is the one
        # reachable case -- an unfiltered read would let the Tier-2 hatch zero that Tier-1
        # figure and 150's Cloud PC figure with it. Every other carrier is Tier 1 today, so
        # this filter changes nothing else.
        $noActRecs = @($Recommendations | Where-Object { $_.Tier -eq 1 -and $_.Metadata -and $_.Metadata.ContainsKey('NoActRightsizeSave') })
        $hasNoActRightsizeMeta = $noActRecs.Count -gt 0
        if ($hasNoActRightsizeMeta) {
            $noActWinner = Get-WinningRecommendation -Recommendations $noActRecs
            $userNoActRightsizeSave = [decimal]$noActWinner.Metadata['NoActRightsizeSave']
        }
        # Detect Tier 1 via structured Recommendation.Tier property
        $tier1Recs = @($Recommendations | Where-Object { $_.Tier -eq 1 })
        if ($tier1Recs.Count -gt 0) {
            $userTier1Savings = $true
        }
        # Tier 1 override (CONVENTION, D5 2026-07-21): a Tier-1 rec's explicitly positive
        # .Savings is honored VERBATIM; a Savings of 0/unset gets the full-removal fallback
        # of the user's AnnualCost. The booked figure is the MAX across all Tier-1 recs and
        # SUPERSEDES (replaces, never adds to) any co-fired Tier-2 delta already summed above --
        # a Tier-1 full removal absorbs those deltas. NoActRightsizeSave remains 050-NoActivity's
        # only way to force an EXACT figure (incl. exact 0) for a Tier-1 rec, and takes priority.
        #
        # KNOWN LIMITATION: a Tier-1 rec whose netted figure computes to exactly 0 is
        # indistinguishable here from "unset" and falls back to full AnnualCost (0 is ambiguous).
        # A scenario needing an exact-zero Tier-1 must use Tier 2 or the NoActRightsizeSave hatch.
        # The supersede semantic is correct while every Tier-1 branch is a full removal; a future
        # PARTIAL Tier-1 figure meant to coexist additively with unrelated Tier-2 recs would need
        # this revisited.
        #
        # CONVENTION (2026-09, tracker 2026-09-01-tier1-supersede-vs-partial-claim): a Tier-1 rec
        # with Savings > 0 and NO Metadata.FlaggedSkus claims the WHOLE paid stack, never nothing.
        # That is what makes the supersede above safe to read as "this row's other deltas are
        # already inside this figure". A Tier-1 rec carrying Metadata.NoActRightsizeSave is an
        # exact PARTIAL figure and sits OUTSIDE the convention: it names a delta, not a SKU, and
        # the hatch above is how it says so. The Tier-2 whole-stack netted arms (020:166, 010:822,
        # 030:793, 040:860, 125:251 -- each AnnualCost minus a retained add-on) are deliberately
        # unstamped and not covered by the convention either; being Tier 2 they never reach this
        # override at all.
        # Nothing READS the convention here yet -- the resolver still asks only about Tier and
        # Savings. It exists so that the producers which now stamp their whole-stack arms
        # (010/020/030/040/050/091/125/275) carry the fact a partial-claim-aware resolver would
        # need, and so a future arm booking a partial Tier-1 figure has a written rule telling it
        # to name its SKUs rather than inherit "the whole stack" by silence.
        #
        # Metadata.HoldBlocked (2026-10-09 hold ruling): a Tier-1 rec stamped Metadata.HoldBlocked books its
        # figure but waits on a litigation hold; Helpers' claim helpers and its two netting helpers (Get-PriorClaimedSkus,
        # Test-SkuClaimedByPrior) release hold-safe consumers on it.
        #
        # Metadata.ClaimsUnassessedCost (2026-10-12, the second owner decision of the day): a Tier-1 rec whose removal rests on
        # sign-in evidence alone (010 disabled, 030 never signed in, 040 dormant; Helpers' Add-UnassessedLicenceClaim) adds the
        # price of the Dynamics 365 app licences the account holds to its OWN figure (Savings = AnnualCost + that cost, explicit,
        # because a Tier-1 Savings of 0 is the AnnualCost fallback below) and names them in its FlaggedSkus on top of the whole
        # paid stack (never INSTEAD of it: a Tier-1 stamp that named only the Dynamics part number would narrow the claim to it
        # and release every consumer of the Microsoft 365 licences). AnnualCost does not hold that cost, so the cap below gains
        # exactly the marker's amount: the ceiling is AnnualCost + the MAX marker over the Tier-1 recs, in the branch that books
        # the Tier-1 MAX (a seat whose figure is the right-size hatch books the hatch figure, and a claim is not in it). The
        # per-user cost column stays the assessable cost; column 107 keeps the Dynamics cost (it is still in the spend) and
        # column 108 is the part of it the row books.
        #
        # THE ROW TOTAL IS IMMUNE TO A STAMP, BY CONSTRUCTION, and that is worth stating plainly
        # because adding stamps is otherwise easy to read as a money change. A stamp exists only
        # where a Tier-1 rec booked more than 0, and the MAX below then REPLACES the Tier<=2 sum,
        # so a row carrying a stamped producer is always resolved FROM that producer -- whatever
        # a downstream consumer did with its own figure never reaches this total. What a stamp
        # DOES change is the CONSUMER's own card figure and its 'Savings Breakdown' slice, always
        # downward: a Get-PriorClaimedSkus consumer that nets against the recorded claim books
        # less than it would have, so the breakdown stops summing past the row it belongs to.
        # Seven such shapes are measured and pinned in tests/Scenarios.Tests.ps1 (the two
        # Tier-1 stamping Describes at the end of that file) and disclosed in the release note.
        if ($userTier1Savings) {
            if ($userNoActRightsizeSave -gt 0) {
                $userEstimatedSavings = $userNoActRightsizeSave
            } elseif ($hasNoActRightsizeMeta -and $userNoActRightsizeSave -eq 0) {
                $userEstimatedSavings = 0
            } else {
                $userEstimatedSavings = [decimal]0
                foreach ($t1 in $tier1Recs) {
                    $t1Figure = if ($t1.Savings -gt 0) { [decimal]$t1.Savings } else { [decimal]$ctx.AnnualCost }
                    if ($t1Figure -gt $userEstimatedSavings) { $userEstimatedSavings = $t1Figure }
                    # The claim marker: the MAX over the Tier-1 recs. A value that is not a number claims nothing.
                    if ($t1.Metadata -and $t1.Metadata.ContainsKey('ClaimsUnassessedCost')) {
                        [decimal]$t1Claim = 0
                        try { $t1Claim = [math]::Round([decimal]$t1.Metadata['ClaimsUnassessedCost'], 2) } catch { $t1Claim = 0 }
                        if ($t1Claim -gt $claimedUnassessed) { $claimedUnassessed = $t1Claim }
                    }
                }
            }
        }
    }
    # Cap savings at annual cost (multiple Tier 2 recs can't exceed total license cost).
    # Applied unconditionally (not gated on AnnualCost -gt 0) so a user whose AnnualCost
    # resolves to exactly 0 (e.g. every SKU maps to an unknown/zero list price) still gets
    # savings clamped to 0 rather than bypassing the cap entirely -- prevents a row that
    # displays €0.00 annual cost from also displaying nonzero estimated savings.
    # Max(0, ...) guards the theoretical case where $userEstimatedSavings itself is negative.
    # NOTE: zero MUST be [decimal] -- a bare int 0 lets the .NET binder pick Math.Max(int, int)
    # and silently truncate the decimal result to a whole euro.
    # The ceiling is the ASSESSABLE AnnualCost plus the Dynamics 365 cost a Tier-1 sign-in route claimed ($claimedUnassessed, 0 on every
    # other row), because AnnualCost does not hold that cost: on a Dynamics-only account the ceiling would otherwise be 0 and the claim
    # would vanish here. Nothing else raises it, so every Tier-2 sum and every unclaimed Tier-1 figure is capped exactly as before.
    $capCeiling = [decimal]$ctx.AnnualCost + $claimedUnassessed
    $userEstimatedSavings = [math]::Max([decimal]0, [math]::Min($userEstimatedSavings, $capCeiling))
    $userEstimatedSavings  = [math]::Round($userEstimatedSavings, 2)
    $userEstimatedCompCost = [math]::Round($userEstimatedCompCost, 2)

    # -- Recommendation confidence (winning rec's confidence -- same $winningRec as primaryTier above) --
    $recConfidence = if ($winningRec) { $winningRec.Confidence } else { "" }

    # -- All fired recommendation tags (for heatmap secondary category bubbles) --
    # Drawn from the same $taggedRecs array as the pipe-joined text above (1:1 contract).
    $allRecTags = if ($taggedRecs.Count -gt 0) {
        ($taggedRecs | ForEach-Object { $_.Tag }) -join "; "
    } else { "" }

    # Savings Breakdown (col 98, 2026-07-24 PR A): per-rec tag=amount pairs for recs that
    # book their own Savings > 0, All Tags order. RAW figures -- pre-cap, pre-Tier-1-override
    # (an attribution hint for RemediationEngine/consumers, NOT a reconciling partition).
    # Iterates $taggedRecs (not $Recommendations) -- same alignment reason as :57-61.
    $savingsBreakdown = (@($taggedRecs | Where-Object { $_.Savings -gt 0 } | ForEach-Object {
        '{0}={1}' -f $_.Tag, ([decimal]$_.Savings).ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture)
    }) -join ';')

    # Booked Move Plans (col 128, register item 22): the plan each booked card moves the account to, TAG=PARTNUMBER. Only cards that state
    # the plan themselves are listed (050 as RightSizeTargetSku, 080 and 081 as PlanTargetSku); a card that books nothing names no plan here.
    $bookedMovePlans = (@($taggedRecs | Where-Object { $_.Savings -gt 0 -and $null -ne $_.Metadata } | ForEach-Object {
        $plan = @("$($_.Metadata['PlanTargetSku'])", "$($_.Metadata['RightSizeTargetSku'])" | Where-Object { $_ }) | Select-Object -First 1
        if ($plan) { '{0}={1}' -f $_.Tag, $plan }
    }) -join ';')

    # Remediation Ineligible Tags (col 123, audit finding 01): the tags whose cards on THIS row are advisories no
    # remediation package may act on (Metadata.RemediationIneligible). Decided per tag from the cards themselves: a tag is
    # listed only when every card carrying it is marked and none books savings or compliance cost, so a priced variant
    # or an unmarked card sharing the tag keeps its routing. Finding 36 and register item 40: a move held over shared computer activation,
    # Azure Virtual Desktop or Exchange DLP is what the package would carry out, so the unmarked EUR 0 add-on card that 260 writes beside it
    # does not keep the account in. Distinct tags in All Tags order; blank = no exclusion.
    $ineligibleTags = (@($taggedRecs | ForEach-Object { $_.Tag } | Select-Object -Unique | Where-Object {
        $tag = $_
        $moveHeld = @($taggedRecs | Where-Object { $_.Tag -eq $tag -and $null -ne $_.Metadata -and
            ($_.Metadata['SharedActivationBlockedSkus'] -or $_.Metadata['AvdRightsBlockedSkus'] -or $_.Metadata['ExchangeDlpBlockedSkus']) }).Count -gt 0
        @($taggedRecs | Where-Object {
            $_.Tag -eq $tag -and ((-not $moveHeld -and ($null -eq $_.Metadata -or $_.Metadata['RemediationIneligible'] -ne $true)) -or $_.Savings -gt 0 -or $_.ComplianceCost -gt 0)
        }).Count -eq 0
    }) -join '; ')

    # -- Copilot active apps --
    $copilotActiveApps = ""
    $copilotLastActivity = ""
    if ($ctx.CopilotUsage) {
        $cu = $ctx.CopilotUsage
        $cpApps = @(Get-CopilotActiveApps -CopilotUsage $cu)
        $copilotActiveApps = if ($cpApps.Count -gt 0) { $cpApps -join "; " } else { "" }
        $copilotLastActivity = if ($cu.'Last Activity Date') { $cu.'Last Activity Date' } else { "" }
    }

    # -- Security & Compliance posture --
    $caps = $ctx.Capabilities
    $securityLevel = "None"
    $complianceLevel = "None"
    if ($caps) {
        $hasAdvSec = ($caps.MdoP1 -or $caps.MdeP1 -or $caps.MdeP2OrBusiness -or $caps.Mdi -or $caps.MdcApps)
        $hasE5Sec  = ($caps.MdoP2 -and $caps.MdeP2OrBusiness -and $caps.Mdi -and $caps.MdcApps)
        # Both levels derive from SKU CAPABILITY -- what the licence entitles the account to
        # -- and never from deployed configuration. Run 20260831_081535 had 263 users reading
        # "Advanced" on a tenant with 0 DLP policies, 0 sensitivity labels and 0 retention
        # policies, with nothing anywhere to contradict it (285 is E5-gated and never fired).
        # The suffix stops the cell being read as a statement of coverage. 'None' stays
        # unsuffixed -- there is no entitlement to qualify.
        if ($hasE5Sec)  { $securityLevel = "E5-equivalent (entitlement)" }
        elseif ($hasAdvSec) { $securityLevel = "Advanced (entitlement)" }
        elseif ($caps.DefenderForO365 -or $caps.IntunePlan1) { $securityLevel = "Basic (entitlement)" }

        $hasAdvComp = ($caps.DLP -or $caps.AIPPlan1 -or $caps.eDiscoveryStandard)
        $hasE5Comp  = ($caps.eDiscoveryPremium -and $caps.AuditPremium -and $caps.InsiderRisk)
        if ($hasE5Comp) { $complianceLevel = "E5-equivalent (entitlement)" }
        elseif ($hasAdvComp) { $complianceLevel = "Advanced (entitlement)" }
        elseif ($caps.AuditStandard) { $complianceLevel = "Basic (entitlement)" }
    }

    # -- Last activity dates from ActiveUser report --
    $au = $ctx.ActiveUser

    # -- Cloud PC fields --
    $cpcType      = if ($SkuInventoryData.LkpCloudPcType -and $SkuInventoryData.LkpCloudPcType.ContainsKey($upn)) { $SkuInventoryData.LkpCloudPcType[$upn] } else { "" }

    # -- Cloud Licensing flags --
    # Note: no per-user trial flag here -- Graph does not attribute individual seat
    # assignments to specific subscriptions, so a per-user "is this seat a trial" claim
    # is unverifiable whenever a SKU has both trial and paid subscriptions active at once
    # (RC2). The correct, verifiable trial signal is the tenant/subscription-level one
    # already surfaced via SkuInventory's Cloud Licensing lifecycle map (SkuInventory CSV
    # 'Is Trial' column, heatmap SUB_ALERTS trial tier) -- that one describes a real
    # subscription object, not an inferred per-user attribution.
    $userCloudErrors = ""
    if ($SkuInventoryData.CloudLicensingLoaded -and $SkuInventoryData.ClAssignmentErrors) {
        $userId = if ($SkuInventoryData.UpnToId) { $SkuInventoryData.UpnToId[$upn] } else { $null }
        if ($userId -and $SkuInventoryData.ClAssignmentErrors.ContainsKey($userId)) {
            $userCloudErrors = ($SkuInventoryData.ClAssignmentErrors[$userId]) -join "; "
        }
    }

    # -- Disabled plans string --
    $disabledPlansStr = ""
    if ($SkuInventoryData.UserDisabledPlansMap -and $SkuInventoryData.UserDisabledPlansMap.ContainsKey($upn)) {
        $dp = $SkuInventoryData.UserDisabledPlansMap[$upn]
        if ($dp -and $dp.Count -gt 0) { $disabledPlansStr = ($dp | Sort-Object) -join "; " }
    }

    # -- DLP user scope string (from tenant ComplianceData; empty when the UPN has no scoped DLP policy) --
    # ComplianceData is passed by the orchestrator as $TenantContext.ComplianceData. Standalone/test
    # callers omit it -> @{} default -> empty column (a MEASURED zero; the ComplianceDLP token in
    # 'Missing Data Sources', stamped by the orchestrator, is what marks UNMEASURED -- contract 4c).
    # Shape: DlpUserScope[$upn] = @{ Policies = [List[string]]; Workloads = [HashSet[string]] }.
    $dlpUserScopeStr = ""
    if ($ComplianceData -and $ComplianceData.ContainsKey('DlpUserScope') -and
        $ComplianceData.DlpUserScope.ContainsKey($upn)) {
        $dlpInfo      = $ComplianceData.DlpUserScope[$upn]
        $dlpPolicies  = @($dlpInfo.Policies)  -join '; '
        $dlpWorkloads = @($dlpInfo.Workloads) -join ','
        $dlpUserScopeStr = "$dlpPolicies [$dlpWorkloads]"
    }

    # -- Microsoft 365 Copilot licence holder, ONCE per row (the seven Copilot audit-log columns at the end of the row read it) --
    # Test-HoldsCopilotLicence answers as scenario 100-CopilotAdoption does (its two canonical lists and its COPILOT residual) from the
    # module-scope catalogue Initialize-SkuData loaded. This module keeps no list of Copilot part numbers of its own: with no catalogue
    # loaded the answer is $false, and every doubt reads "not a holder", the direction that shows nothing.
    $holdsCopilot = [bool](Test-HoldsCopilotLicence -SkuList @($ctx.SkuList))

    # -- Build row --
    return [PSCustomObject]@{
        'User Principal Name'              = $upn
        'Display Name'                     = $ctx.DisplayName
        'Assigned Licenses'                = $ctx.AssignedSkus
        'License Friendly Names'           = $ctx.LicenseFriendly
        'License Assignment'               = $ctx.LicenseAssignmentPath
        'Overlapping Licenses'             = $ctx.OverlappingSkus
        'License Groups'                   = $ctx.LicenseGroups
        'License Errors'                   = $ctx.LicenseErrors
        'Last License Change'              = if ($ctx.LastLicenseChange) { $ctx.LastLicenseChange } else { "" }
        'Monthly License Cost (EUR)'       = $ctx.MonthlyCost
        # The ASSESSABLE cost: every held part number except a tenant-level subscription and a Dynamics 365
        # app licence (UserContext.psm1, "Per-user cost"). Every whole-account card books this figure and
        # every per-department table sums it. The Dynamics cost the audit counts but does not assess is in
        # column 107, 'Unassessed Licence Cost (EUR)'; the part of it a sign-in route claimed into the row's
        # savings is in column 108, 'Unassessed Licence Claimed (EUR)'.
        'Annual License Cost (EUR)'        = $ctx.AnnualCost
        'Department'                       = $ctx.Department
        'Company'                          = if ($ctx.UserObj -and $ctx.UserObj.CompanyName) { $ctx.UserObj.CompanyName } else { "" }
        'Country'                          = if ($ctx.UserObj -and $ctx.UserObj.Country) { $ctx.UserObj.Country } else { "" }
        'User Type'                        = $ctx.UserType
        'Account Enabled'                  = $ctx.IsAccountEnabled
        'Mailbox Type'                     = $ctx.MailboxType
        'Litigation Hold'                  = $ctx.IsLitigationHold
        'Admin Roles'                      = $ctx.AdminRoles
        'Admin Privilege Level'            = $ctx.AdminPrivilegeLevel
        'PIM Eligible Roles'               = $ctx.PimEligibleRoles
        'PIM Active Roles'                 = $ctx.PimActiveRoles
        'Risk-based CA Policies'           = $caView.Risk.Labels
        'MDO Policy Coverage'              = $ctx.MdoPolicyCoverage
        'Uses Desktop Apps'                = $ctx.UsesDesktop
        'No Desktop Apps'                  = $ctx.NoDesktopApps
        'Uses Mobile Only'                 = $ctx.UsesMobileOnly
        'Desktop Apps Used'                = ($ctx.DesktopApps | Sort-Object) -join ", "
        'Web Apps Used'                    = ($ctx.WebApps | Sort-Object) -join ", "
        'Mobile Apps Used'                 = ($ctx.MobileApps | Sort-Object) -join ", "
        'Activated Platforms'              = $ctx.ActivatedPlatforms
        'Activated Products'               = $ctx.ActivatedProducts
        'Exchange: Sent'                   = $ctx.EmailSend
        'Exchange: Received'               = $ctx.EmailReceive
        'Exchange: Read'                   = $ctx.EmailRead
        'Exchange Intensity'               = $ctx.EmailIntensity
        'Mailbox Size (MB)'                = $ctx.MailboxSizeMB
        'Mailbox Item Count'               = $ctx.MailboxItemCount
        'Has Archive Mailbox'              = $ctx.MailboxHasArchive
        'Email Clients Used'               = $ctx.EmailClientsStr
        'No Outlook Desktop'               = $ctx.NoOutlookDesktop
        'Teams: Team Chat'                 = $ctx.TeamsChatMsg
        'Teams: Private Chat'              = $ctx.TeamsPrivateMsg
        'Teams: Calls'                     = $ctx.TeamsCalls
        'Teams: Meetings'                  = $ctx.TeamsMeetings
        'Teams: Meetings Organized'        = $ctx.TeamsMeetingsOrganized
        'Teams Intensity'                  = $ctx.TeamsIntensity
        'Teams Platforms'                  = $ctx.TeamsPlatStr
        'Teams No Desktop'                 = $ctx.TeamsNoDesktop
        'OneDrive: Files'                  = $ctx.ODViewed
        'OneDrive: Synced'                 = $ctx.ODSynced
        'OneDrive: Shared'                 = $ctx.ODShared
        'OneDrive Intensity'               = $ctx.ODIntensity
        'OneDrive Storage (MB)'            = $ctx.ODStorageMB
        'OneDrive File Count'              = $ctx.ODFileCount
        'SharePoint: Files'                = $ctx.SPViewed
        'SharePoint: Shared'               = $ctx.SPShared
        'SharePoint: Pages'                = $ctx.SPPages
        'SharePoint Intensity'             = $ctx.SPIntensity
        'Exchange Last Activity'           = if ($au) { $au.'Exchange Last Activity Date' } else { "" }
        'OneDrive Last Activity'           = if ($au) { $au.'OneDrive Last Activity Date' } else { "" }
        'SharePoint Last Activity'         = if ($au) { $au.'SharePoint Last Activity Date' } else { "" }
        'Teams Last Activity'              = if ($au) { $au.'Teams Last Activity Date' } else { "" }
        'Has Exchange License'             = if ($au) { $au.'Has Exchange License' } else { "" }
        'Has Teams License'                = if ($au) { $au.'Has Teams License' } else { "" }
        'Has OneDrive License'             = if ($au) { $au.'Has OneDrive License' } else { "" }
        'Has SharePoint License'           = if ($au) { $au.'Has SharePoint License' } else { "" }
        'Last Sign-In'                     = $ctx.LastSignIn
        'Days Since Sign-In'               = $ctx.DaysSinceSignIn
        'Last Non-Interactive Sign-In'     = $ctx.LastNonInteractiveSignIn
        'Days Since Non-Interactive Sign-In' = $ctx.DaysSinceNonInteractive
        'Dormant Account'                  = $ctx.IsDormant
        'Cloud License Errors'             = $userCloudErrors
        'Has Unknown SKU'                  = $ctx.HasUnknownSku
        'Disabled Plans'                   = $disabledPlansStr
        'Missing Data Sources'             = $missingText
        'Copilot Active Apps'              = $copilotActiveApps
        'Copilot Last Activity'            = $copilotLastActivity
        'Cloud PC Type'                    = $cpcType
        # BF-172: static header, deliberately window-less. The aggregated Cloud PC connection
        # report carries no timespan filter, so no '(Nd)' suffix here could be true.
        'Cloud PC Total Hours'             = if ($null -ne $ctx.CpcUsageHours) { [math]::Round($ctx.CpcUsageHours, 1) } else { "" }
        'Cloud PC Days Since Sign-In'      = if ($null -ne $ctx.CpcDaysSinceSignIn) { $ctx.CpcDaysSinceSignIn } else { "" }
        'Cloud PC Last Active'             = if ($SkuInventoryData.LkpCloudPcLastActive -and $SkuInventoryData.LkpCloudPcLastActive.ContainsKey($upn)) { $SkuInventoryData.LkpCloudPcLastActive[$upn] } else { "" }
        'Cloud PC Device Name'             = if ($SkuInventoryData.LkpCloudPcDeviceName -and $SkuInventoryData.LkpCloudPcDeviceName.ContainsKey($upn)) { $SkuInventoryData.LkpCloudPcDeviceName[$upn] } else { "" }
        'Cloud PC Status'                  = $ctx.CpcStatus
        'Security Coverage'                = $securityLevel
        'Compliance Coverage'              = $complianceLevel
        'Archive Status'                   = $ctx.ArchiveStatus
        'Auto-Expanding Archive'           = $ctx.AutoExpandingArchive
        'Estimated Annual Savings (EUR)'   = $userEstimatedSavings
        'Estimated Compliance Cost (EUR)'  = $userEstimatedCompCost
        'Assessment'                       = $recommendationText
        'Assessment Category'              = if ($PrimaryCategory) { $PrimaryCategory } else { if ($ctx.IsLicensed) { "No Findings" } else { "Unlicensed" } }
        'Assessment Confidence'            = $recConfidence
        'All Tags'                         = $allRecTags
        'Assessment Tier'                  = $primaryTier
        'CA Policy Scope'                  = $caView.General.Labels
        'DLP User Scope'                   = $dlpUserScopeStr         # scoped DLP policies + workloads from tenant ComplianceData
        'Savings Breakdown'                = $savingsBreakdown        # per-rec TAG=amount pairs, Savings>0 only, All Tags order (raw, pre-cap/pre-Tier-1-override)
        # Where the mailbox lives: Cloud | OnPremises | None | Unknown (Helpers Get-LoaMailboxLocation).
        # Emitted UNCONDITIONALLY -- Export-LicenseOptimizationCsv derives the whole file's header
        # from row ZERO only, and the orchestrator sorts rows before export, so a conditional
        # property would silently vanish from the entire CSV depending on which row sorted first.
        # Needs no Missing-Data token: the unmeasured state is carried IN the value ('Unknown'),
        # unlike the empty-cell columns 96/97 which cannot express it.
        'Mailbox Location'                 = $ctx.MailboxLocation
        # Power BI activity evidence, columns 100-103 (PbiActivityCollection.psm1 ->
        # Invoke-M365LOA.ps1's per-user loop -> ctx). Emitted UNCONDITIONALLY for the same
        # reason as 'Mailbox Location' above: the header comes from row ZERO only, so a
        # conditional property would vanish from the whole CSV depending on which row sorted
        # first. Needs no Missing-Data token either -- the unmeasured state is carried IN the
        # values ('Unmeasured' for the role, '' for the count/date), and the distinction is
        # load-bearing: 'None' with an event count of 0 means the activity log was read END TO
        # END and this account did nothing in it, which is a finding, while 'Unmeasured' means
        # nobody looked -- or looked at only part of the log, since a truncated read proves
        # presence for whoever appears in it and absence for nobody (the orchestrator gates the
        # 'None'/0 stamp on PbiActivityComplete for exactly that reason, so this column's
        # measured-zero claim is only ever made about a COMPLETE log).
        # The count is SUCCESSFUL events only -- the collector drops a row whose
        # IsSuccess says the attempt failed -- so a 0 here is "nothing this account actually
        # did", which an account whose every attempt was REFUSED also reads as.
        'Power BI Role'                    = $ctx.PbiRole
        'Power BI Events'                  = $ctx.PbiEventCount
        'Power BI Last Activity'           = $ctx.PbiLastActivityUtc
        'Power BI Clients'                 = $ctx.PbiClients
        # Column 104: does the ACCOUNT hold Power BI Pro (or better) rights -- 'Yes' | 'No' |
        # 'Unknown', folded from the held stack by the orchestrator through Helpers'
        # Test-SkuGrantsPowerBiPro (the same three-state helper 177 accuses on). A LICENCE
        # fact, INDEPENDENT of the four activity columns above: it is what tells a measured
        # 'None'/0 on a Pro HOLDER (evidence 176 books a card on) from the same pair on an
        # account that holds no Power BI at all (evidence for nothing, and noise on the card).
        # Emitted UNCONDITIONALLY for the same reason as every column since 99 -- the CSV
        # header is derived from row ZERO only, so a conditional property vanishes from the
        # whole file depending on which row sorted first. Needs no Missing-Data token: the
        # undetermined state is carried IN the value ('Unknown'), and the difference from
        # 'No' is load-bearing -- 'No' is a determination the dashboards act on by hiding the
        # activity block, so an uncatalogued paid SKU must never read as one.
        'Power BI Entitlement'             = $ctx.PbiEntitlement
        # Column 105 (2026-09-07): how a GUEST came to be in the directory -- 'B2B invited'
        # (Graph creationType = 'Invitation', an external user from another organisation)
        # or 'Internal' (credentials in this tenant, or a member converted to Guest);
        # '' on every non-guest. A B2B-invited guest cannot be issued a token for Exchange
        # Online even when licensed (Learn), so 125-GuestReview prices no replacement
        # mailbox plan for one; this column is what makes that reviewable on the CSV.
        # Emitted UNCONDITIONALLY for the same reason as every column since 99 -- the CSV
        # header is derived from row ZERO only. Needs no Missing-Data token: a row the
        # collector could not read the property from reads 'Internal' (the conservative
        # direction, see Classes.psm1), never a fourth value.
        'Guest Invitation'                 = $(if ($ctx.IsGuest) { if ($ctx.IsB2BInvitedGuest) { 'B2B invited' } else { 'Internal' } } else { '' })
        # Column 106: exact EXO archive used size in MB. Unconditional because the export
        # header is derived from row zero; a trimmed/pre-field context remains an unknown
        # empty cell, while decimal zero is preserved as a measured reading.
        'Archive Size (MB)'                = $(if ($ctx.PSObject.Properties['ArchiveSizeMB']) { $ctx.ArchiveSizeMB } else { $null })
        # Column 107: the yearly price of the Dynamics 365 app licences the account holds, which the audit
        # counts in spend and never assesses (it collects no Dynamics usage; Test-SkuIsUnassessedApp). 0 on
        # an account that holds none. Emitted UNCONDITIONALLY for the same reason as every column since 99
        # -- the CSV header is derived from row ZERO only. Needs no Missing-Data token: a zero is a
        # determination (no such licence held), never an unmeasured value.
        'Unassessed Licence Cost (EUR)'    = $ctx.UnassessedAnnualCost
        # Column 108: the part of column 107 the row BOOKS -- the Dynamics 365 cost a Tier-1 sign-in route claimed into the figure
        # (Metadata.ClaimsUnassessedCost, see the KNOWN LIMITATION block above), 0 on every other row. It is what lifts the cap, and
        # what the executive summary's Dynamics spend row reports as booked for removal. Emitted UNCONDITIONALLY for the same reason
        # as every column since 99 -- the CSV header is derived from row ZERO only. Needs no Missing-Data token: a zero is a
        # determination (no claim on this row), never an unmeasured value.
        'Unassessed Licence Claimed (EUR)' = $claimedUnassessed
        # Columns 109-121 (2026-10-19, audit-log collector PR 1): the Purview unified audit log evidence, stamped on the context by Helpers'
        # Set-AuditLogContextFields from the collector's profile and read here through the context alone. Each cell is an [int] count, a UTC
        # ISO date text or the 'Teams 12; Word 3' host list, or '' when nothing was read. Emitted UNCONDITIONALLY for the same reason as every
        # column since 99: the CSV header is derived from row ZERO only, so a conditional column would vanish from the whole file depending on
        # which row sorted first. Each read is property-guarded like 'Archive Size (MB)' (a context from before the field reads '').
        # Needs no Missing-Data token: '' IS the unread state, and a 0 is a MEASURED zero, which the stamping writes only where
        # Test-AuditLogAbsenceMeasurable says the family may be read as measured. A blank must never be read as a zero.
        #
        # The first six (Power Apps, Power Automate, Copilot Studio agents) never depend on a licence. The last seven are the Microsoft 365
        # Copilot columns, surfaced for an account that HOLDS a Copilot licence only (design spec section 1): $holdsCopilot, computed once
        # above, blanks them for every other account WHATEVER the context holds, so an observed positive on an account without the licence
        # reaches no column. The context's CopilotLastInteractionUtc has NO column here: the plan names thirteen columns, and the
        # last-interaction date is not among them. Column 122, below the thirteen, is the fourteenth (the Copilot identity fix, 2026-10-24).
        'Power Apps Launches'              = $(if ($ctx.PSObject.Properties['PpAppLaunches']) { $ctx.PpAppLaunches } else { '' })
        'Power Apps Distinct'              = $(if ($ctx.PSObject.Properties['PpAppsDistinct']) { $ctx.PpAppsDistinct } else { '' })
        'Power Apps Last Launch'           = $(if ($ctx.PSObject.Properties['PpAppLastLaunchUtc']) { $ctx.PpAppLastLaunchUtc } else { '' })
        'Flow Authoring Events'            = $(if ($ctx.PSObject.Properties['PpFlowAuthoringEvents']) { $ctx.PpFlowAuthoringEvents } else { '' })
        'Agent Interactions'               = $(if ($ctx.PSObject.Properties['PpAgentInteractions']) { $ctx.PpAgentInteractions } else { '' })
        'Agent Authoring Events'           = $(if ($ctx.PSObject.Properties['PpAgentAuthoringEvents']) { $ctx.PpAgentAuthoringEvents } else { '' })
        'Copilot Interactions'             = $(if ($holdsCopilot -and $ctx.PSObject.Properties['CopilotInteractions']) { $ctx.CopilotInteractions } else { '' })
        'Copilot Prompts'                  = $(if ($holdsCopilot -and $ctx.PSObject.Properties['CopilotPrompts']) { $ctx.CopilotPrompts } else { '' })
        'Copilot Days Active'              = $(if ($holdsCopilot -and $ctx.PSObject.Properties['CopilotDaysActive']) { $ctx.CopilotDaysActive } else { '' })
        'Copilot Hosts'                    = $(if ($holdsCopilot -and $ctx.PSObject.Properties['CopilotHosts']) { $ctx.CopilotHosts } else { '' })
        'Copilot Grounded Interactions'    = $(if ($holdsCopilot -and $ctx.PSObject.Properties['CopilotGroundedInteractions']) { $ctx.CopilotGroundedInteractions } else { '' })
        'Copilot Plugins Enabled'          = $(if ($holdsCopilot -and $ctx.PSObject.Properties['CopilotPluginsEnabled']) { $ctx.CopilotPluginsEnabled } else { '' })
        'Copilot Other Interactions'       = $(if ($holdsCopilot -and $ctx.PSObject.Properties['CopilotOtherInteractions']) { $ctx.CopilotOtherInteractions } else { '' })
        # Column 122 (2026-10-24, the Copilot identity fix; owner decisions ID-8 and DC): interactions with the agents Microsoft ships inside its own apps
        # (identity MicrosoftAgent.*), stamped by the same Set-AuditLogContextFields. Emitted UNCONDITIONALLY for the same reason as every column since 99 (the
        # CSV header is derived from row zero only) and written for EVERY account, like 'Agent Interactions' and unlike the seven Copilot columns above: an
        # interaction with a first-party agent is workload activity, not a Microsoft 365 Copilot licence fact, so it does NOT read $holdsCopilot and a positive
        # on an account without the licence reaches this column. Property-guarded like the thirteen above (a context from before the field reads '').
        # Needs no Missing-Data token: '' IS the unread state, and a 0 is a MEASURED zero. The customer workbook leaves the column out.
        'Microsoft First-Party Agent Interactions' = $(if ($ctx.PSObject.Properties['MicrosoftAgentInteractions']) { $ctx.MicrosoftAgentInteractions } else { '' })
        # Column 123 (audit finding 01): the routing marker the remediation post-processors read after Import-Csv (see
        # $ineligibleTags above). A TEXT list of tag names, never a Boolean. Emitted UNCONDITIONALLY for the same reason as
        # every column since 99 (the header comes from row zero only). A CSV without the column keeps the earlier routing.
        'Remediation Ineligible Tags'      = $ineligibleTags
        # Column 124 (hold-wording follow-up, owner decision 2026-11-28): what the evidence behind the 'Litigation Hold' cell
        # showed, which is True for ANY marker (Helpers Get-LoaHoldEvidenceLabel; TargetLicense reads these exact strings).
        # Emitted UNCONDITIONALLY for the same reason as every column since 99 (the header comes from row zero only). Needs no
        # Missing-Data token: '' IS the not-collected state. The customer workbook KEEPS it: it explains 'Litigation Hold'.
        'Mailbox Hold Evidence'            = Get-LoaHoldEvidenceLabel -Ctx $ctx
        # Column 125 (audit finding 32, owner decision 2026-12-15): what the PSTN and Direct Routing logs show for this account.
        # TargetLicense reads the exact strings; a blank cell is never a measured zero.
        'Telephone Activity Evidence'      = $ctx.TelephoneActivityEvidence
        # Column 126 (audit finding 31, owner decision 2026-12-16): the recent Copilot use a smaller plan must fit, with what could not
        # be read. TargetLicense reads it back (ConvertFrom-LoaCopilotPlanEvidence). The customer workbook leaves it out.
        'Copilot Plan Evidence'            = $ctx.CopilotPlanEvidence
        # Column 127 (owner decision 2026-12-20): what the run established about Azure Virtual Desktop in the tenant, the same on every
        # row. TargetLicense reads the exact strings (ConvertFrom-LoaAvdEvidenceLabel); a blank cell is unknown. Not in the customer workbook.
        'Azure Virtual Desktop Evidence'   = $ctx.AvdEvidence
        # Columns 128 and 129 (owner decision 2027-01-01): the plan each booked move goes to (see $bookedMovePlans above), and what the
        # activation report shows of shared computer activation ('Used', 'Not used', 'Unreadable'; '' = not measured). Both are for the
        # right-sizing view, which reads the export alone. Not in the customer workbook: the cards tell the customer.
        'Booked Move Plans'                = $bookedMovePlans
        'Shared Computer Activation Evidence' = Get-LoaSharedActivationEvidenceLabel -Ctx $ctx
    }
}

function Export-LicenseOptimizationCsv {
    <#
    .SYNOPSIS
        Writes the M365_LicenseOptimization CSV from accumulated user rows.
    .PARAMETER Rows
        Array of PSCustomObject rows (from Build-UserRow).
    .PARAMETER OutputFolder
        Output directory path.
    .PARAMETER Timestamp
        Timestamp string for filename (yyyyMMdd_HHmmss).
    .OUTPUTS
        Full path to the written CSV file.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][PSCustomObject[]]$Rows,
        [Parameter(Mandatory)][string]$OutputFolder,
        [Parameter()][string]$Timestamp = (Get-Date -Format 'yyyyMMdd_HHmmss')
    )

    if (-not (Test-Path $OutputFolder)) {
        New-Item -Path $OutputFolder -ItemType Directory -Force | Out-Null
    }

    $csvPath = Join-Path $OutputFolder "M365_LicenseOptimization_$Timestamp.csv"

    if ($Rows.Count -eq 0) {
        Write-Log "No user rows to export - empty CSV" -Level WARN
        Write-Warning "No user rows to export."
        return $null
    }

    # Use streaming writer for performance on large tenants
    $csvColumns = $Rows[0].PSObject.Properties.Name
    $headerLine = ($csvColumns | ForEach-Object { "`"$_`"" }) -join ','
    $writer = [System.IO.StreamWriter]::new($csvPath, $false, [System.Text.UTF8Encoding]::new($true))
    try {
        $writer.WriteLine($headerLine)
        foreach ($row in $Rows) {
            $writer.WriteLine((ConvertTo-CsvLine -Row $row -Columns $csvColumns))
        }
    } finally {
        $writer.Close()
    }

    Write-Log "M365_LicenseOptimization CSV written: $($Rows.Count) rows -> $csvPath"
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "  M365_LicenseOptimization: $($Rows.Count) users -> $csvPath"
    } else {
        Write-Host "  M365_LicenseOptimization: $($Rows.Count) users -> $csvPath" -ForegroundColor Green
    }
    return $csvPath
}

function Export-SkuInventoryCsv {
    <#
    .SYNOPSIS
        Writes the M365_SkuInventory CSV from tenant SKU data.
    .PARAMETER SubscribedSkus
        Array of subscribed SKU objects from Get-MgSubscribedSku.
    .PARAMETER SkuInventoryData
        Hashtable from Get-TenantSkuInventory.
    .PARAMETER OutputFolder
        Output directory path.
    .PARAMETER Timestamp
        Timestamp string for filename.
    .OUTPUTS
        Full path to the written CSV file.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][array]$SubscribedSkus,
        [Parameter(Mandatory)][hashtable]$SkuInventoryData,
        [Parameter(Mandatory)][string]$OutputFolder,
        [Parameter()][string]$Timestamp = (Get-Date -Format 'yyyyMMdd_HHmmss')
    )

    $csvPath = Join-Path $OutputFolder "M365_SkuInventory_$Timestamp.csv"
    $rows = foreach ($sku in $SubscribedSkus) {
        $partNum = $sku.SkuPartNumber
        $total   = $sku.PrepaidUnits.Enabled + $sku.PrepaidUnits.Warning
        $consumed = $sku.ConsumedUnits
        $available = $total - $consumed
        $price = Get-SkuMonthlyPrice $partNum
        # The date Microsoft stopped selling the licence, or $null (M365SkuData.json retiredSkus, via Helpers): the last column below.
        $retiredOn = Get-SkuRetiredDate -Sku $partNum
        # A TENANT-LEVEL subscription (Test-SkuIsTenantLevel: a GB of storage, a Dataverse capacity, one plan, a
        # pool of shared Cloud PCs) is BOUGHT, not assigned. Nobody consumes it, so price x consumed read 0.00
        # for a subscription the tenant pays for in full. Its yearly cost is the price x the units it holds; a
        # user-level subscription keeps price x consumed, the seats actually assigned.
        $costUnits = if (Test-SkuIsTenantLevel -Sku $partNum -SubscribedSkus @($sku)) { $total } else { $consumed }
        $subInfo = if ($SkuInventoryData.LkpSubscription -and $SkuInventoryData.LkpSubscription.ContainsKey($partNum)) { $SkuInventoryData.LkpSubscription[$partNum] } else { $null }
        # The paid/trial split the unassigned pool needs, as Get-LoaPaidPool reads it back from this file. Blank unless it is shown.
        $seatSplit = Get-LoaPaidPool -Total $total -Consumed $consumed -Subscription $subInfo
        $isSplit = $seatSplit.Split -eq 'Verified'
        $paidRenewal = ''
        if ($isSplit -and $seatSplit.PaidRenewal) {
            try { $paidRenewal = ([datetime]$seatSplit.PaidRenewal).ToString('dd/MM/yyyy', [System.Globalization.CultureInfo]::InvariantCulture) } catch { $paidRenewal = '' }
        }

        [PSCustomObject]@{
            'SkuPartNumber'          = $partNum
            'Friendly Name'          = Resolve-SkuFriendlyName $partNum
            'SkuId'                  = $sku.SkuId
            'AppliesTo'              = $sku.AppliesTo
            'CapabilityStatus'       = $sku.CapabilityStatus
            'Total'                  = $total
            'Warning'                = $sku.PrepaidUnits.Warning
            'Suspended'              = $sku.PrepaidUnits.Suspended
            'ConsumedUnits'          = $consumed
            'Available'              = $available
            'Monthly Unit Price (EUR)' = $price
            'Annual Total Cost (EUR)' = [math]::Round($price * 12 * $costUnits, 2)
            'Subscription Status'    = if ($subInfo) { $subInfo.Status } else { "" }
            'Next Lifecycle Date'    = if ($subInfo -and $subInfo.NextLifecycle) { try { ([datetime]$subInfo.NextLifecycle).ToString("dd/MM/yyyy") } catch { $subInfo.NextLifecycle } } else { "" }
            'Days Until Expiry'      = if ($subInfo -and $subInfo.NextLifecycle) { try { [int]((Get-Date $subInfo.NextLifecycle) - (Get-Date)).TotalDays } catch { "" } } else { "" }
            'Is Trial'               = if ($subInfo) { $subInfo.IsTrial } else { $false }
            'Cloud State'            = if ($subInfo -and $subInfo.CloudState) { $subInfo.CloudState } else { "" }
            'Capacity Utilization %' = if ($total -gt 0) { [math]::Round(($consumed / $total) * 100, 1) } else { "" }
            'Pricing Known'          = ($price -gt 0)
            # UNCONDITIONAL, as every column from here on (the header is taken from the first row, so a column written only on a
            # retired row would vanish from the whole file; an append also keeps every positional reader as it was -- the readers
            # in this repo ask for columns by name): the date Microsoft stopped selling the licence as yyyy-MM-dd, blank when the
            # catalogue does not name it. The heatmap turns the cell into its Retired chip; nothing here prices on it.
            'Retired'                = if ($null -ne $retiredOn) { $retiredOn.ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture) } else { '' }
            'Paid Seats'             = if ($isSplit) { $seatSplit.PaidSeats } else { '' }
            'Trial Seats'            = if ($isSplit) { $seatSplit.TrialSeats } else { '' }
            'Seat Split'             = if ($isSplit) { 'Verified' } else { 'Unverified' }
            'Paid Next Lifecycle Date' = $paidRenewal
        }
    }

    (ConvertTo-CsvSafeRows -Rows $rows) | Export-Csv -Path $csvPath -NoTypeInformation -Encoding utf8BOM
    Write-Log "M365_SkuInventory CSV written: $($rows.Count) SKUs -> $csvPath"
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "  M365_SkuInventory: $($rows.Count) SKUs -> $csvPath"
    } else {
        Write-Host "  M365_SkuInventory: $($rows.Count) SKUs -> $csvPath" -ForegroundColor Green
    }
    return $csvPath
}

function Export-LicenseGroupsCsv {
    <#
    .SYNOPSIS
        Writes the M365_LicenseGroups CSV.
    .PARAMETER GroupInventory
        List of group licensing PSCustomObjects from SkuInventoryData.GroupLicenseInventory.
    .PARAMETER OutputFolder
        Output directory path.
    .PARAMETER Timestamp
        Timestamp string for filename.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][array]$GroupInventory,
        [Parameter(Mandatory)][string]$OutputFolder,
        [Parameter()][string]$Timestamp = (Get-Date -Format 'yyyyMMdd_HHmmss')
    )

    $csvPath = Join-Path $OutputFolder "M365_LicenseGroups_$Timestamp.csv"
    (ConvertTo-CsvSafeRows -Rows $GroupInventory) | Export-Csv -Path $csvPath -NoTypeInformation -Encoding utf8BOM
    Write-Log "M365_LicenseGroups CSV written: $($GroupInventory.Count) groups -> $csvPath"
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "  M365_LicenseGroups: $($GroupInventory.Count) groups -> $csvPath"
    } else {
        Write-Host "  M365_LicenseGroups: $($GroupInventory.Count) groups -> $csvPath" -ForegroundColor Green
    }
    return $csvPath
}

function Export-ServicePlanDetailCsv {
    <#
    .SYNOPSIS
        Writes the M365_ServicePlanDetail CSV - per-user × SKU service plan breakdown.
    .DESCRIPTION
        Iterates licensed users and their assigned SKUs, outputting one row per service plan
        with its provisioning status (Success or Disabled). Uses SkuInventoryData for plan metadata.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][hashtable]$SkuInventoryData,
        [Parameter(Mandatory)][string]$OutputFolder,
        [Parameter()][string]$Timestamp = (Get-Date -Format 'yyyyMMdd_HHmmss')
    )

    $csvPath = Join-Path $OutputFolder "M365_ServicePlanDetail_$Timestamp.csv"
    $lkpAssigned = $SkuInventoryData.LkpAssignedLicenses
    $lkpUserObj  = $SkuInventoryData.LkpUserObj
    $skuIdToPartNumber = $SkuInventoryData.SkuIdToPartNumber
    if (-not $lkpAssigned -or $lkpAssigned.Count -eq 0) {
        Write-Log "No assigned licenses - skipping ServicePlanDetail CSV" -Level WARN
        return $null
    }

    # Pre-build SKU ID -> ServicePlans lookup for O(1) access in nested loops
    $skuIdToServicePlans = @{}
    foreach ($sku in $SkuInventoryData.SubscribedSkus) {
        if ($sku.ServicePlans) { $skuIdToServicePlans[$sku.SkuId] = $sku.ServicePlans }
    }

    $rows = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($upn in $lkpAssigned.Keys) {
        if (-not $upn) { continue }
        $userObj = if ($lkpUserObj.ContainsKey($upn)) { $lkpUserObj[$upn] } else { $null }
        $displayName = if ($userObj -and $userObj.DisplayName) { $userObj.DisplayName } else { "" }
        $department  = if ($userObj -and $userObj.Department) { $userObj.Department } else { "" }

        foreach ($lic in $lkpAssigned[$upn]) {
            $skuId = $lic.skuId
            if (-not $skuId) { continue }
            $partNumber = if ($skuIdToPartNumber -and $skuIdToPartNumber.ContainsKey($skuId)) { $skuIdToPartNumber[$skuId] } else { $skuId }
            $disabledPlanIds = [System.Collections.Generic.HashSet[string]]::new()
            if ($lic.disabledPlans) {
                foreach ($dp in $lic.disabledPlans) { [void]$disabledPlanIds.Add($dp.ToString()) }
            }
            # Get service plans from pre-built lookup (O(1) instead of Where-Object pipeline)
            if ($skuIdToServicePlans.ContainsKey($skuId)) {
                foreach ($plan in $skuIdToServicePlans[$skuId]) {
                    $status = if ($disabledPlanIds.Contains($plan.ServicePlanId.ToString())) { "Disabled" } else { "Success" }
                    $rows.Add([PSCustomObject]@{
                        UserPrincipalName  = $upn
                        DisplayName        = $displayName
                        Department         = $department
                        SkuPartNumber      = $partNumber
                        ServicePlanName    = $plan.ServicePlanName
                        ProvisioningStatus = $status
                    })
                }
            }
        }
    }

    (ConvertTo-CsvSafeRows -Rows $rows) | Export-Csv -Path $csvPath -NoTypeInformation -Encoding utf8BOM
    Write-Log "M365_ServicePlanDetail CSV written: $($rows.Count) rows -> $csvPath"
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "  M365_ServicePlanDetail: $($rows.Count) rows -> $csvPath"
    } else {
        Write-Host "  M365_ServicePlanDetail: $($rows.Count) rows -> $csvPath" -ForegroundColor Green
    }
    return $csvPath
}

function Export-CopilotTrendCsv {
    <#
    .SYNOPSIS
        Writes the M365_CopilotTrend CSV -- one row per day of tenant-wide Copilot
        adoption (enabled/active users) from GraphCollection's Get-CopilotAdoptionTrend.
    .DESCRIPTION
        Tenant-level, not per-user -- unlike the other Export-*Csv functions in this
        module, TrendRows already arrive as the exact CSV rows (built in
        GraphCollection.psm1). Writes nothing and returns $null when TrendRows is
        empty, so the heatmap's auto-discovery (which globs for the newest matching
        file) simply finds no file on a run where the trend collection failed or a
        tenant has no adoption data yet -- distinguishing "no file" from "empty file"
        is not needed downstream, so an empty result is skipped rather than written.
    .PARAMETER TrendRows
        Array of PSCustomObject day-rows from Get-CopilotAdoptionTrend's TrendRows.
    .PARAMETER OutputFolder
        Output directory path.
    .PARAMETER Timestamp
        Timestamp string for filename.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$TrendRows,
        [Parameter(Mandatory)][string]$OutputFolder,
        [Parameter()][string]$Timestamp = (Get-Date -Format 'yyyyMMdd_HHmmss')
    )

    if (-not $TrendRows -or $TrendRows.Count -eq 0) {
        Write-Log "No Copilot adoption trend data - skipping CopilotTrend CSV"
        return $null
    }

    $csvPath = Join-Path $OutputFolder "M365_CopilotTrend_$Timestamp.csv"
    (ConvertTo-CsvSafeRows -Rows $TrendRows) | Export-Csv -Path $csvPath -NoTypeInformation -Encoding utf8BOM
    Write-Log "M365_CopilotTrend CSV written: $($TrendRows.Count) day(s) -> $csvPath"
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "  M365_CopilotTrend: $($TrendRows.Count) day(s) -> $csvPath"
    } else {
        Write-Host "  M365_CopilotTrend: $($TrendRows.Count) day(s) -> $csvPath" -ForegroundColor Green
    }
    return $csvPath
}

Export-ModuleMember -Function Build-UserRow, Export-LicenseOptimizationCsv, Export-SkuInventoryCsv, Export-LicenseGroupsCsv, Export-ServicePlanDetailCsv, Export-CopilotTrendCsv
