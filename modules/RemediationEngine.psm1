# RemediationEngine.psm1 - Pure transform: audit CSV rows -> phased remediation plan object.
# Consumed by M365-RemediationPlan.ps1 (HTML) and M365-RemediationDoc.ps1 (docx) -- Plan 2/3.
# Spec: docs/superpowers/specs/2026-06-12-remediation-plan-design.md

# -- Dependency guard (ExcelWriter PR #95 precedent): the target-license pass at the end of
# Build-RemediationPlan needs Build-TargetLicenseModel / Get-TargetLicenseAggregate /
# Get-TargetTenantContext from TargetLicense.psm1 (which in turn guard-imports Helpers the same
# way). The orchestrator and both post-processors import these first, but a bare
# `Import-Module RemediationEngine.psm1` -- what several test files do -- would otherwise hit
# CommandNotFound at those call sites. Deliberately NOT -Force (would reset Helpers' script-scope
# logging and SKU state through the chain) and NOT -Global (nested visibility is sufficient).
#
# NOTE for anyone tempted to DRY these two modules together: TargetLicense's Get-TlMoney is a
# deliberate KEEP-IN-SYNC copy of ConvertTo-RemDecimal below, NOT an oversight. The dependency runs
# one way only -- RemediationEngine imports TargetLicense -- so TargetLicense importing this module
# to reuse the parser would make the pair circular.
if (-not (Get-Command Build-TargetLicenseModel -ErrorAction SilentlyContinue)) {
    if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
        Import-LoaMemoryModule 'modules/TargetLicense.psm1'
    } else {
        Import-Module "$PSScriptRoot\TargetLicense.psm1" -DisableNameChecking
    }
}
# Same guard for the per-server licence check the true-down package shares with SummaryEngine, for the
# Teams Rooms Pro -> Basic reading (Get-TeamsRoomsBasicOpportunity) the tenant package shares with it, and for the
# tenant-level test (Test-SkuIsTenantLevel) and the paid-seat reader (Get-LoaPaidPool) the pool shares with it.
if (-not (Get-Command Test-SkuIsPerServerLicense -ErrorAction SilentlyContinue) -or
    -not (Get-Command Get-LoaPaidPool -ErrorAction SilentlyContinue) -or
    -not (Get-Command Get-TeamsRoomsBasicOpportunity -ErrorAction SilentlyContinue) -or
    -not (Get-Command Test-SkuIsTenantLevel -ErrorAction SilentlyContinue) -or
    -not (Get-Command Test-LoaAdminStatusUnresolved -ErrorAction SilentlyContinue) -or
    -not (Get-Command ConvertTo-StableDecimal -ErrorAction SilentlyContinue)) {
    if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
        Import-LoaMemoryModule 'modules/Helpers.psm1'
    } else {
        Import-Module "$PSScriptRoot\Helpers.psm1" -DisableNameChecking
    }
}

function ConvertTo-RemDecimal {
    # KEEP IN SYNC with Parse-Decimal in M365-Heatmap.ps1 -- same locale-robust contract:
    # Input is a string CSV cell (not a typed [decimal]).
    # European (1.234,56 / 114,96 / -114,96 / 12,125): a single comma is the decimal separator, whatever number of
    #   digits follows it, optional dot thousands, leading minus preserved by the s2 transform. Export-Csv writes a
    #   decimal in the machine's culture and never groups its digits, so a 12.125 unit price is "12,125" under nl-BE.
    # US (1,234.56), plain (114.96), empty -> 0, never throws unless -Strict.
    # -Strict (a unit price): a cell that holds digits but is no amount throws. One without digits (blank, N/A) is 0, no price.
    param([string]$s, [switch]$Strict)
    $s = ("$s" -replace "[$([char]0x20AC) ]", '').Trim()
    if (-not $s) { return [decimal]0 }
    $v = [decimal]0
    if ($Strict -and $s -match '\d' -and $s -notmatch '^-?(?:\d+(?:[.,]\d+)?|\d{1,3}(?:,\d{3})+\.\d+|\d{1,3}(?:\.\d{3})+,\d+)$') {
        throw "The license inventory has a unit price that cannot be read. Check the 'Monthly Unit Price (EUR)' column of the M365_SkuInventory file."
    }
    if ($s -match '^-?[\d.]+,\d+$') {
        $s2 = $s -replace '\.', '' -replace ',', '.'
        if ([decimal]::TryParse($s2, [System.Globalization.NumberStyles]::Any,
            [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $v }
    }
    $s = $s -replace ',', ''
    if ([decimal]::TryParse($s, [System.Globalization.NumberStyles]::Any,
        [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $v }
    return [decimal]0
}

function Import-RemediationActions {
    <#
    .SYNOPSIS
        Loads remediation/RemediationActions.json into hashtable-addressable form:
        @{ Settings = <psobject>; Actions = @{ TAG -> action definition } }.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "RemediationActions file not found: $Path"
    }
    $raw = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
    $actions = @{}
    foreach ($p in $raw.Actions.PSObject.Properties) { $actions[$p.Name] = $p.Value }
    return @{ Settings = $raw.Settings; Actions = $actions }
}

function Get-EngagementConfig {
    <#
    .SYNOPSIS
        Loads the OPTIONAL, GITIGNORED LOA-Engagement.json. The hourly rate is internal
        only -- it feeds payback banding and is never rendered in any deliverable.
        Missing or malformed config falls back to the default and never blocks a run.
    #>
    [CmdletBinding()]
    param([string]$ScriptRoot = $PSScriptRoot)
    $cfg = @{ HourlyRateEUR = [decimal]125 }
    $path = Join-Path $ScriptRoot 'LOA-Engagement.json'
    if (Test-Path -LiteralPath $path) {
        try {
            $j = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
            # ConvertFrom-Json reads a rate such as 97.5 as a [double]; ConvertTo-StableDecimal (Helpers.psm1) keeps it 97.5 on every runtime.
            if ($j.PSObject.Properties['HourlyRateEUR'] -and (ConvertTo-StableDecimal $j.HourlyRateEUR) -gt 0) {
                $cfg.HourlyRateEUR = ConvertTo-StableDecimal $j.HourlyRateEUR
            }
        } catch {
            Write-Warning "LOA-Engagement.json unreadable -- using default rate. $($_.Exception.Message)"
        }
    }
    return $cfg
}

function Get-PackageEffortHours {
    <#
    .SYNOPSIS
        hours = ceil-to-half-hour((EffortBaseMin + EffortPerUserMin * users + overhead) / 60).
        Deliberately coarse -- scoping-grade estimates; the proposal's methodology
        footnote says so explicitly.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$ActionDef,
        [Parameter(Mandatory)][int]$UserCount,
        [ValidateRange(0, [int]::MaxValue)][int]$ConfirmationOverheadMin = 0
    )
    $minutes = [double]$ActionDef.EffortBaseMin + ([double]$ActionDef.EffortPerUserMin * $UserCount) + $ConfirmationOverheadMin
    return [decimal]([math]::Ceiling($minutes / 30) * 0.5)
}

function Get-PaybackBand {
    <#
    .SYNOPSIS
        Payback band from INTERNAL effort cost vs annual savings. The euro effort figure
        is never returned or rendered -- only the band (option C decision in the spec).
        green < 1 month, gold < 1 quarter, grey < 1 year, none otherwise or zero savings.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][decimal]$EffortHours,
        [Parameter(Mandatory)][decimal]$HourlyRateEUR,
        [Parameter(Mandatory)][AllowNull()][decimal]$AnnualSavingsEUR
    )
    if ($AnnualSavingsEUR -le 0) { return 'none' }
    $months = ($EffortHours * $HourlyRateEUR) / ($AnnualSavingsEUR / 12)
    if ($months -lt 1) { return 'green' }
    if ($months -lt 3) { return 'gold' }
    if ($months -lt 12) { return 'grey' }
    return 'none'
}

# Join by object identity, not UPN. A row can appear in both lanes, or have no UPN.
# Aggregate after the engine has chosen the final membership. Never serialize source rows.
function Get-RemPresentationCounts($Members, $RowsByMember) {
    $counts = @{ Total=0; Measured=0; OnPremises=0; Below50=0; Below2=0; Missing=0
        Files=0; Phones=0; Priced=0; Web=0; DesktopActivation=0; AppUnknown=0
        Multiple=0; Conflicting=0; Blocked=0; Archive=0; Admin=0; Risk=0; MailUnknown=0
        Synchronized=0; Incoming=0 }
    foreach ($member in $Members) {
        $r = $RowsByMember[$member]
        if (!$r) { continue }
        $counts.Total++
        $tags = $r.'All Tags' -split '\s*;\s*'
        $gaps = $r.'Missing Data Sources' -split '\s*;\s*'
        $size = "$($r.'Mailbox Size (MB)')".Trim()
        if ($r.'Mailbox Location' -eq 'OnPremises') { $counts.OnPremises++ }
        elseif ($size -match '^\d+(?:[.,]\d+)?$' -and $gaps -notcontains 'MailboxUsage' -and $r.'Mailbox Location' -ne 'None') {
            $mb = 0d
            if ([decimal]::TryParse($size.Replace(',','.'), [Globalization.NumberStyles]::AllowDecimalPoint,
                    [cultureinfo]::InvariantCulture, [ref]$mb)) {
                $counts.Measured++
                if ($mb -lt 51200) { $counts.Below50++ }
                if ($mb -lt 2048) { $counts.Below2++ }
                if ($Members.Count -eq 1) { $counts.SingleSize = $mb }
            } else { $counts.Missing++ }
        } else { $counts.Missing++ }
        if ($r.'Has Archive Mailbox' -in 'True','Yes' -or $r.'Archive Status' -eq 'Active') { $counts.Archive++ }
        if ("$($r.'OneDrive File Count')" -match '^[1-9]\d*$' -and $gaps -notcontains 'OneDriveUsage') {
            $counts.Files++
            if ($Members.Count -eq 1) { $counts.SingleFiles = $r.'OneDrive File Count' }
        }
        if ("$($r.'OneDrive: Synced')" -match '^[1-9]\d*$') { $counts.Synchronized++ }
        if ($gaps -contains 'EmailActivity' -or "$($r.'Exchange: Received')" -notmatch '^\d+$') { $counts.MailUnknown++ }
        elseif ("$($r.'Exchange: Received')" -match '^[1-9]\d*$') { $counts.Incoming++ }
        if ($tags -contains 'TEAMS_PHONE' -or $member.Licenses -match '\bTeams Phone\b') { $counts.Phones++ }
        if ($tags -contains 'RISK_CA_COMPLIANCE') { $counts.Risk++ }
        if ($tags -contains 'ADMIN_REVIEW') { $counts.Admin++ }
        if ($member.SavingsEUR -gt 0) { $counts.Priced++ }
        if ($gaps -contains 'M365AppPlatform' -or "$($r.'Uses Desktop Apps')" -notin 'True','False') { $counts.AppUnknown++ }
        elseif ("$($r.'Uses Desktop Apps')" -eq 'False' -and ($r.'Web Apps Used' -or $r.'Mobile Apps Used')) { $counts.Web++ }
        if ($r.'Activated Platforms' -match 'Windows|Mac') { $counts.DesktopActivation++ }
        if ($r.'Remediation Ineligible Tags') { $counts.Blocked++ }
        if ($tags -contains 'BIZ_DOWNGRADE' -and $tags -contains 'BIZ_PREMIUM_INVERSION') { $counts.Conflicting++ }
        if (@($r.'Savings Breakdown' -split ';' | Where-Object { $_ -match '=' }).Count -gt 1) { $counts.Multiple++ }
    }
    if ($counts.Total -eq $Members.Count -and $counts.Total) { return $counts }
}

function Build-RemediationPlan {
    <#
    .SYNOPSIS
        Pure transform: per-user audit rows -> phased remediation plan object.
        Single-claimant rule: each user joins exactly ONE savings package (their first
        mapped non-Compliance tag in All Tags scenario-priority order), carrying their
        full capped per-user savings -- so phase sums always equal the report total.
        Compliance cost routes independently to the first Compliance-lane tag.
        Savings/compliance-bearing users with no mapped tag land in Unplanned (the
        loud appendix -- a new scenario must never silently vanish from proposals).
        DeadlineDate on the pool package is a dd/MM/yyyy STRING when a renewal date
        exists, otherwise $null -- renderers must null-check before displaying it.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$UserRows,
        [array]$SkuRows = @(),
        [Parameter(Mandatory)][hashtable]$ActionData,
        [hashtable]$Config = @{ HourlyRateEUR = [decimal]125 },
        # OPTIONAL by design: omitting it attaches an EMPTY TargetLicense aggregate rather than
        # failing, so every existing caller (and every existing test) keeps working unchanged.
        # Untyped -- Initialize-SkuData's return shape is the contract, and a [hashtable] cast here
        # would turn a caller mistake into a bind-time crash instead of the fail-closed path.
        [Parameter()]$SkuData = $null,
        [switch]$IncludePresentation
    )

    # A zero rate makes every band 'none' silently -- fall back to the default so proposals are usable.
    if (-not $Config -or -not $Config.ContainsKey('HourlyRateEUR') -or (ConvertTo-StableDecimal $Config.HourlyRateEUR) -le 0) { $Config = @{ HourlyRateEUR = [decimal]125 } }

    $actions  = $ActionData.Actions
    $overhead = [int]$ActionData.Settings.ConfirmationOverheadMin
    $rate     = ConvertTo-StableDecimal $Config.HourlyRateEUR

    # EXO-verified state for the hold/archive prerequisites. UserContext.psm1 stamps
    # 'EXOConfig' into every user's 'Missing Data Sources' column when Exchange Online
    # was not connected during the audit (LkpMailboxType empty), so one sighting is
    # authoritative for the whole run. Several RemediationActions.json prerequisites
    # claim "(already verified by the audit ...)" -- on a run where EXO never connected
    # that claim is false (IsLitigationHold silently reads $false for everyone), so the
    # whole parenthetical swaps to an explicit could-not-be-verified instruction. Rows
    # without the column (trimmed CSVs) keep the verified wording (back-compat idiom).
    # Second trigger (2026-07-26, hybrid tenants): EXOConfig only fires when the mailbox
    # sweep came back GLOBALLY empty. On a hybrid tenant Exchange Online connects and returns
    # the cloud mailboxes but never sees the on-premises ones, so EXOConfig never fires and
    # this checklist kept claiming the hold was "already verified by the audit" for accounts
    # the audit had not looked at (70 of 77 disabled-account cards on the run that surfaced
    # it). Keyed on the marker the ASSESSMENT ITSELF emits rather than a re-derivation from
    # mailbox columns or licence names: the logic that decided the mailbox was unverified is
    # the logic that wrote that sentence, so the two cannot disagree. Deliberately NOT keyed
    # on mailbox-absence alone -- most rows legitimately have no mailbox (unlicensed accounts,
    # identity-only licences), and that would soften every package on every tenant, which
    # says nothing. Drift-guarded in tests/RemediationEngine.Tests.ps1.
    # Third trigger (2026-07-26, the on-premises suppression): once the recipient sweep can
    # prove a mailbox is not in Exchange Online, Get-HoldDisclosure stops emitting the first
    # marker -- correctly, because licence removal cannot endanger a mailbox Microsoft 365
    # does not host, so there is nothing left unchecked. But the ONE case that still matters
    # keeps a disclosure with DIFFERENT wording: an on-premises primary mailbox with a
    # licensed, cloud-resident Exchange Online archive, whose hold state is equally
    # unreadable. Without the second marker that account's package would claim "already
    # verified by the audit" -- a WORSE claim than before the suppression existed, for
    # exactly the population that still needs the warning. Both literals are drift-guarded
    # in tests/RemediationEngine.Tests.ps1.
    # Fourth trigger (2026-11-29): 275 words the same on-premises-with-cloud-archive account
    # in its own note ("primary-mailbox data"), which neither literal above matches, so its
    # package kept the verified wording. Pinned on the real scenario in
    # tests/HoldWording.Tests.ps1.
    $exoUnverifiedMarkers = @(
        'Exchange Online mailbox data is not available for this account'
        'its hold state cannot be read from Microsoft 365'
        'Exchange Online primary-mailbox data is not available for this account'
    )
    $exoVerified = $true
    foreach ($r in $UserRows) {
        $recText = if ($r.PSObject.Properties['Assessment']) { "$($r.'Assessment')" }
                   elseif ($r.PSObject.Properties['Recommendation']) { "$($r.'Recommendation')" } else { '' }
        if ($recText -and ($exoUnverifiedMarkers | Where-Object { $recText.Contains($_) })) {
            $exoVerified = $false
            break
        }
        if ($r.PSObject.Properties['Missing Data Sources'] -and "$($r.'Missing Data Sources')" -match 'EXOConfig') {
            $exoVerified = $false
            break
        }
    }

    # Is per-tag savings attribution MEASURED for this run? The 'Savings Breakdown' column (col 98,
    # PR #114) is what lets the single-claimant pick route an earner to the tag that actually booked
    # their money; without it the pick falls back to first-mapped-non-hygiene, which can credit the
    # wrong tag. That was harmless while it only decided which package a figure appeared under --
    # but the emit-time member filter turns it into a DELETION, and deleting a person on an
    # inference we know is unreliable is the unmeasured-read-as-measured class this repo treats as
    # a defect. Reproduced on a legacy shape: an earner mis-routed to tag T makes T look productive,
    # and a genuine zero-savings review member under T is then dropped. So the filter stands down
    # for the whole run when the column is absent -- everyone is listed, exactly as before this
    # change. Keyed on the COLUMN, never its value: a present-but-empty cell is a measured zero
    # (the BF-152 three-state rule), not missing data. Run-level like $exoVerified above, because
    # OutputWriter emits the column unconditionally, so within one export it is all-or-nothing.
    $attributionMeasured = $true
    foreach ($r in $UserRows) {
        if (-not $r.PSObject.Properties['Savings Breakdown']) { $attributionMeasured = $false; break }
    }

    # Accumulators keyed by "<Phase>|<Action>" so same-Action tags merge
    $pkgAcc  = @{}   # key -> @{ Def; Phase; Tags(HashSet); Users(List) ; SavingsEUR }
    $compAcc = @{}   # same shape, ComplianceCostEUR instead of SavingsEUR
    $unplanned = @{} # tag -> @{ Users; SavingsEUR; ComplianceCostEUR }

    # Distinct real people with at least one action (savings package OR compliance
    # package) -- computed once per row, here, rather than by re-walking $pkgAcc/
    # $compAcc afterward. A row that lands in BOTH lanes (its $userObj is the SAME
    # reference added to both accumulators) must only be counted once; deciding
    # membership per-row (not per-accumulator-entry) is what guarantees that. A
    # blank UPN (malformed export / trimmed fixture -- real Build-UserRow output
    # always populates it) has no reliable identity to dedupe on, so it gets a key
    # unique to THIS row rather than colliding with, or double-counting against,
    # any other blank-UPN row.
    $distinctUsers = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $rowOrdinal = 0

    # Row ordinal -> the single-claimant savings attribution this loop actually made, consumed by
    # the target-license pass at the end of the function (T2b gap#2). RECORDED, never recomputed:
    # the pick below is a three-tier order (Savings Breakdown earning tags -> first non-hygiene ->
    # first mapped) that has already changed twice, and a second implementation of it would feed
    # the model a tag the plan never packaged the user under -- which silently moves euros between
    # Committed (the sellable number) and Additional, and can invent a divergence note. Keyed by
    # ordinal rather than UPN because a blank/duplicate UPN must not merge two rows' attributions.
    $savTagByRow = @{}
    if ($IncludePresentation) { $displayRows = @{} }
    # THE STEP MUST BE SAFE TO FOLLOW (owner ruling 2026-11-22, the follow-up to PR #419). A row is filed under ONE package, its first earning tag, with its whole
    # figure. On a room or equipment account 070's duplicate card can book a standalone as covered by a suite while 160's room card books the removal of a license on
    # the same account -- the covering suite among the candidates. The duplicate package's step ('remove the standalone already included in the assigned suite') then
    # directs a removal on the strength of a license the same row may also hand back. The engine reads the CSV, which names neither the license to keep nor the
    # entitlement relied on, so for such a member the package says the review instruction instead of the ordinary step. The package, its members and its amount are
    # unchanged. A row qualifies when it is filed under a duplicate claim tag AND its Savings Breakdown books a positive amount under a room removal tag; a room
    # whose card books nothing (the suite stays) keeps the ordinary step.
    $jointReviewClaimTags   = @('DUPLICATE', 'DUPLICATE_REVIEW')
    $jointReviewRemovalTags = @('ROOM_EQUIPMENT')
    $jointReviewStep        = 'Review the account''s listed license changes together; Before removing a license, confirm that any entitlement being relied on is provided by a license the account will retain'
    # THE PAIRED STEP (owner ruling 2026-11-22). The Teams Phone swap (105) and the Entra ID P2 downgrade (200) are two independent changes that can both book on ONE account, and the
    # single-claimant rule files the account in ONE package whose step says the swap alone while the account's amount holds both. The engine reads the CSV, which carries no stamp and no
    # card, so it needs a record of what each card BOOKED and a proof that both amounts SURVIVED row selection: the Savings Breakdown is the record (OutputWriter writes one TAG=amount
    # pair per card that books, raw, before the cap and the Tier 1 replace, and says itself that it is an attribution hint and not a reconciling partition), the row's own amount is the proof. The two-action
    # wording is written ONLY when the swap and the downgrade are the ONLY positive contributors and their sum equals the row amount within $pairedStepTolerance (0.005 EUR, the seat
    # sweep's pinned money tolerance in tools/SeatSweep.Compare.psm1). That the two changes touch no licence of each other's is not in the CSV either: it holds by construction (105 stamps
    # only the held Teams Phone licence, 200 only the held Entra ID P2, neither card reads the other's licence) and tests/GuestPhoneNetting.Tests.ps1 fails if either stamp ever names
    # anything else or either card ever reads the other's licence. A pair that does not qualify (a third contributor, a capped or otherwise non-reconciling amount) whose amount is more
    # than the swap's own gets the scoped fallback sentence instead, and only in the Teams Phone package. The declaration is data on purpose: the rule names this pair and nothing else,
    # so it cannot widen without a change to this line and a test. The Word proposal carries no account identifier, so a MIXED package cannot say which accounts: it says that some
    # estimates hold more than the Teams Phone change and keeps the second action out of the package-wide steps.
    $pairedStep          = @{ OwnTag = 'TEAMS_PHONE_RIGHTSIZE'; OtherTag = 'ENTRA_P2_DOWNGRADE' }
    $pairedStepTolerance = 0.005d
    $pairedStepFallback      = 'This estimate includes more than the Teams Phone change. Review the account-level recommendations before acting on the full amount.'
    $pairedStepFallbackMixed = 'Some account estimates in this package include more than the Teams Phone change. Review the account-level recommendations before acting on the full package amount.'
    # THE ALTERNATIVE PAIR (owner ruling 2026-11-23, one of the three double claims tracked after PR #420). 085's E5 consolidation and 105's Teams Phone swap can both qualify on one
    # shared mailbox and both use its standalone Teams Phone licence. 105 then books only what the swap adds over 085's booked figure (the increment model), so the row is the better of the
    # two once. Where the swap is the better route the breakdown reads SUITE_INVERSION=27.36;TEAMS_PHONE_RIGHTSIZE=47.04 and the single-claimant pick, which takes the first earning tag in
    # priority order, filed the account under the consolidation with the whole 74.40 -- a step that cannot deliver the amount it carries ("a proposal that books 74.40 but instructs the
    # customer to consolidate to E5 would still be wrong", the owner). Such an account is filed under the swap, and the two booked amounts count as the swap's own (together they are
    # exactly the swap's figure). It is keyed on 105's own sentence, never re-derived from the CSV, which carries no stamp: the logic that decided the two are alternatives is the logic that
    # wrote these words ($exoUnverifiedMarkers' idiom; tests/DoubleClaimPairs.Tests.ps1 pins the literal against scenarios/105-TeamsPhone.ps1's $alternativeMarker105). Where the
    # consolidation is the better route 105 books 0, the breakdown names 085 alone and the ordinary pick already selects it. A third contributor beside the folded pair gets the paired
    # step's fallback sentence; the Entra ID P2 downgrade beside it gets the two-action step on the folded amount.
    $alternativePair = @{ OwnTag = 'TEAMS_PHONE_RIGHTSIZE'; AlternativeTag = 'SUITE_INVERSION'; Marker = 'are alternative uses of the same Teams Phone license' }

    # Precompute lane membership once -- avoids per-row reflection lookups over $actions.
    # $hygieneActions = savings-lane actions whose scenario ALWAYS yields Savings=0
    # (review/cleanup actions flagged "Hygiene": true in the JSON, e.g. DEVICE_ACCOUNT
    # rescope, STALE_SIGNIN review). They must not CLAIM a user who has real savings --
    # otherwise that money is mis-attributed to a tile whose own action earns nothing.
    $savActions  = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $compActions = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $hygieneActions = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($k in $actions.Keys) {
        if ($actions[$k].PSObject.Properties['Lane'] -and $actions[$k].Lane -eq 'Compliance') {
            [void]$compActions.Add($k)
        } else {
            [void]$savActions.Add($k)
            if ($actions[$k].PSObject.Properties['Hygiene'] -and $actions[$k].Hygiene) { [void]$hygieneActions.Add($k) }
        }
    }

    foreach ($row in $UserRows) {
        # MUST stay ABOVE the no-tags `continue` below: the target-license pass walks $UserRows a
        # second time and re-derives this same ordinal to look up $savTagByRow, so an increment
        # that skips a row here shifts every subsequent row's attribution by one -- silently
        # handing one user's packaged tag and euros to the next one.
        $rowOrdinal++
        $tags = @("$($row.'All Tags')" -split '\s*;\s*' | Where-Object { $_ })
        if ($tags.Count -eq 0) { continue }
        # R1 (audit finding 01): 'Remediation Ineligible Tags' names the advisories on this row that no package may act on
        # and no Unplanned line may be labelled with. A text list, split and compared whole, ignoring case; a file without
        # the column excludes nothing. Every selection below reads $routable, so an excluded tag cannot join a package.
        $excluded = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        if ($row.PSObject.Properties['Remediation Ineligible Tags']) {
            foreach ($name in ("$($row.'Remediation Ineligible Tags')" -split ';')) { if ($name.Trim()) { [void]$excluded.Add($name.Trim()) } }
        }
        $routable = @($tags | Where-Object { -not $excluded.Contains($_) })
        $savings = ConvertTo-RemDecimal $row.'Estimated Annual Savings (EUR)'
        $comp    = ConvertTo-RemDecimal $row.'Estimated Compliance Cost (EUR)'
        $userObj = @{
            UPN  = "$($row.'User Principal Name')"
            Name = "$($row.'Display Name')"
            Dept = "$($row.'Department')"
            SavingsEUR = $savings
            # Detail-view enrichment (renderer's per-user modal). Property-guarded:
            # synthetic test rows and trimmed CSVs may omit these columns.
            Licenses      = Format-LoaLicenseList $row.PSObject.Properties['Assigned Licenses']?.Value $row.PSObject.Properties['License Friendly Names']?.Value
            AnnualCostEUR = if ($row.PSObject.Properties['Annual License Cost (EUR)']) { ConvertTo-RemDecimal $row.'Annual License Cost (EUR)' } else { [decimal]0 }
            # Dual-key (2026-07-18): 'Assessment' is the post-rename CSV column; 'Recommendation' keeps
            # pre-rename CSVs re-runnable through the remediation post-processors.
            Rec           = if ($row.PSObject.Properties['Assessment']) { "$($row.'Assessment')" }
                            elseif ($row.PSObject.Properties['Recommendation']) { "$($row.'Recommendation')" } else { '' }
            # Dual-key with Rec: post-rename 'Assessment Category', pre-rename
            # 'Recommendation Category'. formatRec uses this to keep CA/PIM/MDO
            # headings off the P1-buy label on Unlicensed CA Scope / Shared Mailbox
            # Compliance rows.
            Category      = if ($row.PSObject.Properties['Assessment Category'] -and "$($row.'Assessment Category')".Trim()) { "$($row.'Assessment Category')" }
                            elseif ($row.PSObject.Properties['Recommendation Category'] -and "$($row.'Recommendation Category')".Trim()) { "$($row.'Recommendation Category')" }
                            else { '' }
            # Raw semicolon-joined tags, 1:1 with the ' | ' segments of Rec --
            # the renderer's formatRec() maps each segment to its tag bubble.
            AllTags       = "$($row.'All Tags')"
            # Power BI activity evidence, CSV columns 100-103. Property-guarded like the
            # fields above, and carrying NO identity -- role/count/date/client names only --
            # so the demo anonymizer needs no knowledge of them (it mutates the records in
            # place, rewriting Name/UPN/Dept, and passes everything else through).
            # THREE states reach the renderer and only one may render: '' (a pre-PR-A or
            # trimmed CSV) and 'Unmeasured' (the activity log was never collected) are NOT
            # the measured 'None'/0 verdict, and the detail view hides the whole section on
            # both rather than printing a zero nobody measured.
            PbiRole       = if ($row.PSObject.Properties['Power BI Role']) { "$($row.'Power BI Role')" } else { '' }
            # IsNullOrWhiteSpace, never a NUMERIC guard: '0' here is a MEASURED zero on an
            # account the log was read for, and it is the evidence. An [int] cast, or
            # `if ([int]$row.'Power BI Events')`, silently drops it. A bare truthiness or
            # `-ne ''` check would NOT -- Import-Csv hands over the string '0', and [bool]'0'
            # and ('0' -ne '') are both $true (CodeRabbit PR #244 corrected the earlier note
            # here; PR #208's class needs an [int]-or-'' field, where `0 -ne ''` is $false).
            PbiEvents     = if ($row.PSObject.Properties['Power BI Events'] -and -not [string]::IsNullOrWhiteSpace([string]$row.'Power BI Events')) { "$($row.'Power BI Events')" } else { '' }
            PbiLast       = if ($row.PSObject.Properties['Power BI Last Activity']) { "$($row.'Power BI Last Activity')" } else { '' }
            PbiClients    = if ($row.PSObject.Properties['Power BI Clients']) { "$($row.'Power BI Clients')" } else { '' }
            # CSV column 104 (spec D item D3). A LICENCE fact, not an activity one, and it
            # carries no identity -- 'Yes' / 'No' / 'Unknown' -- so the demo anonymizer needs
            # no knowledge of it, like the four fields above. THREE states reach the renderer
            # and each means something different: 'No' is a DETERMINATION (this account holds
            # no Power BI at all), 'Unknown' is an uncatalogued SKU nobody can answer for, and
            # '' is a pre-D3 or trimmed CSV. Only 'No', and only beside a measured absence,
            # may hide the activity block -- see pbiActivitySection in M365-RemediationPlan.ps1.
            PbiEntitlement = if ($row.PSObject.Properties['Power BI Entitlement']) { "$($row.'Power BI Entitlement')" } else { '' }
        }

        # Optional display transport only. Rec remains the source for every engine decision.
        if ($IncludePresentation -and $row.PSObject.Properties['Assessment Details']) {
            $displayRows[$userObj] = $row
            $userObj.AssessmentDetails = [string]$row.'Assessment Details'
            if ($row.PSObject.Properties['Assessment Summary']) {
                $userObj.AssessmentSummary = [string]$row.'Assessment Summary'
            }
        }

        # Single-claimant savings tag. A user who actually has savings must NOT be
        # claimed by a Hygiene (zero-savings review) action just because it sorts
        # first in priority order -- the money belongs to the action that earns it,
        # not to a "Rescope CA/MDO" or "Review stale sign-in" tile. So when savings>0
        # we prefer the first NON-hygiene mapped tag, falling back to the first mapped
        # tag (even hygiene) only when there is no non-hygiene one -- so a paying user
        # is never diverted to Unplanned and reconciliation stays exact. Zero-savings
        # users keep grouping under their first mapped tag (hygiene grouping is fine).
        $savMapped = @($routable | Where-Object { $savActions.Contains($_) })
        # Use the same evidence as the cards, even when another finding won the row.
        $protectedRole = $row.PSObject.Properties['Admin Privilege Level']?.Value -eq 'High'
        if (!$protectedRole -and $row.PSObject.Properties['Missing Data Sources']?.Value) {
            $markers = $row.'Missing Data Sources' -split ';\s*'
            $protectedRole = Test-LoaAdminStatusUnresolved -Ctx @{ MissingDataSources = $markers } -HighPrivilegeOnly
        }
        $bundleReview = $protectedRole -and $savings -eq 0 -and $savMapped -contains 'BUNDLE_OPPORTUNITY'

        # PR A item 16 (2026-07-24): a tag can be savings-capable in general yet book 0
        # for THIS user (e.g. a hedged Review FRONTLINE_DOWNGRADE next to a real
        # INACTIVE_ADDON reclaim) -- the package then advertises money its action cannot
        # deliver. When the row carries the Savings Breakdown column (col 98), prefer the
        # first mapped non-hygiene tag that ACTUALLY books money; legacy rows keep the
        # PR #59-era pick unchanged.
        $earningTags = $null
        $rowBooksRoomRemoval = $false
        # What each card BOOKED on this row: the positive amounts of the breakdown's pairs, summed per tag (a tag can repeat). The paired step below reads it.
        $bookedByTag = [System.Collections.Generic.Dictionary[string, decimal]]::new([StringComparer]::OrdinalIgnoreCase)
        if ($row.PSObject.Properties['Savings Breakdown'] -and "$($row.'Savings Breakdown')".Trim()) {
            $earningTags = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($pair in ("$($row.'Savings Breakdown')" -split ';')) {
                $tagName = ($pair -split '=')[0].Trim()
                if ($tagName) { [void]$earningTags.Add($tagName) }
                $pairAmount = if ($tagName) { ConvertTo-RemDecimal (($pair -split '=', 2)[1]) } else { [decimal]0 }
                if ($tagName -and $pairAmount -gt 0) { $bookedByTag[$tagName] = $(if ($bookedByTag.ContainsKey($tagName)) { $bookedByTag[$tagName] } else { [decimal]0 }) + $pairAmount }
                # A room card that books a removal on this row (2026-11-22, owner ruling): see $jointReviewRemovalTags.
                if ($tagName -and $jointReviewRemovalTags -contains $tagName -and (ConvertTo-RemDecimal (($pair -split '=', 2)[1])) -gt 0) { $rowBooksRoomRemoval = $true }
            }
        }
        if ($savings -gt 0) {
            $savTag = $null
            if ($null -ne $earningTags) {
                $savTag = $savMapped | Where-Object { -not $hygieneActions.Contains($_) -and $earningTags.Contains($_) } | Select-Object -First 1
            }
            if (-not $savTag) { $savTag = $savMapped | Where-Object { -not $hygieneActions.Contains($_) } | Select-Object -First 1 }
            if (-not $savTag) { $savTag = $savMapped | Select-Object -First 1 }
        } else {
            # Only a routable, protected zero bundle wins over other zero findings.
            # Preserve the remaining evidence in the account's full assessment.
            $savTag = if ($bundleReview) { 'BUNDLE_OPPORTUNITY' } else { $savMapped | Select-Object -First 1 }
        }
        $compTag = $routable | Where-Object { $compActions.Contains($_) } | Select-Object -First 1
        # 174 sorts last on a row, and the compliance findings ahead of it can book no cost of their own (a frontline or unattended
        # review, a zeroed policy gap). Where the row's whole cost is the amount 174's card states, the row files under 174 and
        # not under a finding that costs nothing. Two real costs on one row keep the first finding's package, as before.
        if ($comp -gt 0 -and $routable -contains 'PBI_PPU_ACCESS_REVIEW' -and $compActions.Contains('PBI_PPU_ACCESS_REVIEW') -and
            "$($userObj.Rec)".Contains("assumes Power BI Pro is retained. Estimated compliance cost: $([char]0x20AC)$($comp.ToString('N2', [cultureinfo]::InvariantCulture))/yr.")) {
            $compTag = 'PBI_PPU_ACCESS_REVIEW'
        }
        # The alternative pair (see $alternativePair): filed under the swap, the consolidation's booked amount folded into the swap's own.
        $alternativeFolded = $false
        if ("$savTag" -eq $alternativePair.AlternativeTag -and $savActions.Contains($alternativePair.OwnTag) -and
            $bookedByTag.ContainsKey($alternativePair.OwnTag) -and "$($userObj.Rec)".Contains($alternativePair.Marker)) {
            $savTag = $alternativePair.OwnTag
            if ($bookedByTag.ContainsKey($alternativePair.AlternativeTag)) {
                $bookedByTag[$alternativePair.OwnTag] += $bookedByTag[$alternativePair.AlternativeTag]
                [void]$bookedByTag.Remove($alternativePair.AlternativeTag)
            }
            $alternativeFolded = $true
        }

        # Hand the decision -- not the recipe -- to the target-license pass. "$savTag" is '' when no
        # mapped savings action claimed this row (Unplanned / compliance-only), which is exactly the
        # "no attribution" answer that pass needs.
        $savTagByRow[$rowOrdinal] = @{ Tag = "$savTag"; Savings = $savings }

        # Translate archived error evidence only after the raw recommendation
        # has been used for attribution. Never edit the original CSV row.
        if ($row.PSObject.Properties['License Errors']?.Value) {
            foreach ($field in 'Rec','AssessmentSummary','AssessmentDetails') {
                if ($userObj[$field]) { $userObj[$field] = Format-LoaLicenseErrorEvidence $userObj[$field] $row.'License Errors' }
            }
        }

        if ($savTag -or $compTag) {
            $rowUpn = "$($userObj.UPN)".Trim()
            [void]$distinctUsers.Add($(if ($rowUpn) { $rowUpn } else { "<blank-upn-$rowOrdinal>" }))
        }

        if ($savTag) {
            $def = $actions[$savTag]
            $key = "$($def.Phase)|$($def.Action)"
            if (-not $pkgAcc.ContainsKey($key)) {
                $pkgAcc[$key] = @{
                    Def = $def; Phase = [int]$def.Phase
                    Tags = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                    Users = [System.Collections.Generic.List[object]]::new()
                    SavingsEUR = [decimal]0
                    # The package key is "<phase>|<Action>", so two DIFFERENT tags sharing one
                    # Action string merge into this one accumulator (4 such pairs exist today).
                    # UserTags is index-aligned with Users by construction -- both are appended
                    # in the same block below -- and TagSavings carries each tag's own subtotal,
                    # so the emit-time filter can ask "did THIS member's tag earn anything?"
                    # rather than "did the merged package earn anything?".
                    UserTags = [System.Collections.Generic.List[string]]::new()
                    TagSavings = @{}
                }
            }
            [void]$pkgAcc[$key].Tags.Add($savTag)
            if ($bundleReview -and $savTag -eq 'BUNDLE_OPPORTUNITY') {
                $userObj.BundleReview = $true
                $pkgAcc[$key].BundleReview = $true
            }
            $pkgAcc[$key].Users.Add($userObj)
            $pkgAcc[$key].UserTags.Add("$savTag")
            if ($rowBooksRoomRemoval -and $jointReviewClaimTags -contains "$savTag") {
                $userObj.JointReview = $true
            }
            # The paired step (see $pairedStep): only an account filed in the Teams Phone package carries a mark, and only where the breakdown records both cards booking (a row with no breakdown has no
            # booked amount, so it never passes). 'TwoAction' = the two are the
            # only contributors and add up to the row; 'Fallback' = both book but the account does not qualify and its amount is more than the swap's own. JointReview cannot coincide with either:
            # it needs a duplicate claim for the filing and a booked room removal as a third contributor.
            if ("$savTag" -eq $pairedStep.OwnTag -and $savActions.Contains($pairedStep.OtherTag)) {
                $pairOwnBooked = if ($bookedByTag.ContainsKey($pairedStep.OwnTag)) { $bookedByTag[$pairedStep.OwnTag] } else { [decimal]0 }
                $pairOtherBooked = if ($bookedByTag.ContainsKey($pairedStep.OtherTag)) { $bookedByTag[$pairedStep.OtherTag] } else { [decimal]0 }
                if ($pairOwnBooked -gt 0 -and $pairOtherBooked -gt 0) {
                    if ($bookedByTag.Count -eq 2 -and [math]::Abs($savings - ($pairOwnBooked + $pairOtherBooked)) -le $pairedStepTolerance) {
                        $userObj.PairedStep = @{ Kind = 'TwoAction'; OwnEUR = $pairOwnBooked; OtherEUR = $pairOtherBooked }
                    } elseif (($savings - $pairOwnBooked) -gt $pairedStepTolerance) {
                        $userObj.PairedStep = @{ Kind = 'Fallback' }
                    }
                } elseif ($alternativeFolded -and $pairOwnBooked -gt 0 -and ($savings - $pairOwnBooked) -gt $pairedStepTolerance) {
                    # A folded alternative pair beside another contributor (a guest route, an add-on reclaim): the swap does not deliver the account's whole amount.
                    $userObj.PairedStep = @{ Kind = 'Fallback' }
                }
            }
            $pkgAcc[$key].SavingsEUR += $savings
            if (-not $pkgAcc[$key].TagSavings.ContainsKey("$savTag")) { $pkgAcc[$key].TagSavings["$savTag"] = [decimal]0 }
            $pkgAcc[$key].TagSavings["$savTag"] += $savings
        } elseif ($savings -gt 0) {
            # No mapped savings action -- strand in the loud Unplanned appendix, but label
            # it under a meaningful tag. Skip compliance-lane tags (they never earn savings
            # and route to their own lane) so the euros surface under the action that
            # produced them, not under an unrelated leading compliance tag (crit gap 5).
            # Fully-unmapped tags carry no per-tag savings signal, so first-non-compliance
            # is the best available heuristic; fall back to $tags[0] if all are compliance.
            # An excluded advisory never labels the money (R1). On a row that has one, a tag the Savings Breakdown shows
            # as earning is preferred; rows without an exclusion keep the first-tag pick.
            $candidates = @($routable | Where-Object { -not $compActions.Contains($_) })
            $t = $null
            if ($excluded.Count -gt 0 -and $null -ne $earningTags) { $t = $candidates | Where-Object { $earningTags.Contains($_) } | Select-Object -First 1 }
            if (-not $t) { $t = $candidates | Select-Object -First 1 }
            if (-not $t) { $t = $routable | Select-Object -First 1 }
            if (-not $t) { $t = $tags[0] }
            if (-not $unplanned.ContainsKey($t)) { $unplanned[$t] = @{ Tag = $t; Users = 0; SavingsEUR = [decimal]0; ComplianceCostEUR = [decimal]0 } }
            $unplanned[$t].Users++; $unplanned[$t].SavingsEUR += $savings
        }

        if ($compTag) {
            $def = $actions[$compTag]
            $key = "C|$($def.Action)"
            if (-not $compAcc.ContainsKey($key)) {
                $compAcc[$key] = @{
                    Def = $def; Phase = [int]$def.Phase
                    Tags = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                    Users = [System.Collections.Generic.List[object]]::new()
                    ComplianceCostEUR = [decimal]0
                }
            }
            [void]$compAcc[$key].Tags.Add($compTag)
            if ($protectedRole -and $compTag -in 'CA_COMPLIANCE','CA_MDO_COMBINED','RISK_CA_COMPLIANCE','MDO_COMPLIANCE') {
                $compAcc[$key].ProtectedCount = 1 + [int]$compAcc[$key].ProtectedCount
            }
            $compAcc[$key].Users.Add($userObj)
            $compAcc[$key].ComplianceCostEUR += $comp
        } elseif ($comp -gt 0) {
            # Compliance cost and savings route independently -- a compliance cost whose tag is
            # unmapped must surface in Unplanned even when the user's savings were claimed by a
            # package (loud-appendix principle: money figures never vanish silently).
            $t = $routable | Select-Object -First 1
            if (-not $t) { $t = $tags[0] }
            if (-not $unplanned.ContainsKey($t)) { $unplanned[$t] = @{ Tag = $t; Users = 0; SavingsEUR = [decimal]0; ComplianceCostEUR = [decimal]0 } }
            $unplanned[$t].Users++; $unplanned[$t].ComplianceCostEUR += $comp
        }
    }

    # -- Unassigned-pool true-down package (Phase 1, synthetic tag UNASSIGNED_POOL) --
    # Mirrors the exec-summary Pool-Waste rule: paid, user-assignable, CapabilityStatus=Enabled SKUs only.
    $poolPackage = $null
    if ($SkuRows.Count -gt 0) {
        $poolSkus = [System.Collections.Generic.List[object]]::new()
        [decimal]$poolSavings = 0
        $poolDeadline = $null; $poolDeadlineDt = [datetime]::MaxValue
        foreach ($s in $SkuRows) {
            if ($null -eq $s) { continue }
            # Only the unassigned seats shown to be paid: a trial seat has nothing to true down.
            $paidPool = Get-LoaPaidPool -InventoryRow $s
            $avail = $paidPool.PaidAvailable
            $price = ConvertTo-RemDecimal $s.'Monthly Unit Price (EUR)' -Strict
            if ($avail -le 0 -or $price -le 0) { continue }
            # A tenant-level subscription is bought, not assigned: never a seat to true down (SummaryEngine's pool skips
            # the same set, by the same test -- the catalogue's list and the subscription's own AppliesTo flag).
            if (Test-SkuIsTenantLevel -Sku "$($s.'SkuPartNumber')" -SubscribedSkus @($s)) { continue }
            # Licensed per onboarded server: its Available count is no unassigned seat to true
            # down (Test-SkuIsPerServerLicense, shared with SummaryEngine's pool).
            if (Test-SkuIsPerServerLicense -Sku "$($s.'SkuPartNumber')") { continue }
            # DR-007 (PR #59 deferral): a Suspended/LockedOut/Warning subscription's SkuInventory row
            # still reports Available seats, but those seats can't be reassigned -- a "true them down"
            # instruction would be actionless. Property-guarded: a trimmed CSV lacking the column (or
            # a $null/empty value) keeps today's behavior (back-compat idiom, matches the Available/
            # AppliesTo guards above).
            $capStatus = "$($s.'CapabilityStatus')"
            if ($capStatus -and $capStatus -ne 'Enabled') { continue }
            $skuSave = [decimal]($avail * $price * 12)
            $poolSavings += $skuSave
            # "unassigned" lives on the modal's column header now, not every row (2026-07-13, Bruno ask)
            # A licence with seats left out says how many are unassigned in all, so the paid count is not read as every one.
            $seatText = if ($paidPool.NotCounted -gt 0) { "$avail paid of $($paidPool.Available) seat(s)" } else { "$avail seat(s)" }
            $poolSkus.Add(@{ UPN = "$($s.'SkuPartNumber')"; Name = Format-LoaLicenseList $s.SkuPartNumber $s.'Friendly Name'; Dept = $seatText; SavingsEUR = $skuSave })
            # The paid renewal date: the end of a trial is no deadline for a true-down.
            if ("$($s.'Subscription Status')" -eq 'Enabled' -and $paidPool.PaidRenewal) {
                $dt = [datetime]::MinValue
                if ([datetime]::TryParseExact($paidPool.PaidRenewal, 'dd/MM/yyyy',
                    [System.Globalization.CultureInfo]::InvariantCulture,
                    [System.Globalization.DateTimeStyles]::None, [ref]$dt) -and $dt -lt $poolDeadlineDt) {
                    $poolDeadlineDt = $dt; $poolDeadline = $paidPool.PaidRenewal
                }
            }
        }
        if ($poolSkus.Count -gt 0) {
            $poolDef = [PSCustomObject]@{ EffortBaseMin = 30; EffortPerUserMin = 5 }
            $poolHours = Get-PackageEffortHours -ActionDef $poolDef -UserCount $poolSkus.Count
            $poolPackage = [PSCustomObject]@{
                Action = 'True-down unassigned licenses'
                Tags = @('UNASSIGNED_POOL')
                Phase = 1
                RiskClass = 'Low'
                Prerequisites = @('Confirm seats are not reserved for planned onboarding', 'Annual subscriptions true down at renewal -- act before the deadline')
                Steps = 'Reduce seat counts at the next renewal; reassign reclaimed seats before buying new ones'
                VerificationQuestion = ''
                Users = @($poolSkus)
                UserCount = $poolSkus.Count
                SavingsEUR = $poolSavings
                ComplianceCostEUR = [decimal]0
                EffortHours = $poolHours
                Band = Get-PaybackBand -EffortHours $poolHours -HourlyRateEUR $rate -AnnualSavingsEUR $poolSavings
                DeadlineDate = $poolDeadline
            }
        }
    }

    # -- Teams Rooms Pro -> Basic tenant package (Phase 2, synthetic tag TEAMS_ROOMS_BASIC) --
    # The plan's twin of the executive summary's TENANT RIGHT-SIZING TOTAL (owner decision 2026-10-11: the Rooms
    # saving joined Estimated Optimization Potential). Without this package Totals.SavingsEUR would fall short of
    # that headline by exactly the Rooms amount. Both read ONE function (Get-TeamsRoomsBasicOpportunity), so they
    # cannot disagree; this side prices through the SkuInventory CSV's own 'Monthly Unit Price (EUR)' column, so the
    # plan prices exactly what its own CSV says and never needs the catalogue.
    #
    # Phase 2 is the right-sizing phase: the proposal's own text calls it the per-user-verified phase ("no change is
    # executed before confirmation"), and every Pro -> Basic style swap sits there. The rows are LICENCES (UPN = the
    # part number, like the pool's SKU pseudo-rows), not people: every consumer that counts users skips the tag.
    #
    # ATTRIBUTION RULE (the rows must sum to the package to the cent): the rooms that can move are spread over the
    # PRICED spellings in proportion to the rooms each holds, each row valued at its own unit price, so the rows add up
    # to the blended figure the executive summary prints; the last priced row absorbs the rounding remainder. A spelling
    # with no price row is listed at 0 -- its rooms are counted, never valued.
    $roomsPackage = $null
    if ($SkuRows.Count -gt 0) {
        $roomsPriceByPart = @{}
        $roomsNameByPart  = @{}
        foreach ($s in $SkuRows) {
            $roomsPart = "$($s.'SkuPartNumber')"
            $roomsPriceByPart[$roomsPart] = ConvertTo-RemDecimal $s.'Monthly Unit Price (EUR)'
            $roomsNameByPart[$roomsPart]  = Format-LoaLicenseList $roomsPart $s.'Friendly Name'
        }
        $roomsPriceOf = { param($part) if ($roomsPriceByPart.ContainsKey("$part")) { $roomsPriceByPart["$part"] } else { [decimal]0 } }.GetNewClosure()
        $rooms = Get-TeamsRoomsBasicOpportunity -Skus $SkuRows -PriceOf $roomsPriceOf
        if ($rooms.AnnualSavings -gt 0) {
            $roomsUsers = [System.Collections.Generic.List[object]]::new()
            $roomsPricedCount = @($rooms.ProDetail | Where-Object { $_.Priced }).Count
            [decimal]$roomsAllocated = 0
            $roomsPricedSeen = 0
            foreach ($d in @($rooms.ProDetail)) {
                [decimal]$share = 0
                if ($d.Priced) {
                    $roomsPricedSeen++
                    if ($roomsPricedSeen -eq $roomsPricedCount) {
                        $share = $rooms.AnnualSavings - $roomsAllocated
                    } else {
                        $share = [math]::Round(($d.MonthlyUnitPrice * $rooms.PricedEligibleDowngrades * $d.ConsumedUnits * 12) / $rooms.PricedProConsumed, 2)
                        $roomsAllocated += $share
                    }
                }
                $roomsName = if ($roomsNameByPart["$($d.SkuPartNumber)"]) { $roomsNameByPart["$($d.SkuPartNumber)"] } else { "$($d.SkuPartNumber)" }
                $roomsUsers.Add(@{ UPN = "$($d.SkuPartNumber)"; Name = $roomsName; Dept = "$($d.ConsumedUnits) room(s)"; SavingsEUR = $share })
            }
            $roomsDef   = [PSCustomObject]@{ EffortBaseMin = 30; EffortPerUserMin = 10 }
            $roomsHours = Get-PackageEffortHours -ActionDef $roomsDef -UserCount $roomsUsers.Count
            $roomsPackage = [PSCustomObject]@{
                Action = 'Move Teams Rooms Pro devices to the free Basic licence'
                Tags = @('TEAMS_ROOMS_BASIC')
                Phase = 2
                RiskClass = 'Low'
                Prerequisites = @('Confirm each room runs on certified Teams Rooms hardware (Basic requires it)', 'Basic is limited to 25 devices per tenant; the count here respects the free slots left')
                Steps = 'Assign Teams Rooms Basic to the selected rooms, then remove their Pro licence at the next renewal'
                VerificationQuestion = ''
                Users = @($roomsUsers)
                UserCount = $roomsUsers.Count
                SavingsEUR = $rooms.AnnualSavings
                ComplianceCostEUR = [decimal]0
                EffortHours = $roomsHours
                Band = Get-PaybackBand -EffortHours $roomsHours -HourlyRateEUR $rate -AnnualSavingsEUR $rooms.AnnualSavings
                DeadlineDate = $null
            }
        }
    }

    # Materialize packages as PSCustomObjects -- Measure-Object/Sort-Object property
    # resolution and the renderers (Plans 2/3) need real properties, not hashtable keys
    $newPackage = {
        param($acc, [bool]$isCompliance)
        $def = $acc.Def
        # A paid tag normally lists only the accounts it earns money for.
        # The conditional 278 review is retained explicitly with separate instructions.
        # A row can be conditionally zeroed by a hedge (the Cloud PC provisioning-age floor, the
        # onboarding-window hedge, a hold-bound shared mailbox that must NOT be unlicensed) and
        # still carry the savings-lane tag that routes it here -- so it appeared in an action
        # list telling the consultant to reclaim or unlicense it, with EUR 0 beside its name.
        #
        # The discriminator is the member's OWN ROUTING TAG's total, not the user's own figure,
        # not the Hygiene flag, and NOT the package total. Measured on the reference run: 163 of
        # 255 memberships book EUR 0, and most legitimately -- 'Downgrade Business Premium to
        # Standard' (94 users) and 'Right-size resource-account licensing' (29) are whole reviews
        # that book nothing for ANYONE, and both are Hygiene:false, so suppressing per-user or on
        # Hygiene would delete them outright. A tag that earns nothing all run IS the review; a
        # zero member under a tag that DID earn is the odd one out -- the hedged row that must
        # not be actioned.
        #
        # Keyed per TAG rather than per package because the package key is "<phase>|<Action>" and
        # four Actions are shared by two tags each -- two of those pairs mix a Hygiene review tag
        # with a money-earning sibling ('Downgrade Business Standard to Basic' merges BIZ_DOWNGRADE
        # with BIZ_BASIC_REVIEW; 'Consolidate stacked add-ons to suite' merges FRANKENSTEIN with
        # FRANKENSTEIN_FRONTLINE). On a package total the review members are purged the moment any
        # sibling books money, landing in no package and not in Unplanned either -- silently
        # deleting exactly the population this filter exists to protect. Verified: 3 of 5 synthetic
        # members vanished under the package-total form. Per-tag can only ever remove a SUBSET of
        # what per-package removed, so it is strictly the safer of the two.
        #
        # Money is untouched: SavingsEUR below is the pre-filter accumulator total and is never
        # recomputed from the kept members, so no package total, tier subtotal or headline moves.
        # The stronger claim -- that the rendered member figures still SUM to the package total --
        # holds only because per-row savings are non-negative (see the clamp note below): the keep
        # condition drops on `-le 0`, so a hypothetical NEGATIVE member would leave the list while
        # its contribution stayed in the total, and the dashboard renders both figures side by
        # side. Unreachable from real pipeline output; documented rather than defended against,
        # because `-ne 0` would instead show a negative euro figure to a customer.
        # No `-and $acc.SavingsEUR -gt 0` short-circuit here: with a per-tag rule it would be a
        # provable no-op (a zero package total means every tag total is zero, so the loop keeps
        # everyone anyway) and therefore un-mutatable code -- removing it changed no test.
        # That proof assumes per-row savings are NON-NEGATIVE, which this pure transform does not
        # enforce itself: OutputWriter.psm1:141 clamps with [math]::Max([decimal]0, ...) before any
        # figure reaches the CSV. A hand-edited CSV carrying a negative could net a tag total to
        # zero beside a real earner, and the member would then be KEPT -- the safe direction (a
        # hedge stays visible; a real finding is never hidden), which is why this is documented
        # rather than defended against.
        #
        # `-not $isCompliance` is KEPT even though it currently reads as a no-op, and the
        # difference matters: it is a LANE BOUNDARY, not a redundant condition. Compliance
        # accumulators are built without UserTags/TagSavings, so every member there resolves to
        # tagEarned=0 and is kept regardless -- an accident of that accumulator's shape, not an
        # intent. Give it those keys one day and this filter would start deleting compliance
        # members silently. Mutating it to $true kills no test; that is expected, not a reason
        # to delete it.
        #
        # It is NOT a StrictMode guard, though it looks like one. Both post-processors run
        # `Set-StrictMode -Version Latest`, under which `$acc.UserTags` on a compliance
        # accumulator WOULD throw PropertyNotFoundException -- but Set-StrictMode does not cross
        # into a module's own session state, and this module never sets it, so the read returns
        # $null here. Measured both halves directly; do not re-derive it from the caller's mode.
        $accUsers = @($acc.Users)
        if (-not $isCompliance -and $attributionMeasured) {
            $kept = [System.Collections.Generic.List[object]]::new()
            for ($ui = 0; $ui -lt $accUsers.Count; $ui++) {
                $uTag = if ($ui -lt $acc.UserTags.Count) { $acc.UserTags[$ui] } else { '' }
                $tagEarned = if ($uTag -and $acc.TagSavings.ContainsKey($uTag)) { [decimal]$acc.TagSavings[$uTag] } else { [decimal]0 }
                # Card 278 deliberately retains its review members beside paid consolidations.
                if ($accUsers[$ui].SavingsEUR -gt 0 -or $tagEarned -le 0 -or $accUsers[$ui].BundleReview) { $kept.Add($accUsers[$ui]) }
            }
            $accUsers = @($kept)
        }
        $ovh = if (-not $isCompliance -and [int]$def.Phase -eq 2) { $overhead } else { 0 }
        $hours = Get-PackageEffortHours -ActionDef $def -UserCount $accUsers.Count -ConfirmationOverheadMin $ovh
        $sav = if ($isCompliance) { [decimal]0 } else { $acc.SavingsEUR }
        # The step for a package holding joint-review members (see $jointReviewStep): every member -> the review instruction alone; some -> the ordinary step with
        # the exception named and counted, then the review instruction. Counted over the members the package lists.
        $jointCount = @($accUsers | Where-Object { $_ -is [System.Collections.IDictionary] -and $_.Contains('JointReview') -and $_['JointReview'] }).Count
        $pkgSteps = "$($def.Steps)"
        if ($IncludePresentation) {
            $displayEvidence = @{ ExchangeVerified = $exoVerified }
            $counts = Get-RemPresentationCounts $accUsers $displayRows
            if ($counts) { $displayEvidence.Counts = $counts }
        }
        if (-not $isCompliance -and $jointCount -gt 0) {
            if ($IncludePresentation) { $displayEvidence.JointCount = $jointCount }
            $pkgSteps = if ($jointCount -ge $accUsers.Count) { $jointReviewStep }
                        else { "$($def.Steps), except on the $jointCount room or equipment account(s) whose assessment also lists another license for removal; For those accounts: $jointReviewStep" }
        }
        # The paired step (see $pairedStep). Every member a two-action account (the same two amounts) -> the step names both actions and says they apply to every account in the package; every member
        # marked but none two-action -> the fallback sentence; anything else with a marked member -> the MIXED sentence. A mixed package never gets the second action as a package-wide step.
        if (-not $isCompliance) {
            $pairMembers = @($accUsers | Where-Object { $_ -is [System.Collections.IDictionary] -and $_.Contains('PairedStep') })
            if ($pairMembers.Count -gt 0) {
                $pairTwo = @($pairMembers | Where-Object { $_['PairedStep'].Kind -eq 'TwoAction' })
                $pairAlike = ($pairTwo.Count -eq $accUsers.Count)
                foreach ($pairMember in $pairTwo) {
                    if ($pairMember['PairedStep'].OwnEUR -ne $pairTwo[0]['PairedStep'].OwnEUR -or $pairMember['PairedStep'].OtherEUR -ne $pairTwo[0]['PairedStep'].OtherEUR) { $pairAlike = $false }
                }
                if ($pairAlike) {
                    $pairOwnDef = $actions[$pairedStep.OwnTag]
                    $pairOtherDef = $actions[$pairedStep.OtherTag]
                    $pairInvariant = [System.Globalization.CultureInfo]::InvariantCulture
                    $pairOwnText = $pairTwo[0]['PairedStep'].OwnEUR.ToString('0.00', $pairInvariant)
                    $pairOtherText = $pairTwo[0]['PairedStep'].OtherEUR.ToString('0.00', $pairInvariant)
                    $pairBothText = ($pairTwo[0]['PairedStep'].OwnEUR + $pairTwo[0]['PairedStep'].OtherEUR).ToString('0.00', $pairInvariant)
                    if ($IncludePresentation) {
                        $displayEvidence.Pair = 'TwoAction'
                        $displayEvidence.Estimates = @($pairBothText, $pairOwnText, $pairOtherText)
                    }
                    $pkgSteps = "$pkgSteps; this package also carries $($pairOtherDef.Action) on every account in it (EUR $pairOtherText per account): $($pairOtherDef.Steps); each account in this package books EUR $pairBothText in all, $($pairOwnDef.Action) (EUR $pairOwnText) plus $($pairOtherDef.Action) (EUR $pairOtherText), counted once"
                } elseif ($pairMembers.Count -eq $accUsers.Count -and $pairTwo.Count -eq 0) {
                    if ($IncludePresentation) { $displayEvidence.Pair = 'Fallback' }
                    $pkgSteps = "$pkgSteps; $pairedStepFallback"
                } else {
                    if ($IncludePresentation) { $displayEvidence.Pair = 'Mixed' }
                    $pkgSteps = "$pkgSteps; $pairedStepFallbackMixed"
                }
            }
        }
        $prereqs = @($def.Prerequisites)
        if (-not $exoVerified) {
            # Swap the whole verified-claim parenthetical, not just a phrase inside it --
            # trailing clauses ("hold-bound users are flagged Review...", "excluded from
            # this package") describe guards that never fired on a no-EXO run.
            $prereqs = @($prereqs | ForEach-Object {
                # Cause-neutral (2026-07-26): "was not collected" is false on a hybrid tenant
                # that DID collect, for hundreds of other mailboxes -- and it sends the
                # operator to investigate a fetch that worked. Covers both triggers.
                "$_" -replace '\(already verified by the audit[^)]*\)',
                    '(could not be verified by the audit -- Exchange Online mailbox data is unavailable for some or all of these accounts; check manually before acting)'
            })
        }
        if ($acc.BundleReview) {
            $reviewCount = @($accUsers | Where-Object BundleReview).Count
            $paidCount = @($accUsers | Where-Object SavingsEUR -gt 0).Count
            $reviewLead = if ($reviewCount -eq 1) { '1 account remains under review' } else { "$reviewCount accounts remain under review" }
            $paidLead = if ($paidCount -eq 1) { '1 account contributes savings' } else { "$paidCount accounts contribute savings" }
            $lead = if ($paidCount) { "$paidLead. $reviewLead with no savings included." } else { "$reviewLead with no savings included." }
            $advice = 'For Apps for enterprise, consolidation depends on resolving high-privilege access and meeting desktop application requirements.'
            if ($paidCount) { $advice += ' For accounts with savings, consider activating Business Standard before releasing the standalone licenses.' }
            $pkgSteps = "$lead $advice"
        }
        if ($acc.ProtectedCount) {
            $coverageTag = @($acc.Tags)[0]
            $coverage = switch ($coverageTag) {
                MDO_COMPLIANCE { 'Defender for Office 365 Plan 1' }
                RISK_CA_COMPLIANCE { 'Microsoft Entra ID P2' }
                CA_MDO_COMBINED { 'Microsoft Entra ID P1 and Defender for Office 365 Plan 1' }
                default { 'Microsoft Entra ID P1' }
            }
            # Retain site-specific safeguards alongside the privileged account advice.
            $stockChoices = @('Decision: license up (Entra P1) or rescope the policy',
                'Decision: license up (Entra P2) or remove risk conditions', 'Decision per population: license up or rescope',
                'Decision: license up (MDO P1) or rescope the policy')
            $protected = $acc.ProtectedCount
            $others = $accUsers.Count - $protected
            $subject = if ($protected -eq 1) { 'the account' } else { "the $protected accounts" }
            $protection = if ($coverageTag -eq 'MDO_COMPLIANCE') { 'mail' } else { 'sign-in' }
            $prereqs = @($prereqs | Where-Object { $_ -notin $stockChoices }) +
                "Existing $protection protection should remain in place during the licensing review."
            $lead = if ($accUsers.Count -eq 1) { 'This account has confirmed or possible high privilege.' }
                    elseif ($protected -eq 1) { "1 of $($accUsers.Count) accounts has confirmed or possible high privilege." }
                    else { "$protected of $($accUsers.Count) accounts have confirmed or possible high privilege." }
            $advice = "For $subject with confirmed or possible high-privilege roles, consider $coverage coverage while retaining existing protection."
            if ($others) {
                $rest = if ($others -eq 1) { 'the other account' } else { "the other $others accounts" }
                $advice += " For $rest, consider $coverage coverage or a review of policy scope with the security owner. Any reduction in protection requires explicit approval."
            }
            $pkgSteps = $advice
        }
        if ($IncludePresentation -and ($acc.BundleReview -or $acc.ProtectedCount)) {
            $displayEvidence.PrivilegeReview = @{ Lead=$lead; Advice=$advice; Bundle=[bool]$acc.BundleReview }
        }
        $finalPackage = [PSCustomObject]@{
            Action = "$($def.Action)"
            Tags   = @($acc.Tags)
            Phase  = [int]$def.Phase
            RiskClass = "$($def.RiskClass)"
            Prerequisites = $prereqs
            Steps  = $pkgSteps
            VerificationQuestion = if ($def.PSObject.Properties['VerificationQuestion']) { "$($def.VerificationQuestion)" } else { '' }
            Users  = @($accUsers)
            UserCount = $accUsers.Count
            SavingsEUR = $sav
            ComplianceCostEUR = if ($isCompliance) { $acc.ComplianceCostEUR } else { [decimal]0 }
            EffortHours = $hours
            Band = Get-PaybackBand -EffortHours $hours -HourlyRateEUR $rate -AnnualSavingsEUR $sav
            DeadlineDate = $null   # pool package only; per-user packages have no renewal deadline
        }
        if ($IncludePresentation) { $finalPackage | Add-Member NoteProperty DisplayEvidence $displayEvidence }
        $finalPackage
    }

    $phases = foreach ($n in 1..3) {
        # NO UserCount -gt 0 guard here, deliberately: the filter above provably cannot empty a
        # package. A tag that earned nothing keeps ALL its members, and a tag that earned something
        # keeps at least the member who earned it (per-row savings are non-negative -- clamped at
        # OutputWriter.psm1:141, see the note at the filter -- so a positive tag total needs a
        # positive member). Every member therefore belongs to a tag that kept someone. A guard for
        # the empty state would be unfalsifiable code, and the test that claimed to cover it never
        # reached it.
        $pkgs = @($pkgAcc.Values | Where-Object { $_.Phase -eq $n } |
            ForEach-Object { & $newPackage $_ $false })
        if ($n -eq 1 -and $poolPackage) { $pkgs = @($pkgs) + @($poolPackage) }
        if ($n -eq 2 -and $roomsPackage) { $pkgs = @($pkgs) + @($roomsPackage) }
        $pkgs = @($pkgs | Sort-Object -Property SavingsEUR -Descending)
        [PSCustomObject]@{ Number = $n; Packages = $pkgs }
    }
    $compliance = @($compAcc.Values | ForEach-Object { & $newPackage $_ $true } |
        Sort-Object -Property ComplianceCostEUR -Descending)

    # Measure-Object -Sum always returns a [double]. ConvertTo-StableDecimal (Helpers.psm1) turns it back into the decimal
    # .NET 10 gave; a plain [decimal] cast on .NET 11 (PowerShell 7.7) keeps the double's binary error (489.60000000000002...).
    $totSav   = ConvertTo-StableDecimal (($phases | ForEach-Object { $_.Packages } | Measure-Object -Property SavingsEUR -Sum).Sum + 0)
    $totHours = ConvertTo-StableDecimal (($phases | ForEach-Object { $_.Packages } | Measure-Object -Property EffortHours -Sum).Sum + 0)
    # $distinctUsers (built above, once per row) is NOT a sum of package UserCount,
    # which would count the pool package's unassigned-SKU rows as "users" and would
    # miss users whose only action is in the compliance lane -- it's pool-free by
    # construction (the pool package is built separately, below) and a row landing
    # in both lanes is only ever added once (decided per-row, not per-accumulator).
    # PR #59 built $distinctUsers per-row (never a sum of package UserCount). The emit-time
    # filter above can now remove a user from the only savings package they joined -- the
    # single-claimant rule guarantees at most one -- so a row can end up represented nowhere.
    # Subtract exactly those, and ONLY those: a suppressed user who still has a compliance
    # action is still in scope. Blank-UPN rows keep PR #59's per-row sentinel and are left
    # counted, which is both the pre-existing behaviour and the conservative direction.
    # .Trim() on BOTH sides is load-bearing, not cosmetic: $distinctUsers stores the TRIMMED UPN
    # (see $rowUpn above) while $userObj.UPN keeps the raw cell, and OrdinalIgnoreCase does not
    # ignore whitespace -- so a padded UPN in a hand-edited CSV would miss here and subtract a
    # user who is visibly IN a rendered package. Measured before the fix: a padded row booking
    # EUR 452.40 rendered with UserCount=1 while Totals.UserCount read 0.
    $survivingUpns = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($pkg in @($phases | ForEach-Object { $_.Packages })) {
        # The synthetic pool package's "Users" are SKU pseudo-rows reusing UPN for a part number
        # (ENTERPRISEPACK, ...), and the Teams Rooms package's are licence pseudo-rows the same way
        # (MEETING_ROOM, ...). Excluded explicitly rather than relying on a part number never
        # colliding with a real UPN -- both renderers already skip them the same way.
        if (@($pkg.Tags) -contains 'UNASSIGNED_POOL' -or @($pkg.Tags) -contains 'TEAMS_ROOMS_BASIC') { continue }
        foreach ($u in @($pkg.Users)) { if ("$($u.UPN)".Trim()) { [void]$survivingUpns.Add("$($u.UPN)".Trim()) } }
    }
    foreach ($cp in $compliance) {
        foreach ($u in @($cp.Users)) { if ("$($u.UPN)".Trim()) { [void]$survivingUpns.Add("$($u.UPN)".Trim()) } }
    }
    $totUsers = @($distinctUsers | Where-Object { $_ -like '<blank-upn-*' -or $survivingUpns.Contains("$_") }).Count
    $totComp  = ConvertTo-StableDecimal (($compliance | Measure-Object -Property ComplianceCostEUR -Sum).Sum + 0)

    # -- Target-license model (base-license-only view, T2b) -----------------------------------
    # A SECOND pass over $UserRows, deliberately not folded into the packaging loop above: that loop
    # skips a row with no tags (`continue`), and a no-findings row is exactly the correctly-sized
    # population this view exists to report. It reads only what the first pass DECIDED
    # ($savTagByRow), never how it decided it.
    #
    # FAIL CLOSED. No -SkuData, or anything in the chain throwing, attaches the EMPTY aggregate --
    # the full-shape object with zero money and the disclaimer, never $null and never a missing key.
    # T3/T4 read those fields unguarded, so a stub or a null would turn a data problem into a
    # renderer crash, and the remediation plan itself must never fail because of this view.
    $targetLicense = $null
    if ($null -ne $SkuData) {
        try {
            $tlCtx = Get-TargetTenantContext -SkuRows $SkuRows -SkuData $SkuData
            # The SkuRows-loaded precondition Get-TargetTenantContext documents and hands to this
            # caller: with zero rows it cannot tell a failed/absent SkuInventory CSV from a genuine
            # zero-seat tenant, and answers Seats=0 -> gate OPEN. Business targets must not be
            # offered off an inventory nobody read, so the gate closes here instead. (Currently
            # latent -- Build-TargetLicenseModel does not consume the flag yet -- but passing a
            # knowingly-unfounded $true forward is what plants the landmine for the first consumer.)
            $tlBizFeasible = ([bool]$tlCtx.BusinessTargetsFeasible -and @($SkuRows).Count -gt 0)
            $tlRecords = [System.Collections.Generic.List[object]]::new()
            $tlOrdinal = 0
            foreach ($row in $UserRows) {
                $tlOrdinal++
                $rSavTag = ''
                $rSav    = [decimal]0
                if ($savTagByRow.ContainsKey($tlOrdinal)) {
                    $rSavTag = [string]$savTagByRow[$tlOrdinal].Tag
                    $rSav    = [decimal]$savTagByRow[$tlOrdinal].Savings
                }
                $planCtx = @{
                    # gap#3: pass the tenant family through UNCHANGED, 'Mixed' included.
                    # Build-TargetLicenseModel derives each user's own ladder from their base tier;
                    # pre-flattening 'Mixed' to 'Enterprise' here would put every Business user on
                    # the Enterprise ladder and suppress the aggregate's FamilyLine.
                    Family                  = $tlCtx.Family
                    BusinessTargetsFeasible = $tlBizFeasible
                    # Both keys are ALWAYS supplied, 0 included, so Build-TargetLicenseModel never
                    # falls back to re-reading the row's own savings cell: the plan's attribution is
                    # the single source of truth for what was booked, and one place decides it.
                    #
                    # WHAT THIS DOES NOT DO -- and the earlier note here claimed it did: it does not
                    # keep an Unplanned row's base move out of Committed. $savTagByRow carries an
                    # entry for EVERY row, including the unclaimed ones (Tag = '', Savings = that
                    # row's own money), so an Unplanned row arrives at Build with an empty tag and a
                    # NON-zero amount -- which is exactly Test-SliceRealized's CSV-only fallback
                    # ("any realizing tag present AND the row booked money"), and it buckets
                    # Committed. Supplying the key changes nothing there, because the amount it
                    # supplies is the same number the fallback would have read.
                    # What actually keeps that from happening is that no base-realizing tag can BE
                    # unplanned: every one of them has a savings-lane RemediationActions.json entry,
                    # so a row carrying one always gets a real $savTag here. That is the load-bearing
                    # invariant, and it is drift-guarded in tests/TargetLicense.Tests.ps1 rather than
                    # left to this comment.
                    RealizedSavingsTag      = $rSavTag
                    RealizedSavingsEUR      = $rSav
                }
                $rec = Build-TargetLicenseModel -UserRow $row -SkuData $SkuData -PlanContext $planCtx
                # Build returns $null for a row outside the population altogether (a truly
                # unlicensed account). Filter HERE: Get-TargetLicenseAggregate's -Rows is
                # [Parameter(Mandatory)][object[]], and PowerShell's implicit not-null check
                # applies to collection ELEMENTS -- an unfiltered list is rejected at bind time.
                if ($null -ne $rec) { [void]$tlRecords.Add($rec) }
            }
            $targetLicense = Get-TargetLicenseAggregate -Rows @($tlRecords.ToArray())
        } catch {
            # Write-Warning, not Write-Log: Write-Log only ever writes to $script:logFile, and the
            # standalone post-processors never call Initialize-LogFile -- so a Write-Log WARN here
            # would be completely invisible in exactly the runs this path exists for. (It is also
            # not guaranteed to resolve from this module's session state on a bare import.)
            Write-Warning "target-license model failed -- attaching an empty aggregate. $($_.Exception.Message)"
            $targetLicense = Get-TargetLicenseAggregate -Rows @()
        }
    } else {
        # An EXPLICITLY bound $null is a caller malfunction, not a legacy call: the production
        # shape is Initialize-SkuData having returned nothing. Warn on that, stay silent for the
        # callers that simply never pass the parameter (every pre-T2b caller and test).
        if ($PSBoundParameters.ContainsKey('SkuData')) {
            Write-Warning 'target-license model skipped -- -SkuData was supplied as null; check that Initialize-SkuData ran before this call.'
        }
        $targetLicense = Get-TargetLicenseAggregate -Rows @()
    }

    return @{
        Phases = @($phases)
        ComplianceLane = $compliance
        Unplanned = @($unplanned.Values | ForEach-Object { [PSCustomObject]$_ } | Sort-Object -Property SavingsEUR -Descending)
        Totals = @{
            SavingsEUR = $totSav
            EffortHours = $totHours
            UserCount = $totUsers
            ComplianceCostEUR = $totComp
            Band = Get-PaybackBand -EffortHours $totHours -HourlyRateEUR $rate -AnnualSavingsEUR $totSav
        }
        # 5th key (T2b). Additive: the four keys above are byte-identical with or without -SkuData.
        TargetLicense = $targetLicense
    }
}

Export-ModuleMember -Function @(
    'ConvertTo-RemDecimal',
    'Import-RemediationActions',
    'Get-EngagementConfig',
    'Get-PackageEffortHours',
    'Get-PaybackBand',
    'Build-RemediationPlan'
)
