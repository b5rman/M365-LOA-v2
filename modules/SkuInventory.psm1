# SkuInventory.psm1 - SKU inventory, CPC, Cloud Licensing, license maps
# Extracted from M365-LOA.ps1 Section 5 (lines 1511-2318)

# Internal helper -- the earlier of two nextLifecycleDateTime values, keeping the current one when the candidate cannot
# be read. TryParse (InvariantCulture/RoundtripKind) -- a malformed or sentinel value must not throw and silently kill
# all lifecycle data for the run.
function Select-LoaEarlierLifecycle {
    param($Current, $Candidate)
    $invariant = [System.Globalization.CultureInfo]::InvariantCulture
    $roundtrip = [System.Globalization.DateTimeStyles]::RoundtripKind
    $newDate = [datetime]::MinValue
    if (-not [datetime]::TryParse($Candidate, $invariant, $roundtrip, [ref]$newDate)) { return $Current }
    $oldDate = [datetime]::MinValue
    if ($Current -and [datetime]::TryParse($Current, $invariant, $roundtrip, [ref]$oldDate) -and $newDate -ge $oldDate) { return $Current }
    return $Candidate
}

# Internal helper -- aggregates a single subscription record into the lifecycle map.
# Used by Read-LoaSubscriptionLifecycle. Exposed for InModuleScope tests.
# Status filter rationale: NextLifecycle should reflect the next renewal of *active*
# coverage, not the expiry date of a disabled sub the customer no longer uses. A tenant
# that retains a Suspended Monthly sub alongside a live Annual sub of the same SKU
# would otherwise have the Suspended date (often in the past) win the MIN comparison
# and produce a false "expired" alert -- repro: a reference tenant, Business Premium.
function Add-SubscriptionToLifecycleMap {
    param(
        [Parameter(Mandatory)][hashtable]$Map,
        [Parameter(Mandatory)][hashtable]$Subscription
    )
    $sku = $Subscription['skuPartNumber']
    if (-not $sku) { return }
    $subStatus      = $Subscription['status']
    $subLifecycle   = $Subscription['nextLifecycleDateTime']
    $isActiveStatus = $subStatus -in @('Enabled','Active','Warning')
    # companySubscription.isTrial (Graph v1.0): only active-status subscriptions
    # contribute -- a lapsed trial next to a live paid sub must not flag the SKU
    $subIsTrial     = ($isActiveStatus -and $Subscription['isTrial'] -eq $true)
    # The paid/trial split the unassigned pool reads (Get-LoaPaidPool): a seat is PAID only on an active subscription
    # whose isTrial is the boolean false. An active subscription with no such flag, or no seat count, is neither --
    # it is counted in UnclassifiedSubscriptions and the licence's split reads as not established.
    $flag    = $Subscription['isTrial']
    $isSized = $null -ne $Subscription['totalLicenses']
    $isPaid  = ($isActiveStatus -and $isSized -and $flag -is [bool] -and -not $flag)
    $isUnclassified = ($isActiveStatus -and (-not $isSized -or $flag -isnot [bool]))
    if (-not $Map.ContainsKey($sku)) {
        $Map[$sku] = @{
            Status         = $subStatus
            NextLifecycle  = if ($isActiveStatus) { $subLifecycle } else { $null }
            TotalLicenses  = 0
            TrialLicenses  = 0
            SubscriptionId = $Subscription['id']
            IsTrial        = $false
            PaidLicenses   = 0
            PaidNextLifecycle         = $null
            UnclassifiedSubscriptions = 0
            # Set by Read-LoaSubscriptionLifecycle once the last page was read.
            ListComplete   = $false
        }
    }
    $existing = $Map[$sku]
    $stateRank = @{ 'Enabled' = 0; 'Active' = 0; 'Warning' = 1; 'Suspended' = 2; 'LockedOut' = 3; 'Expired' = 4 }
    $newRank = if ($stateRank.ContainsKey($subStatus))      { $stateRank[$subStatus] }      else { 99 }
    $curRank = if ($stateRank.ContainsKey($existing.Status)) { $stateRank[$existing.Status] } else { 99 }
    if ($newRank -lt $curRank) { $existing.Status = $subStatus }
    if ($subLifecycle -and $isActiveStatus) {
        $existing.NextLifecycle = Select-LoaEarlierLifecycle -Current $existing.NextLifecycle -Candidate $subLifecycle
    }
    $existing.TotalLicenses += [int]($Subscription['totalLicenses'])
    # EX-22 CLOSED: trial seats accumulated SEPARATELY. The blocker was never the API --
    # /directory/subscriptions carries totalLicenses and isTrial per SUBSCRIPTION, and this
    # aggregator merged every subscription of a partnumber into one TotalLicenses with a
    # sticky IsTrial. subscribedSkus cannot separate them (one aggregate row per SKU); this
    # map can, and the 300-cap row needs the split to state a trial figure at all.
    if ($subIsTrial) { $existing.TrialLicenses += [int]($Subscription['totalLicenses']) }
    if ($subIsTrial) { $existing.IsTrial = $true }
    if ($isPaid) {
        $existing.PaidLicenses += [int]($Subscription['totalLicenses'])
        # A trial's end is no paid renewal date, so the paid one is kept apart.
        if ($subLifecycle) { $existing.PaidNextLifecycle = Select-LoaEarlierLifecycle -Current $existing.PaidNextLifecycle -Candidate $subLifecycle }
    }
    if ($isUnclassified) { $existing.UnclassifiedSubscriptions++ }
}

# Internal helper -- reads every page of /directory/subscriptions into the lifecycle map. A failed page throws to the
# caller and leaves every entry ListComplete = $false: a partial list cannot show how many seats are paid.
function Read-LoaSubscriptionLifecycle {
    param([Parameter(Mandatory)][hashtable]$Map)
    $subUri = "https://graph.microsoft.com/v1.0/directory/subscriptions"
    while ($subUri) {
        $subResp = Invoke-GraphWithRetry -Method GET -Uri $subUri
        foreach ($sub in $subResp['value']) {
            Add-SubscriptionToLifecycleMap -Map $Map -Subscription $sub
        }
        $subUri = $subResp['@odata.nextLink']
    }
    foreach ($entry in $Map.Values) { $entry.ListComplete = $true }
}

# Internal helper -- the ServicePlanName -> suiteIncludes token map. Not exported; reached from
# tests via InModuleScope and from tools/SeatSweep.Worker.ps1 through this module's own scope, so
# the seat sweep resolves a grid seat's disabled plans with the code the audit runs.
#
# A disabled service plan reaches the scenarios under its Microsoft name AND, when that name is
# not itself a suiteIncludes token, under the token it stands for: Get-LoaEffectiveSkuSet
# (Helpers.psm1, called by UserContext.psm1) takes from each held licence's suiteIncludes row what
# that licence has switched off (the flat set for a user the per-licence map has no entry for), so
# only the token takes the capability out of EffectiveSkuSet. A plan name matches a token when both
# read the same with '_S_' folded to '_' and every underscore dropped (EXCHANGE_S_ARCHIVE ->
# EXCHANGE_ARCHIVE).
#
# A plan the rule cannot place gets an EXPLICIT entry in this table, used whenever the tenant
# carries the plan and the catalogue the token -- and the table's tokens are the ONLY ones whose
# switch-off Get-LoaUserDisabledPlanSet attributes per licence. Each entry's plan carries a
# capability across licences of different kinds -- a suite's row and licences with no row of
# their own -- which a flat token would switch off on all of them at once. Microsoft Learn,
# "Product names and service plan identifiers for licensing":
#   - EXCHANGE_S_ARCHIVE_ADDON is Exchange Online Archiving inside Business Premium, its no-Teams
#     editions, the archiving add-on and the Microsoft 365 F5 Security + Compliance and F5
#     Compliance add-ons (read 2026-10-01/02). Folded it reads EXCHANGEARCHIVEADDON, which no token
#     does, so a switched-off one used to leave the archive looking switched on everywhere.
#   - BI_AZURE_P2 is Power BI Pro (service plan 70d33638-9c74-4d01-bfd3-562de28bd4ba) inside
#     Microsoft 365 E5 and Office 365 E5 -- and every other catalogue row carrying POWER_BI_PRO
#     that the page lists -- in the Power BI Pro licence and in Power BI Premium Per User (read
#     2026-10-06; the page's table last updated 2026-08-19). Folded it reads BIAZUREP2, which no
#     token does, so a suite's switched-off Power BI Pro still read as live, and 070 put a
#     standalone Power BI Pro beside it forward at High though it was the only live copy.
$script:LoaExplicitPlanAliases = @{
    'EXCHANGE_S_ARCHIVE_ADDON' = 'EXCHANGE_ARCHIVE'
    'BI_AZURE_P2'              = 'POWER_BI_PRO'
}

function Get-LoaPlanNameToStringIdMap {
    param(
        [AllowEmptyCollection()][string[]]$ServicePlanNames,
        [Parameter(Mandatory)][System.Collections.IDictionary]$SuiteIncludes
    )
    $explicitAliases = $script:LoaExplicitPlanAliases
    $allSuiteIncludeValues = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($vals in $SuiteIncludes.Values) {
        foreach ($v in $vals) { [void]$allSuiteIncludeValues.Add($v) }
    }
    $planNameToStringId = @{}
    foreach ($spName in $ServicePlanNames) {
        if (-not $spName) { continue }
        if ($allSuiteIncludeValues.Contains($spName)) { continue }
        if ($planNameToStringId.ContainsKey($spName)) { continue }
        if ($explicitAliases.ContainsKey($spName) -and $allSuiteIncludeValues.Contains($explicitAliases[$spName])) {
            $planNameToStringId[$spName] = $explicitAliases[$spName]
            continue
        }
        $spNorm = ($spName -replace '_S_','_' -replace '_','').ToUpperInvariant()
        foreach ($sid in $allSuiteIncludeValues) {
            $sidNorm = ($sid -replace '_S_','_' -replace '_','').ToUpperInvariant()
            if ($spNorm -eq $sidNorm) { $planNameToStringId[$spName] = $sid; break }
        }
    }
    return $planNameToStringId
}

# Internal helper -- one user's disabled-plans set from Graph's assignedLicenses entries (skuId
# plus the disabledPlans GUIDs). Not exported; reached as the map is.
#
# The set is FLAT -- UserDisabledPlansMap records which plans are off for the user, never on
# which licence -- so a TOKEN in it reads as "this capability is off" on EVERY held licence:
# Get-LoaEffectiveSkuSet filters each held row against it for a user the per-licence map below has
# no entry for, and scenarios test it directly. Hence three rules:
#   - a switched-off plan's Microsoft name always enters (that is also how a plan named like a
#     token, such as AAD_PREMIUM, keeps the reading it always had);
#   - an EXPLICITLY aliased token ($script:LoaExplicitPlanAliases -- the archive and Power BI Pro)
#     enters only while NO held licence still provides it live: a licence whose catalogue row
#     carries it, or one carrying the explicitly aliased plan, provides it live unless one of its
#     OWN switched-off plans maps to it. A plan the name normaliser maps to the token does not
#     provide it: the Exchange Server archive's EXCHANGE_S_ARCHIVE archives an on-premises mailbox,
#     and its licence has no row giving it the cloud archive;
#   - every other token enters whenever its plan is switched off on any held licence.
# Without the second rule the archiving add-on switched off beside Business Premium, E3 or
# Exchange Online (Plan 2) hid that licence's live archive from every scenario (2026-10-01). It is
# limited to the table's tokens because the set cannot say WHICH licence has a plan off: a mailbox
# plan switched off on a suite beside a live standalone of the same plan reads exactly like the
# standalone's switched off beside the suite, so withholding EXCHANGESTANDARD or EXCHANGEENTERPRISE
# made 070 flag the live standalone -- the mailbox's only plan -- for removal (review, 2026-10-02).
# Power BI Pro joined the table on 2026-10-06: Microsoft 365 E5's Power BI Pro switched off beside
# a standalone Power BI Pro or Premium Per User whose own BI_AZURE_P2 is live leaves the token
# out, and the raw BI_AZURE_P2, which 177 and 240 test beside it, enters either way.
# A licence missing from subscribedSkus contributes nothing -- there is no plan list to resolve
# its GUIDs against.
function Get-LoaUserDisabledPlanSet {
    param(
        $AssignedLicenses,
        [Parameter(Mandatory)][hashtable]$SkuIdToServicePlans,
        [Parameter(Mandatory)][hashtable]$PlanNameToStringId,
        [Parameter(Mandatory)][hashtable]$SkuIdToPartNumber,
        [Parameter(Mandatory)][System.Collections.IDictionary]$SuiteIncludes
    )
    $disabledPlanSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $heldSkuIds = [System.Collections.Generic.List[string]]::new()
    $offTokensBySku = @{}
    foreach ($al in $AssignedLicenses) {
        $skuId = $al['skuId']
        if (-not $skuId -or -not $SkuIdToServicePlans.ContainsKey($skuId)) { continue }
        $offTokens = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $heldSkuIds.Add($skuId)
        $offTokensBySku[$skuId] = $offTokens
        $dp = $al['disabledPlans']
        if (-not $dp) { continue }
        $spList = $SkuIdToServicePlans[$skuId]
        if (-not $spList) { continue }
        foreach ($sp in $spList) {
            if ($dp -contains $sp.ServicePlanId) {
                [void]$disabledPlanSet.Add($sp.ServicePlanName)
                if ($PlanNameToStringId.ContainsKey($sp.ServicePlanName)) {
                    [void]$offTokens.Add($PlanNameToStringId[$sp.ServicePlanName])
                }
            }
        }
    }
    $attributedTokens = @($script:LoaExplicitPlanAliases.Values)
    foreach ($skuId in $heldSkuIds) {
        foreach ($token in $offTokensBySku[$skuId]) {
            if ($disabledPlanSet.Contains($token)) { continue }
            if ($attributedTokens -notcontains $token) { [void]$disabledPlanSet.Add($token); continue }
            $providedLive = $false
            foreach ($otherId in $heldSkuIds) {
                if ($offTokensBySku[$otherId].Contains($token)) { continue }
                $part = if ($SkuIdToPartNumber.ContainsKey($otherId)) { $SkuIdToPartNumber[$otherId] } else { $null }
                if ($part -and $SuiteIncludes.Contains($part) -and @($SuiteIncludes[$part]) -contains $token) { $providedLive = $true; break }
                foreach ($sp in @($SkuIdToServicePlans[$otherId])) {
                    if ($null -eq $sp -or -not $sp.ServicePlanName) { continue }
                    if ($script:LoaExplicitPlanAliases.ContainsKey($sp.ServicePlanName) -and $PlanNameToStringId.ContainsKey($sp.ServicePlanName) -and $PlanNameToStringId[$sp.ServicePlanName] -eq $token) {
                        $providedLive = $true; break
                    }
                }
                if ($providedLive) { break }
            }
            if (-not $providedLive) { [void]$disabledPlanSet.Add($token) }
        }
    }
    # Unary comma: an empty HashSet returned bare reaches the caller as $null.
    return , $disabledPlanSet
}

# Internal helper -- one user's switched-off capabilities PER HELD LICENCE, keyed by part number:
# what each licence does NOT provide live. Not exported; reached as the set is.
#
# The flat set above cannot say which licence has a plan off, and 070 needs exactly that: a suite
# whose OWN plan is switched off does not make a live standalone of that plan redundant, while a
# standalone whose own plan is switched off is redundant beside a suite that provides it live
# (2026-10-02). An entry holds the switched-off plans in the flat set's two spellings (Microsoft name
# and token) plus the tokens the licence's row carries only through a switched-off plan
# (Get-LoaCarriedRowTokens, Helpers.psm1 -- 070 names the plan to switch back on from the same
# table); a token another LIVE plan of the same licence maps to stays provided. A licence with nothing off has no entry, and neither does one missing from
# subscribedSkus -- there is no plan list to resolve its GUIDs against.
function Get-LoaUserLicenseOffTokenMap {
    param(
        $AssignedLicenses,
        [Parameter(Mandatory)][hashtable]$SkuIdToServicePlans,
        [Parameter(Mandatory)][hashtable]$PlanNameToStringId,
        [Parameter(Mandatory)][hashtable]$SkuIdToPartNumber,
        [Parameter(Mandatory)][System.Collections.IDictionary]$SuiteIncludes
    )
    $offByLicense = @{}
    $carriedRowTokens = Get-LoaCarriedRowTokens
    foreach ($al in $AssignedLicenses) {
        $skuId = $al['skuId']
        if (-not $skuId -or -not $SkuIdToServicePlans.ContainsKey($skuId) -or -not $SkuIdToPartNumber.ContainsKey($skuId)) { continue }
        $dp = $al['disabledPlans']
        if (-not $dp) { continue }
        $off = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $live = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($sp in @($SkuIdToServicePlans[$skuId])) {
            if ($null -eq $sp -or -not $sp.ServicePlanName) { continue }
            $spellings = @($sp.ServicePlanName)
            if ($PlanNameToStringId.ContainsKey($sp.ServicePlanName)) { $spellings += $PlanNameToStringId[$sp.ServicePlanName] }
            # Statement form: an if-EXPRESSION would enumerate the HashSet it picked.
            if ($dp -contains $sp.ServicePlanId) { foreach ($s in $spellings) { [void]$off.Add($s) } }
            else { foreach ($s in $spellings) { [void]$live.Add($s) } }
        }
        $off.ExceptWith($live)
        if ($off.Count -eq 0) { continue }
        $part = $SkuIdToPartNumber[$skuId]
        $row = @(if ($SuiteIncludes.Contains($part)) { $SuiteIncludes[$part] })
        foreach ($carried in $carriedRowTokens.Keys) {
            if ($row -notcontains $carried -or $live.Contains($carried)) { continue }
            if ($off.Contains($carriedRowTokens[$carried])) { [void]$off.Add($carried) }
        }
        $offByLicense[$part] = $off
    }
    return $offByLicense
}

# Internal helper -- BF-170. Returns a [datetime] for a Cloud PC report timestamp, or $null
# when the value is absent or unparseable. Not exported; reached from tests via InModuleScope.
#
# The Cloud PC aggregated report is parsed with `ConvertFrom-Json -AsHashtable` (PR #208), and
# PowerShell 7's JSON reader MATERIALIZES ISO 8601 date strings as [datetime] objects. Calling
# .ToString() on one of those re-renders it in the MACHINE culture (en-BE: dd/MM/yyyy), and an
# InvariantCulture TryParse then reads that back as MM/dd: day <= 12 SWAPS day and month (which
# can land in the FUTURE and clamp a machine age to 0 -- the observed EUR 452.40 casualty on run
# 20260828_174043) and day > 12 fails the parse outright, leaving no lookup entry at all.
#
# So the "InvariantCulture + RoundtripKind" idiom is culture-safe ONLY for STRING input. A value
# that is ALREADY a [datetime] must be used as-is and never round-tripped through .ToString().
function ConvertTo-LoaCpcDateTime {
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [datetime]) { return $Value }
    $dt = [datetime]::MinValue
    if ([datetime]::TryParse($Value.ToString(), [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$dt)) { return $dt }
    return $null
}

# One TotalUsageInHour cell of the Cloud PC connection report as hours, or $null when the cell does not hold a
# usable number: blank, text, a boolean or a list, a negative, NaN or an infinity. A bare [double] cast read a
# blank cell as 0 hours, and card 150 books the whole Cloud PC on 0 hours. Text is parsed with the invariant
# culture and without a thousands separator, so '1,5' is unread and never 15.
function ConvertTo-LoaCpcUsageHours {
    param($Value)
    if ($null -eq $Value -or $Value -is [bool]) { return $null }
    $hours = 0.0
    if ($Value -is [string]) {
        if (-not [double]::TryParse($Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$hours)) { return $null }
    } elseif ($Value -is [System.ValueType] -and $Value -is [System.IConvertible] -and $Value -isnot [char] -and $Value -isnot [datetime]) {
        try { $hours = [System.Convert]::ToDouble($Value, [System.Globalization.CultureInfo]::InvariantCulture) } catch { return $null }
    } else { return $null }
    if ([double]::IsNaN($hours) -or [double]::IsInfinity($hours) -or $hours -lt 0) { return $null }
    return $hours
}

# Whether one NeverSignedIn cell of the Cloud PC connection report says the Cloud PC was never signed into. Anything
# else, a missing cell included, is not that answer.
function Test-LoaCpcNeverSignedIn {
    param($Value)
    return [bool]($null -ne $Value -and ($Value -eq $true -or $Value -eq 1 -or $Value -eq 'True'))
}

# Connected hours per user from the Cloud PC connection report rows, and the users with a cell that could not be read.
#   Hours  : upn -> the sum of the cells that were read. A user with an unread cell keeps a sum above 0 (it is a lower
#            bound and proves use) and loses a sum of 0, which would read as a measured zero.
#   Unread : upn -> @{ Cells; EveryNeverSignedIn } for a user with a row whose hours cell is not a usable number, a JSON
#            null included (owner, 2026-12-29: a returned row without hours is unread, not "no row"). Cells counts those
#            rows. EveryNeverSignedIn is true only when EVERY row of the user says the Cloud PC was never signed into:
#            the per-user never-signed-in flag is true when ANY row says so, and card 150 prices all of them together.
function Get-LoaCloudPcUsageHourLookups {
    param($UsageData)
    $hoursByUpn = @{}
    $unreadByUpn = @{}
    $signedIntoByUpn = @{}
    foreach ($cpcRow in @($UsageData)) {
        if ($null -eq $cpcRow -or -not $cpcRow.UserPrincipalName) { continue }
        $rowUpnKey = $cpcRow.UserPrincipalName.ToString().Trim().ToLower()
        if (-not (Test-LoaCpcNeverSignedIn $cpcRow.NeverSignedIn)) { $signedIntoByUpn[$rowUpnKey] = $true }
        $rowHours = ConvertTo-LoaCpcUsageHours $cpcRow.TotalUsageInHour
        if ($null -eq $rowHours) {
            $unreadByUpn[$rowUpnKey] = 1 + [int]$unreadByUpn[$rowUpnKey]
        } elseif ($hoursByUpn.ContainsKey($rowUpnKey)) { $hoursByUpn[$rowUpnKey] += $rowHours }
        else { $hoursByUpn[$rowUpnKey] = $rowHours }
    }
    foreach ($unreadUpnKey in @($unreadByUpn.Keys)) {
        if ($hoursByUpn.ContainsKey($unreadUpnKey) -and $hoursByUpn[$unreadUpnKey] -le 0) { $hoursByUpn.Remove($unreadUpnKey) }
        $unreadByUpn[$unreadUpnKey] = @{ Cells = [int]$unreadByUpn[$unreadUpnKey]; EveryNeverSignedIn = (-not $signedIntoByUpn.ContainsKey($unreadUpnKey)) }
    }
    return @{ Hours = $hoursByUpn; Unread = $unreadByUpn }
}

# Returns a real boolean only when Exchange explicitly supplied one. The existing
# scenario-facing map intentionally keeps its historical coerced-false behavior;
# this helper feeds a separate provenance map for archive-size trust decisions.
function ConvertTo-LoaNullableBoolean {
    param($Value)

    if ($null -eq $Value) { return $null }
    if ($Value -is [bool]) { return [bool]$Value }
    if ($Value -isnot [string]) { return $null }

    $parsed = $false
    if ([bool]::TryParse($Value.Trim(), [ref]$parsed)) { return $parsed }
    return $null
}

# What one Get-EXOMailbox result shows about holds (audit finding 01): a nonempty InPlaceHolds list is not proof that
# anything is preserved. Formats per Microsoft Learn, "Identify Exchange mailbox hold types in eDiscovery":
# 'UniH<guid>' is an eDiscovery hold; 'mbx<id>:2' and ':3' are retention policies that retain; ':1' only deletes or
# publishes labels; '-mbx<id>' EXCLUDES the mailbox from an organization-wide policy. Everything else, including a
# Skype ('skp') or group ('grp') location that covers only part of what the mailbox holds, is not read as preserving.
# State: 'Affirmative' (any retaining evidence wins), 'Ambiguous', 'Exclusion' or 'None' -- no mailbox-level marker was
# seen, which says nothing about organization-wide policies. An unread property is never observed-empty.
function Get-LoaMailboxHoldEvidence {
    param($Mailbox)

    $seen = [System.Collections.Generic.HashSet[string]]::new()
    $litigation = $Mailbox.PSObject.Properties['LitigationHoldEnabled']
    $inPlace = $Mailbox.PSObject.Properties['InPlaceHolds']
    $unresolved = ($null -eq $litigation -or $null -eq $inPlace)
    $excluded = $false
    if ($litigation -and $litigation.Value -eq $true) { [void]$seen.Add('LitigationHold') }
    foreach ($entry in @(if ($inPlace) { $inPlace.Value })) {
        $marker = "$entry".Trim()
        if (-not $marker) { continue }
        if ($marker -match '^UniH[0-9a-f]{8}-?[0-9a-f]{4}-?[0-9a-f]{4}-?[0-9a-f]{4}-?[0-9a-f]{12}$') { [void]$seen.Add('eDiscovery') }
        elseif ($marker -match '^mbx[0-9a-f]{32}:[23]$') { [void]$seen.Add('Retention') }
        elseif ($marker -match '^-(mbx|skp|grp)[0-9a-f]{32}(:[123])?$') { $excluded = $true }
        else { $unresolved = $true }
    }
    $kinds = [string[]]@(@('LitigationHold', 'eDiscovery', 'Retention') | Where-Object { $seen.Contains($_) })
    $state = if ($kinds.Count -gt 0) { 'Affirmative' } elseif ($unresolved) { 'Ambiguous' } elseif ($excluded) { 'Exclusion' } else { 'None' }
    return [PSCustomObject]@{ State = $state; Kinds = $kinds }
}

# Convert the Exchange TotalItemSize representation to an exact decimal MB value.
# Parenthesized bytes are authoritative. If parentheses are present but malformed,
# the leading display value is deliberately not used as a lower-confidence fallback.
function ConvertTo-LoaArchiveSizeMB {
    param($Value)

    if ($null -eq $Value) { return $null }

    $raw = $null
    if ($Value -is [string]) {
        $raw = $Value
    } else {
        $wrapperTypeNames = @($Value.PSObject.TypeNames)
        $isExchangeSizeWrapper = @($wrapperTypeNames | Where-Object {
            $_ -match '^(?:Deserialized\.)?Microsoft\.Exchange\.Management\.RestApiClient\.Unlimited`1\[\[Microsoft\.Exchange\.Management\.RestApiClient\.ByteQuantifiedSize(?:,|\]\])'
        }).Count -gt 0
        if (-not $isExchangeSizeWrapper) {
            if ($Value.PSObject.Properties['Value'] -and $Value.Value -is [string]) {
                $raw = $Value.Value
            } else {
                return $null
            }
        } else {
            $hasUnlimitedFlag = $null -ne $Value.PSObject.Properties['IsUnlimited']
            $hasValue = $null -ne $Value.PSObject.Properties['Value']
            if (-not $hasUnlimitedFlag -or $Value.IsUnlimited -isnot [bool] -or
                $Value.IsUnlimited -or -not $hasValue -or
                $null -eq $Value.Value) {
                return $null
            }

            if ($Value.Value -is [string]) {
                $raw = $Value.Value
            } else {
                $sizeTypeNames = @($Value.Value.PSObject.TypeNames)
                $isExchangeSize = @($sizeTypeNames | Where-Object {
                    $_ -match '^(?:Deserialized\.)?Microsoft\.Exchange\.Management\.RestApiClient\.ByteQuantifiedSize$'
                }).Count -gt 0
                if (-not $isExchangeSize) { return $null }

                try {
                    $raw = $Value.Value.ToString()
                } catch {
                    return $null
                }
            }
        }
    }

    $raw = $raw.Trim()
    if (-not $raw) { return $null }

    $numberStyles = [System.Globalization.NumberStyles]::AllowLeadingSign -bor
        [System.Globalization.NumberStyles]::AllowDecimalPoint -bor
        [System.Globalization.NumberStyles]::AllowThousands
    $culture = [System.Globalization.CultureInfo]::InvariantCulture
    $numberPattern = '-?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?'
    $integerPattern = '-?(?:\d{1,3}(?:,\d{3})+|\d+)'

    if ($raw.Contains('(') -or $raw.Contains(')')) {
        $match = [regex]::Match(
            $raw,
            "^\s*(?<display>$numberPattern)\s*(?:B|bytes?|KB|MB|GB|TB)\s*\(\s*(?<bytes>$integerPattern)\s+bytes?\s*\)\s*$",
            [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
        )
        if (-not $match.Success) { return $null }

        $display = [decimal]0
        if (-not [decimal]::TryParse($match.Groups['display'].Value, $numberStyles, $culture, [ref]$display)) { return $null }
        if ($display -lt 0) { return $null }

        $bytes = [decimal]0
        if (-not [decimal]::TryParse($match.Groups['bytes'].Value, $numberStyles, $culture, [ref]$bytes)) { return $null }
        if ($bytes -lt 0) { return $null }
        try { return [decimal]($bytes / [decimal]1MB) } catch { return $null }
    }

    $match = [regex]::Match(
        $raw,
        "^\s*(?<number>$numberPattern)\s*(?<unit>B|bytes?|KB|MB|GB|TB)\s*$",
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
    )
    if (-not $match.Success) { return $null }

    $number = [decimal]0
    if (-not [decimal]::TryParse($match.Groups['number'].Value, $numberStyles, $culture, [ref]$number)) { return $null }
    if ($number -lt 0) { return $null }

    try {
        $bytes = switch ($match.Groups['unit'].Value.ToUpperInvariant()) {
            'B'     { $number }
            'BYTE'  { $number }
            'BYTES' { $number }
            'KB'    { $number * [decimal]1KB }
            'MB'    { $number * [decimal]1MB }
            'GB'    { $number * [decimal]1GB }
            'TB'    { $number * [decimal]1TB }
        }
        if ($null -eq $bytes -or $bytes -lt 0) { return $null }
        return [decimal]($bytes / [decimal]1MB)
    } catch {
        return $null
    }
}

function Invoke-LoaArchiveExoOperation {
    param(
        [Parameter(Mandatory)][scriptblock]$Operation,
        [Parameter(Mandatory)][ref]$ReconnectUsed,
        [string]$ClientId,
        [string]$CertificateThumbprint,
        [string]$OrgDomain
    )

    while ($true) {
        try {
            $value = & $Operation
            return [pscustomobject]@{ Succeeded = $true; Value = $value; Error = $null }
        } catch {
            $operationError = $_
            if (-not $ReconnectUsed.Value -and $operationError.Exception.Message -match '401|Unauthorized') {
                $ReconnectUsed.Value = $true
                try {
                    Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
                    if (-not $OrgDomain) {
                        $OrgDomain = @((Get-MgOrganization).VerifiedDomains) |
                            Where-Object { $_.IsInitial -eq $true } |
                            Select-Object -First 1 -ExpandProperty Name
                    }
                    Connect-ExchangeOnline -AppId $ClientId `
                        -CertificateThumbprint $CertificateThumbprint `
                        -Organization $OrgDomain -ShowBanner:$false | Out-Null
                    continue
                } catch {
                    return [pscustomobject]@{ Succeeded = $false; Value = $null; Error = $_.Exception.Message }
                }
            }
            return [pscustomobject]@{ Succeeded = $false; Value = $null; Error = $operationError.Exception.Message }
        }
    }
}

function Write-LoaArchiveSizeSummary {
    param(
        [int]$Selected,
        [int]$Attempted,
        [int]$Read,
        [int]$Unread,
        [System.Diagnostics.Stopwatch]$Stopwatch
    )
    Write-Log ("[7c/12] Archive size: {0} selected, {1} attempted, {2} read, {3} unread; elapsed {4:n1}s" -f
        $Selected, $Attempted, $Read, $Unread, $Stopwatch.Elapsed.TotalSeconds)
}

# Presentation is deliberately isolated from collection evidence. Returning false lets a
# repeated progress channel be disabled without routing the output failure into another sink.
function Invoke-LoaArchivePresentation {
    param([Parameter(Mandatory)][scriptblock]$Operation)

    try {
        [void](& $Operation)
        return $true
    } catch {
        return $false
    }
}

# Private, testable boundary for the serial archive statistics stage. It publishes
# only readings backed by both tenant-wide false and explicit mailbox-level false
# auto-expansion evidence.
function Invoke-LoaArchiveSizeCollection {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [hashtable]$Lookups = @{},
        [hashtable]$LkpArchiveStatus = @{},
        [hashtable]$LkpRecipientArchiveStatus = @{},
        [hashtable]$LkpCrossPremisesArchive = @{},
        [hashtable]$LkpAutoExpandingArchiveKnown = @{},
        [bool]$ExoConnected,
        [switch]$SkipArchiveSize,
        [ValidateRange(1,2147483647)][int]$MaxArchiveMailboxes = 2000,
        [string]$ClientId,
        [string]$CertificateThumbprint,
        [string]$OrgDomain
    )

    $sizes = @{}
    $result = @{
        LkpArchiveSizeMB      = $sizes
        ArchiveSizeLoaded     = $false
        ArchiveSizeUnreadCount = 0
    }
    $population = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    $attempted = 0
    $failed = 0
    $lastFailure = $null
    $breakerTripped = $false

    try {
        foreach ($entry in $LkpArchiveStatus.GetEnumerator()) {
            if ("$($entry.Value)".Trim() -ieq 'Active') {
                $upn = "$($entry.Key)".Trim().ToLowerInvariant()
                if ($upn) { [void]$population.Add($upn) }
            }
        }
        foreach ($entry in $LkpRecipientArchiveStatus.GetEnumerator()) {
            if ("$($entry.Value)".Trim() -ieq 'Active') {
                $upn = "$($entry.Key)".Trim().ToLowerInvariant()
                if ($upn) { [void]$population.Add($upn) }
            }
        }
        foreach ($entry in $LkpCrossPremisesArchive.GetEnumerator()) {
            if ($entry.Value -eq $true) {
                $upn = "$($entry.Key)".Trim().ToLowerInvariant()
                if ($upn) { [void]$population.Add($upn) }
            }
        }
        if ($Lookups.ContainsKey('Mailbox') -and $null -ne $Lookups.Mailbox) {
            foreach ($entry in $Lookups.Mailbox.GetEnumerator()) {
                $hasArchive = if ($null -ne $entry.Value) { "$($entry.Value.'Has Archive')".Trim() } else { '' }
                if ($hasArchive -in @('True','Yes')) {
                    $upn = "$($entry.Key)".Trim().ToLowerInvariant()
                    if ($upn) { [void]$population.Add($upn) }
                }
            }
        }
    } catch {
        $result.ArchiveSizeUnreadCount = $population.Count
        $selectionError = $_.Exception.Message
        [void](Invoke-LoaArchivePresentation {
            Write-Log "[7c/12] Archive-size population selection failed: $selectionError" -Level WARN
        })
        [void](Invoke-LoaArchivePresentation {
            Write-LoaArchiveSizeSummary -Selected $population.Count -Attempted 0 -Read 0 `
                -Unread $result.ArchiveSizeUnreadCount -Stopwatch $stopwatch
        })
        return $result
    }

    [string[]]$selected = @($population)
    [Array]::Sort($selected, [StringComparer]::Ordinal)
    $selectedCount = $selected.Count
    $result.ArchiveSizeUnreadCount = $selectedCount
    [void](Invoke-LoaArchivePresentation { Write-Log "[7c/12] Archive size: selected population $selectedCount" })

    if ($SkipArchiveSize) {
        [void](Invoke-LoaArchivePresentation { Write-Log "[7c/12] Archive size skipped by request" })
        [void](Invoke-LoaArchivePresentation {
            Write-LoaArchiveSizeSummary -Selected $selectedCount -Attempted 0 -Read 0 -Unread $selectedCount -Stopwatch $stopwatch
        })
        return $result
    }
    if (-not $ExoConnected) {
        [void](Invoke-LoaArchivePresentation { Write-Log "[7c/12] Archive size skipped because EXO is not connected" })
        [void](Invoke-LoaArchivePresentation {
            Write-LoaArchiveSizeSummary -Selected $selectedCount -Attempted 0 -Read 0 -Unread $selectedCount -Stopwatch $stopwatch
        })
        return $result
    }
    if ($selectedCount -gt $MaxArchiveMailboxes) {
        [void](Invoke-LoaArchivePresentation {
            Write-Log "[7c/12] Archive size skipped: selected population $selectedCount exceeds cap $MaxArchiveMailboxes" -Level WARN
        })
        [void](Invoke-LoaArchivePresentation {
            Write-LoaArchiveSizeSummary -Selected $selectedCount -Attempted 0 -Read 0 -Unread $selectedCount -Stopwatch $stopwatch
        })
        return $result
    }
    if ($selectedCount -eq 0) {
        $result.ArchiveSizeLoaded = $true
        [void](Invoke-LoaArchivePresentation {
            Write-LoaArchiveSizeSummary -Selected 0 -Attempted 0 -Read 0 -Unread 0 -Stopwatch $stopwatch
        })
        return $result
    }

    $consoleProgressAvailable = Invoke-LoaArchivePresentation {
        Write-Host "`n[7c/12] Fetching archive mailbox sizes (EXO) ..." -ForegroundColor Cyan
    }
    $logProgressAvailable = $true
    $progressAvailable = $true
    $reconnectUsed = $false
    try {
        $orgOperation = Invoke-LoaArchiveExoOperation `
            -Operation { Get-OrganizationConfig -ErrorAction Stop } `
            -ReconnectUsed ([ref]$reconnectUsed) -ClientId $ClientId `
            -CertificateThumbprint $CertificateThumbprint -OrgDomain $OrgDomain

        if (-not $orgOperation.Succeeded) {
            [void](Invoke-LoaArchivePresentation {
                Write-Log "[7c/12] Archive size organization preflight failed: $($orgOperation.Error)" -Level WARN
            })
        } else {
            $orgAutoExpanding = ConvertTo-LoaNullableBoolean $orgOperation.Value.AutoExpandingArchiveEnabled
            if ($null -eq $orgAutoExpanding) {
                [void](Invoke-LoaArchivePresentation {
                    Write-Log "[7c/12] Archive size organization preflight returned an unknown auto-expansion state" -Level WARN
                })
            } elseif ($orgAutoExpanding) {
                # Organization-wide auto-expansion does not stamp every mailbox True; no
                # main-location statistic can be published as the archive total.
                $result.ArchiveSizeLoaded = $true
            } else {
                $consecutiveFailures = 0
                $reachedEnd = $true
                for ($index = 0; $index -lt $selectedCount; $index++) {
                    $upn = $selected[$index]
                    $knownAutoState = $null
                    if ($LkpAutoExpandingArchiveKnown.ContainsKey($upn)) {
                        $knownAutoState = ConvertTo-LoaNullableBoolean $LkpAutoExpandingArchiveKnown[$upn]
                    }
                    if ($knownAutoState -eq $false) {
                        $attempted++
                        $statOperation = Invoke-LoaArchiveExoOperation `
                            -Operation { Get-EXOMailboxStatistics -Identity $upn -Archive -ErrorAction Stop } `
                            -ReconnectUsed ([ref]$reconnectUsed) -ClientId $ClientId `
                            -CertificateThumbprint $CertificateThumbprint -OrgDomain $OrgDomain

                        $parsedSize = $null
                        if ($statOperation.Succeeded -and $null -ne $statOperation.Value) {
                            $parsedSize = ConvertTo-LoaArchiveSizeMB $statOperation.Value.TotalItemSize
                        }

                        if ($null -ne $parsedSize) {
                            $consecutiveFailures = 0
                            $sizes[$upn] = [decimal]$parsedSize
                        } else {
                            $failed++
                            $consecutiveFailures++
                            $lastFailure = if ($statOperation.Succeeded) {
                                'malformed TotalItemSize'
                            } else {
                                $statOperation.Error
                            }
                        }

                        if ($consecutiveFailures -ge 10) {
                            $breakerTripped = $true
                            $reachedEnd = $false
                        }
                    }

                    $done = $index + 1
                    $elapsedSeconds = [math]::Max($stopwatch.Elapsed.TotalSeconds, 0.001)
                    $remaining = $selectedCount - $done
                    $etaSeconds = if ($done -gt 0) { [int][math]::Ceiling(($elapsedSeconds / $done) * $remaining) } else { 0 }
                    $percent = [int][math]::Floor(($done / [double]$selectedCount) * 100)
                    if ($progressAvailable) {
                        $progressAvailable = Invoke-LoaArchivePresentation {
                            Write-Progress -Activity 'Collecting archive mailbox sizes' `
                                -Status ("{0} / {1}, elapsed {2:n1}s, ~{3}s left" -f $done, $selectedCount, $stopwatch.Elapsed.TotalSeconds, $etaSeconds) `
                                -PercentComplete $percent -SecondsRemaining $etaSeconds
                        }
                    }

                    if ($done -eq 1 -or ($done % 10) -eq 0 -or $done -eq $selectedCount) {
                        $progressMessage = "[7c/12] Archive size progress: $done / $selectedCount processed, $($sizes.Count) read"
                        # Disable only the failed output channel; collection and the other channel continue.
                        if ($consoleProgressAvailable) {
                            $consoleProgressAvailable = Invoke-LoaArchivePresentation {
                                Write-Host "  $progressMessage" -ForegroundColor DarkGray
                            }
                        }
                        if ($logProgressAvailable) {
                            $logProgressAvailable = Invoke-LoaArchivePresentation {
                                Write-Log $progressMessage -Level INFO
                            }
                        }
                    }

                    if ($breakerTripped) { break }
                }
                # Completion means this loop reached its end, not that every selected archive
                # was measurable or that any attempted read succeeded below the breaker limit.
                $result.ArchiveSizeLoaded = $reachedEnd
            }
        }
    } catch {
        $result.ArchiveSizeLoaded = $false
        $stageError = $_.Exception.Message
        [void](Invoke-LoaArchivePresentation {
            Write-Log "[7c/12] Archive-size stage failed: $stageError" -Level WARN
        })
    } finally {
        # Complete contract bookkeeping before presentation. Progress/log sinks are not
        # evidence sources and must never discard readings already retained in $sizes.
        $result.ArchiveSizeUnreadCount = $selectedCount - $sizes.Count
        # -Completed is the TEARDOWN, not another status render: it is the only call that
        # clears the bar, so it must not be gated on the in-loop render flag. A bar that
        # rendered and then hit one transient failure would otherwise be stranded on screen.
        [void](Invoke-LoaArchivePresentation {
            Write-Progress -Activity 'Collecting archive mailbox sizes' -Completed
        })
        if ($failed -gt 0) {
            if ($breakerTripped) {
                [void](Invoke-LoaArchivePresentation {
                    Write-Log ("[7c/12] Archive-size breaker tripped after 10 consecutive failed mailbox readings ({0} failed attempt(s)); last error: {1}" -f $failed, $lastFailure) -Level WARN
                })
            } else {
                [void](Invoke-LoaArchivePresentation {
                    Write-Log ("[7c/12] {0} archive mailbox reading(s) failed; last error: {1}" -f $failed, $lastFailure) -Level WARN
                })
            }
        }
        [void](Invoke-LoaArchivePresentation {
            Write-LoaArchiveSizeSummary -Selected $selectedCount -Attempted $attempted -Read $sizes.Count `
                -Unread $result.ArchiveSizeUnreadCount -Stopwatch $stopwatch
        })
    }

    return $result
}

# Private, testable boundary for the pricing-coverage warning (2026-10-01). It decides which
# subscribed SKUs are real pricing gaps and which are Dynamics 365 apps the audit does not
# assess; Write-LoaPricingCoverageReport prints and logs the two lists.
function Get-LoaPricingCoverage {
    <#
    .SYNOPSIS
        Splits the tenant's subscribed SKUs into pricing gaps and Dynamics 365 SKUs the audit
        does not assess.
    .DESCRIPTION
        A pricing gap is a paid, user-assigned SKU that the price list gives no price above
        zero: no row, or a 0.00 row. A 0.00 row alone is not an answer -- some are placeholders
        for a paid product that has no figure yet (MCOPSTNC; the Entra Suite Step-Up was one,
        BF-034, until it was priced on 2026-10-11), and this warning names them; a Dynamics 365
        one goes to the not-assessed line instead (below). None of these is a gap:
          - a SKU priced above zero (the value test of the inline check this replaced). A priced
            Dynamics 365 app licence is not a gap either, and is reported on its own line
            (CountedNotAssessed, below);
          - a licence on the verified-free list below that carries its 0.00 row. Each was
            confirmed free on 2026-10-01. The row is what puts a SKU in FreeSkuSet, so the
            same licence WITHOUT its row stays a gap: the scenarios would read it as paid;
          - a tenant-level SKU (AppliesTo 'Company') that is priced. A tenant-level SKU WITHOUT a
            price is the one thing the audit cannot count in the tenant's spend, so it is its own
            line (TenantLevelUnpriced, below) and is added to the data-collection warnings like a
            gap. It never enters a per-user cost or the unassigned-seat waste, so a price for it
            changes no per-user figure;
          - the hard-coded free and trial SKUs (the known-free pattern and the trial-name test)
            and a SKU with no units at all -- unchanged from the inline check. The pattern is a
            byte-identical copy of the renewal-alert list in SummaryEngine (that copy decides a
            different output), so the two are extended together, in the same edit, and a test
            compares their text.
        A Dynamics 365 app licence (Test-SkuIsUnassessedApp: a DYN365_, D365_, Dynamics_365_ or
        CRM part number that is not tenant-level) is NOT ASSESSED rather than a gap. The audit
        collects no Dynamics usage, so a whole-account card that rests on Microsoft 365 activity
        alone must not book the Dynamics licence of someone who works only in Dynamics
        (050-NoActivity books the AnnualCost); Build-UserContext keeps the price out of
        AnnualCost for that reason. It is still real spend, so it is COUNTED when it has a price:
          - priced above zero -> CountedNotAssessed ("priced for spend, not assessed"): the
            price is in Total Annual M365 Spend and in the unassigned-seat pool, and no card
            books it;
          - no price -> NotAssessed: it adds nothing to spend or savings until the owner gives
            it a price. A Dynamics 0.00 row takes the same route.
        The test reads the part number only: a Dynamics product sold under another spelling
        (Dynamics 365 Guides is GUIDES_USER) stays on the warning, the side that names it.
        An unread price list (null or empty) prices nothing and supports no "not assessed"
        claim, so every paid SKU stays a gap, a Dynamics app included: unknown must never read
        as covered.
    .PARAMETER SubscribedSkus
        The tenant's subscribedSkus objects (SkuPartNumber, ConsumedUnits, PrepaidUnits,
        AppliesTo, ServicePlans).
    .PARAMETER MonthlyPrices
        SkuData.MonthlyPrices -- the price list, keyed by part number.
    .OUTPUTS
        Hashtable with Gaps, NotAssessed and CountedNotAssessed, each a List[string] of '<SKU> (<N> assigned)',
        and TenantLevelUnpriced, a List[string] of '<SKU> (<N> unit(s))'.
    #>
    param(
        [AllowNull()] [object[]]$SubscribedSkus,
        [AllowNull()] [hashtable]$MonthlyPrices
    )
    # 2026-10-11: seven more licences the owner confirmed free (an included entitlement, or a free assignment whose paid
    # service is the tenant's capacity or the base licence) join the pattern, each as an EXACT part number (the trailing $):
    # a sovereign-cloud variant with no row of its own (VIRTUAL_AGENT_USL_GCC) is not read as free here and stays on the
    # warning. Each also carries a 0.00 row in M365SkuPricing.csv, which is what puts it in FreeSkuSet. The renewal-alert
    # list in SummaryEngine holds a byte-identical copy; tests/NamesAndPrices.Tests.ps1 reads both off disk and compares them.
    # 2026-10-12: the two Dataverse capacities (file and database) left both copies of this pattern -- they are paid
    # capacity, priced 1.73 and 34.70 a GB a month, not free.
    $knownFreeRx = [regex]'(?i)^(FLOW_FREE|POWER_BI_STANDARD|POWER_BI_PRO_TRIAL|TEAMS_FREE|TEAMS_EXPLORATORY|POWERAPPS_VIRAL|FLOW_P2_VIRAL|WINDOWS_STORE|MICROSOFT_REMOTE_ASSIST|RIGHTSMANAGEMENT_ADHOC|STREAM|CCIBOTS_PRIVPREV_VIRAL|CLIPCHAMP|POWER_AUTOMATE_ATTEND_RPA_PLAN|SPZA_IW|MICROSOFT_BUSINESS_CENTER|PHONESYSTEM_VIRTUALUSER|RMSBASIC|POWERAPPS_DEV|Microsoft_Teams_Rooms_Basic|MICROSOFT_LOOP_FREE|FORMS_PRO|CUSTOMER_VOICE_ADDON|COPILOT_.*_VIRAL|SMB_APPS$|Microsoft_365_E3_Extra_Features$|M365_E5_SUITE_COMPONENTS$|Microsoft365_Lighthouse$|VIRTUAL_AGENT_USL$|MICROSOFT_SUSTAINABILITY_MANAGER_PREMIUM_USL_ADDON$|Microsoft_Cloud_for_Sustainability_USL$)'
    # Verified free on 2026-10-01: the Dynamics 365 Marketing user licence (Customer Insights -
    # Journeys is licensed by capacity), Business Central for IWs and Power Apps and Logic Flows
    # (both free sign-ups). Exact part numbers; each needs its 0.00 row in M365SkuPricing.csv.
    $verifiedFree = @('D365_MARKETING_USER', 'PROJECT_MADEIRA_PREVIEW_IW_SKU', 'POWERAPPS_INDIVIDUAL_USER')
    $pricesRead   = ($null -ne $MonthlyPrices -and $MonthlyPrices.Count -gt 0)
    $gaps         = [System.Collections.Generic.List[string]]::new()
    $notAssessed  = [System.Collections.Generic.List[string]]::new()
    $countedNotAssessed  = [System.Collections.Generic.List[string]]::new()
    $tenantLevelUnpriced = [System.Collections.Generic.List[string]]::new()
    foreach ($sku in @($SubscribedSkus)) {
        if ($null -eq $sku) { continue }
        $skuRaw   = "$($sku.SkuPartNumber)"
        # Zero-width characters stripped AND trimmed, the way the per-user path reads a part
        # number: UserContext splits the user's licence list and trims every entry before the
        # cost, FreeSkuSet and every scenario see it, so the classification below and the
        # price lookup both use the trimmed spelling (Graph itself never pads one).
        $skuClean = ($skuRaw -replace '[\u200B\uFEFF]', '').Trim()
        if ([string]::IsNullOrWhiteSpace($skuClean)) { continue }
        if ($knownFreeRx.IsMatch($skuClean)) { continue }
        if ($sku.ConsumedUnits -eq 0 -and ($sku.PrepaidUnits.Enabled + $sku.PrepaidUnits.Warning) -eq 0) { continue }
        # The row is read the way Get-SkuMonthlyPrice reads it (a [decimal] cast); a value that
        # does not convert is no price, so it fails toward the warning.
        $hasRow = $false
        $price  = [decimal]0
        if ($pricesRead) {
            foreach ($key in @($skuRaw, $skuClean)) {
                if (-not $MonthlyPrices.ContainsKey($key)) { continue }
                $hasRow = $true
                try { $price = [decimal]$MonthlyPrices[$key] } catch { $price = [decimal]0 }
                break
            }
        }
        if ($price -gt 0) {
            # A priced Dynamics 365 app licence is counted in the spend and booked by no card: its own line.
            if (Test-SkuIsUnassessedApp -Sku $skuClean -SubscribedSkus @($sku)) {
                [void]$countedNotAssessed.Add("$skuClean ($($sku.ConsumedUnits) assigned)")
            }
            continue
        }
        if ($hasRow -and $skuClean -in $verifiedFree) { continue }
        $skuTags = @($sku.ServicePlans | ForEach-Object { $_.AppliesTo } | Select-Object -Unique)
        $looksLikeTrial = ($skuClean -match 'TRIAL|_FREE$|_VIRAL$|DEVELOPER|FREEFLOW') -or ($skuTags -contains 'Trial')
        if ($looksLikeTrial) { continue }
        # A tenant-level subscription without a price is silent no longer: the tenant's spend cannot count it, so
        # the warning names it (it used to be skipped here because no per-user figure could carry a price for it).
        # Test-SkuIsTenantLevel is the reading the spend, the pool and the inventory price share (the catalogue's tenantLevelSkus
        # list OR AppliesTo 'Company'), so a listed part number Graph does not flag lands here with its prepaid units instead of
        # in Gaps with a consumed count. Only an ENABLED subscription is named, the way Get-LoaSpendCountedNotAssessed counts one:
        # the console warning and the executive-summary row must agree about what the tenant owns.
        if (Test-SkuIsTenantLevel -Sku $skuClean -SubscribedSkus @($sku)) {
            if ("$($sku.CapabilityStatus)" -eq 'Enabled') {
                [void]$tenantLevelUnpriced.Add("$skuClean ($($sku.PrepaidUnits.Enabled + $sku.PrepaidUnits.Warning) unit(s))")
            }
            continue
        }
        $entry = "$skuClean ($($sku.ConsumedUnits) assigned)"
        if ($pricesRead -and (Test-SkuIsUnassessedApp -Sku $skuClean -SubscribedSkus @($sku))) { [void]$notAssessed.Add($entry) } else { [void]$gaps.Add($entry) }
    }
    return @{ Gaps = $gaps; NotAssessed = $notAssessed; CountedNotAssessed = $countedNotAssessed; TenantLevelUnpriced = $tenantLevelUnpriced }
}

# Prints and logs what Get-LoaPricingCoverage decided (2026-10-01). A pricing gap stays a
# counted data-collection warning: SkippedWarnings feeds the narrative summary's DATA
# COLLECTION WARNINGS. A Dynamics 365 app the audit does not assess is an INFO line -- nothing
# failed and no price is missing by mistake; Dynamics is outside the assessment by design.
# A tenant-level subscription with no price is a warning like a gap (2026-10-12): the tenant's
# spend cannot count it, so the total reads short by an amount nobody knows. A priced Dynamics
# app is an INFO line of its own: it is counted in the spend and booked by no card.
function Write-LoaPricingCoverageReport {
    param(
        [Parameter(Mandatory)] [hashtable]$Coverage,
        [AllowNull()] [System.Collections.Generic.List[string]]$SkippedWarnings
    )
    $gaps = @($Coverage.Gaps | Where-Object { $_ })
    if ($gaps.Count -gt 0) {
        Write-Host "  Pricing gaps: $($gaps.Count) paid SKU(s) without a price in M365SkuPricing.csv" -ForegroundColor Yellow
        foreach ($gap in $gaps) { Write-Host "    $gap" -ForegroundColor Yellow }
        Write-Log "Pricing coverage gaps: $($gaps -join '; ')" -Level WARN
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("$($gaps.Count) paid SKU(s) without a price in M365SkuPricing.csv") }
    }
    $tenantUnpriced = @($Coverage['TenantLevelUnpriced'] | Where-Object { $_ })
    if ($tenantUnpriced.Count -gt 0) {
        Write-Host "  Tenant-level subscription(s) without a price (not counted in spend): $($tenantUnpriced.Count)" -ForegroundColor Yellow
        foreach ($tu in $tenantUnpriced) { Write-Host "    $tu" -ForegroundColor Yellow }
        Write-Log "Tenant-level subscriptions without a price (not counted in spend): $($tenantUnpriced -join '; ')" -Level WARN
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("$($tenantUnpriced.Count) tenant-level subscription(s) without a price in M365SkuPricing.csv (not counted in spend)") }
    }
    $notAssessed = @($Coverage.NotAssessed | Where-Object { $_ })
    if ($notAssessed.Count -gt 0) {
        Write-Host "  Not assessed: $($notAssessed.Count) Dynamics 365 SKU(s) -- no Dynamics usage is collected and no price is on file, so they add nothing to spend or savings" -ForegroundColor DarkGray
        foreach ($na in $notAssessed) { Write-Host "    $na" -ForegroundColor DarkGray }
        Write-Log "Not assessed (Dynamics 365 -- no Dynamics usage is collected and no price is on file, so nothing is added to spend or savings): $($notAssessed -join '; ')"
    }
    $countedNotAssessed = @($Coverage['CountedNotAssessed'] | Where-Object { $_ })
    if ($countedNotAssessed.Count -gt 0) {
        Write-Host "  Priced for spend, not assessed: $($countedNotAssessed.Count) Dynamics 365 SKU(s) -- counted in total spend; no Dynamics usage is collected, so no assessment books them" -ForegroundColor DarkGray
        foreach ($cna in $countedNotAssessed) { Write-Host "    $cna" -ForegroundColor DarkGray }
        Write-Log "Priced for spend, not assessed (Dynamics 365 -- counted in total spend; no Dynamics usage is collected, so no assessment books them): $($countedNotAssessed -join '; ')"
    }
}

function Get-TenantSkuInventory {
    <#
    .SYNOPSIS
        Loads tenant SKU inventory, builds license maps, resolves per-user assignments,
        fetches Cloud PC usage, Cloud Licensing, sign-in activity, and license assignment states.
    .PARAMETER SkuData
        Reference data hashtable from Initialize-SkuData.
    .PARAMETER ConnectionState
        Connection state hashtable from Connect-LOA.
    .PARAMETER SkippedWarnings
        Skipped data warnings list.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [hashtable]$SkuData,
        [Parameter(Mandatory)]
        [hashtable]$ConnectionState,
        [System.Collections.Generic.List[string]]$SkippedWarnings,
        [hashtable]$Lookups = @{},
        [switch]$SkipArchiveSize,
        [ValidateRange(1,2147483647)]
        [int]$MaxArchiveMailboxes = 2000
    )

    $suiteIncludes    = $SkuData.SuiteIncludes
    $skuMonthlyPrices = $SkuData.MonthlyPrices
    $exoConnected     = $ConnectionState.ExoConnected
    $SkipEXO          = -not $exoConnected
    $ClientId         = $ConnectionState.ClientId
    $CertificateThumbprint = $ConnectionState.CertificateThumbprint
    $orgDomain        = if ($ConnectionState.OrgDomain) { $ConnectionState.OrgDomain } else { $null }

    # -- [4/12] SKU Inventory --
    Write-Host "`n[4/12] Loading tenant SKU inventory & subscription lifecycle ..." -ForegroundColor Cyan
    Write-Log "[4/12] Loading tenant SKU inventory & subscription lifecycle"
    $_rawSubscribedSkus = Get-MgSubscribedSku -All

    $subscribedSkus = @(foreach ($sku in $_rawSubscribedSkus) {
        $clone = $sku | Select-Object *
        $clone.SkuPartNumber = $sku.SkuPartNumber -replace '[\u200B\uFEFF]', ''
        $clone
    })
    $_rawSubscribedSkus = $null

    $skuIdToPartNumber   = @{}
    $skuIdToServicePlans = @{}
    foreach ($sku in $subscribedSkus) {
        $skuIdToPartNumber[$sku.SkuId]   = $sku.SkuPartNumber
        $skuIdToServicePlans[$sku.SkuId] = $sku.ServicePlans
    }

    $knownSkuSet  = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $knownPlanSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($sku in $subscribedSkus) {
        [void]$knownSkuSet.Add($sku.SkuPartNumber)
        if ($sku.ServicePlans) {
            foreach ($sp in $sku.ServicePlans) { [void]$knownPlanSet.Add($sp.ServicePlanName) }
        }
    }

    # -- ServicePlanName to suiteIncludes alias map --
    $tenantPlanNames = @(foreach ($sku in $subscribedSkus) {
        if (-not $sku.ServicePlans) { continue }
        foreach ($sp in $sku.ServicePlans) { $sp.ServicePlanName }
    })
    $planNameToStringId = Get-LoaPlanNameToStringIdMap -ServicePlanNames $tenantPlanNames -SuiteIncludes $suiteIncludes

    # -- Free SKU set --
    $freeSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($priceKey in $skuMonthlyPrices.Keys) {
        if ($skuMonthlyPrices[$priceKey] -eq 0) { [void]$freeSkuSet.Add($priceKey) }
    }

    # -- Mapping validation --
    $suiteValidationSkipRx = [regex]'^(CPC_[EB]_|Windows_365_[SE]_|Win10_VDA|DYN365_|DYNAMICS_365_|D365_|VISIOCLIENT|Microsoft_365_Copilot|MICROSOFT_365_COPILOT_FOR_BUSINESS|M365_Copilot|Microsoft_Security_Copilot|COPILOT_STUDIO|CCIBOTS|VIVA|SPE_E3_RPA1|PROJECTPROFESSIONAL|PROJECTPREMIUM|PROJECTESSENTIALS|EXCHANGESTANDARD|Microsoft_Teams_Premium|AAD_PREMIUM|FLOW_PER_USER|MDATP_XPLAT|PBI_PREMIUM_PER_USER|POWER_BI_PRO|Power_Virtual_Agents|PROJECT_P1|THREAT_INTELLIGENCE|VISIO_PLAN2_DEPT)'
    $unmappedSuites = [System.Collections.Generic.List[string]]::new()
    foreach ($tenantSku in $knownSkuSet) {
        if ($freeSkuSet.Contains($tenantSku)) { continue }
        if ($suiteValidationSkipRx.IsMatch($tenantSku)) { continue }
        $spCount = 0
        $skuObj = $subscribedSkus | Where-Object { $_.SkuPartNumber -eq $tenantSku } | Select-Object -First 1
        if ($skuObj -and $skuObj.ServicePlans) { $spCount = $skuObj.ServicePlans.Count }
        if ($spCount -ge 3 -and -not $suiteIncludes.ContainsKey($tenantSku)) {
            $unmappedSuites.Add("$tenantSku ($spCount plans)")
        }
    }
    if ($unmappedSuites.Count -gt 0) {
        Write-Host "  Mapping validation:" -ForegroundColor DarkYellow
        $showCount = [math]::Min(4, $unmappedSuites.Count - 1)
        Write-Host "    $($unmappedSuites.Count) paid suite(s) not in suiteIncludes: $($unmappedSuites[0..$showCount] -join ', ')" -ForegroundColor DarkYellow
    }

    # -- Pricing coverage check --
    # Get-LoaPricingCoverage decides and Write-LoaPricingCoverageReport reports (both above).
    $_pricingCoverage = Get-LoaPricingCoverage -SubscribedSkus $subscribedSkus -MonthlyPrices $skuMonthlyPrices
    Write-LoaPricingCoverageReport -Coverage $_pricingCoverage -SkippedWarnings $SkippedWarnings

    # -- Cloud PC usage --
    $cloudPcUsageData    = [System.Collections.Generic.List[PSCustomObject]]::new()
    $cloudPcUsageLoaded  = $false
    $_hasCpcSku = $false
    foreach ($sku in $subscribedSkus) {
        $skuClean = $sku.SkuPartNumber -replace '[\u200B\uFEFF]', ''
        if ($skuClean -match '^(CPC_|Windows_365_)') { $_hasCpcSku = $true; break }
    }
    if ($_hasCpcSku) {
        Write-Host "  Cloud PC SKUs detected - fetching usage data ..." -ForegroundColor DarkGray
        $provisionedCloudPCs = @()
        try {
            $provisionedCloudPCs = @(Get-MgDeviceManagementVirtualEndpointCloudPc -All `
                -Property 'id','displayName','managedDeviceName','userPrincipalName','servicePlanName','lastModifiedDateTime','provisioningType')
        } catch {
            Write-Host "    Cloud PC service not available - skipping ($($_.Exception.Message))" -ForegroundColor Yellow
            Write-Log "Cloud PC pre-flight failed" -Level WARN -ErrorRecord $_
            if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Cloud PC usage - Virtual Endpoint service not available") }
        }

        if ($provisionedCloudPCs.Count -gt 0) {
            if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
                Write-Verbose -Message "    $($provisionedCloudPCs.Count) Cloud PC(s) provisioned - fetching usage ..."
            } else {
                Write-Host "    $($provisionedCloudPCs.Count) Cloud PC(s) provisioned - fetching usage ..." -ForegroundColor DarkGreen
            }
            try {
                $cpcUri      = 'https://graph.microsoft.com/beta/deviceManagement/virtualEndpoint/reports/getTotalAggregatedRemoteConnectionReports'
                $cpcSkip     = 0
                $cpcTop      = 50
                $cpcAllValues = [System.Collections.Generic.List[object]]::new()
                $cpcSchema    = $null
                # Hard cap on pagination iterations -- guards against a service-side paging bug
                # (e.g. 'skip' not honored) looping forever; 200 pages * 50/page = 10,000 Cloud PCs.
                $cpcMaxPages  = 200
                $cpcPageCount = 0
                # COMPLETENESS is tracked separately from NON-EMPTINESS. Row count alone cannot
                # tell "we read every page" from "we read page 1 and then something broke" -- and
                # a partial read is the worst of both, because every Cloud PC on an unfetched page
                # looks exactly like a Cloud PC with no usage row, which 150 books at full annual
                # cost. Same defect class this whole change exists to close, one level down.
                $cpcPagingIncomplete = $false

                do {
                    $cpcPageCount++
                    if ($cpcPageCount -gt $cpcMaxPages) {
                        Write-Log "Cloud PC aggregated report pagination exceeded $cpcMaxPages pages - aborting loop" -Level WARN
                        Write-Host "    Cloud PC usage pagination exceeded $cpcMaxPages pages - stopping early" -ForegroundColor Yellow
                        $cpcPagingIncomplete = $true
                        break
                    }

                    $cpcBodyJson = @{
                        select = @('CloudPcId','ManagedDeviceName','UserPrincipalName','TotalUsageInHour','LastActiveTime','CreatedDate','PcType','DaysSinceLastSignIn','NeverSignedIn','CloudPCStatus')
                        top    = $cpcTop
                        skip   = $cpcSkip
                    } | ConvertTo-Json -Depth 3

                    # ROOT CAUSE (2026-08-28). This endpoint is DOCUMENTED to return a Stream:
                    # Microsoft's own example response is
                    #     HTTP/1.1 200 OK
                    #     Content-Type: application/octet-stream
                    #     { "TotalRowCount": N, "Schema": [...], "Values": [[...]] }
                    # -- a JSON body served under a NON-JSON content type. Invoke-MgGraphRequest
                    # refuses to auto-parse that and throws ValidationMetadataException
                    # ("Non-Json response of OctetStream ... specify -OutputFilePath"), so the
                    # previous direct call could NEVER succeed: every run fell into the catch
                    # below, the provisioned-list fallback supplied no hours, and
                    # 150-CloudPcUtilization then booked full-cost reclaims on that absence.
                    # Confirmed never to have worked -- no retained run in output/ has a populated
                    # "Cloud PC Total Hours (90d)" column, on any tenant.
                    # The fix is the pattern this repo already uses for every other
                    # stream-returning report (Helpers.psm1 Download-GraphReport): take the stream
                    # to a file, then parse it. -AsHashtable is load-bearing -- the Schema/Values
                    # reads below use the hashtable ContainsKey API.
                    $cpcTempFile = Join-Path ([System.IO.Path]::GetTempPath()) "loa_cpc_$([guid]::NewGuid().ToString('N')).json"
                    $cpcResp = $null
                    try {
                        Invoke-GraphWithRetry -Method POST -Uri $cpcUri -Body $cpcBodyJson -ContentType 'application/json' -OutputFilePath $cpcTempFile
                        if (Test-Path -LiteralPath $cpcTempFile) {
                            $cpcRaw = Get-Content -LiteralPath $cpcTempFile -Raw -Encoding UTF8
                            if (-not [string]::IsNullOrWhiteSpace($cpcRaw)) {
                                $cpcResp = $cpcRaw | ConvertFrom-Json -AsHashtable
                            }
                        }
                    } finally {
                        Remove-Item -LiteralPath $cpcTempFile -Force -ErrorAction SilentlyContinue
                    }
                    # An empty body is a failure to MEASURE, not a measured zero. (An UNPARSEABLE
                    # body takes a different route: ConvertFrom-Json throws past the finally to the
                    # outer catch, which also leaves the flag false -- correct, but not this path.)
                    # Mark the read incomplete: pages already collected are real, but the ones
                    # after this point were never seen, and their users must not be assessed.
                    if ($null -eq $cpcResp) { $cpcPagingIncomplete = $true; break }

                    if (-not $cpcSchema -and $cpcResp.ContainsKey('Schema')) { $cpcSchema = $cpcResp['Schema'] }
                    $cpcVals = if ($cpcResp.ContainsKey('Values')) { $cpcResp['Values'] } else { $null }
                    if ($cpcVals -and $cpcVals.Count -gt 0) {
                        foreach ($v in $cpcVals) { $cpcAllValues.Add($v) }
                        $cpcSkip += $cpcVals.Count
                    }
                } while ($cpcVals -and $cpcVals.Count -eq $cpcTop)

                if ($cpcSchema -and $cpcAllValues.Count -gt 0) {
                    $cpcColNames = @($cpcSchema | ForEach-Object { if ($_ -is [hashtable]) { $_['Column'] } else { $_.Column } })
                    foreach ($valRow in $cpcAllValues) {
                        $obj = [ordered]@{}
                        for ($i = 0; $i -lt $cpcColNames.Count; $i++) {
                            $obj[$cpcColNames[$i]] = if ($i -lt $valRow.Count) { $valRow[$i] } else { $null }
                        }
                        $cloudPcUsageData.Add([PSCustomObject]$obj)
                    }
                }
                # The flag means "per-user connection hours were MEASURED FOR EVERY Cloud PC" --
                # not "the call did not throw", and not "we got some rows". Both terms are needed:
                # the row count catches an empty 200, a changed payload shape and a null first
                # page; the completeness flag catches a read that started fine and stopped early.
                # $provisionedCloudPCs.Count -gt 0 is already proven above, so zero rows is a
                # provable failure to measure Cloud PCs we know exist. Anything short of a
                # complete read is reported as unmeasured, because a partially-read report is
                # indistinguishable, per user, from a user who never connected.
                $cloudPcUsageLoaded = ((-not $cpcPagingIncomplete) -and $cloudPcUsageData.Count -gt 0)
                if ($cloudPcUsageLoaded) {
                    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
                        Write-Verbose -Message "    Cloud PC usage report: $($cloudPcUsageData.Count) Cloud PC(s)"
                    } else {
                        Write-Host "    Cloud PC usage report: $($cloudPcUsageData.Count) Cloud PC(s)" -ForegroundColor DarkGreen
                    }
                } elseif ($cpcPagingIncomplete) {
                    Write-Log "Cloud PC aggregated report stopped early after $($cloudPcUsageData.Count) row(s) - the read is incomplete, so utilization cannot be assessed" -Level WARN
                    Write-Host "    Cloud PC usage report incomplete - utilization will not be assessed" -ForegroundColor Yellow
                    if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Cloud PC usage - report read was incomplete") }
                } else {
                    Write-Log "Cloud PC usage report returned no rows for $($provisionedCloudPCs.Count) provisioned Cloud PC(s) - utilization cannot be assessed" -Level WARN
                    Write-Host "    Cloud PC usage report returned no rows - utilization will not be assessed" -ForegroundColor Yellow
                    if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Cloud PC usage - report returned no rows") }
                }
            } catch {
                Write-Log "Cloud PC aggregated report failed - falling back to provisioned list" -Level WARN -ErrorRecord $_
                Write-Host "    Cloud PC usage report unavailable - using provisioned list: $($_.Exception.Message)" -ForegroundColor Yellow
                # Only seed devices the report did NOT already return. Before the request was
                # fixed the call threw on page 1 every time, so real and fallback rows could never
                # coexist; now a later page can throw on top of pages that succeeded, and the
                # lookup builder APPENDS type/status/device-name with '+=' -- which would render
                # "Windows 365 Enterprise; Windows 365 Enterprise" for the same machine.
                $cpcSeenIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                foreach ($seen in $cloudPcUsageData) {
                    if ($seen.CloudPcId) { [void]$cpcSeenIds.Add([string]$seen.CloudPcId) }
                }
                foreach ($cpcDev in $provisionedCloudPCs) {
                    if ($cpcDev.Id -and $cpcSeenIds.Contains([string]$cpcDev.Id)) { continue }
                    $cloudPcUsageData.Add([PSCustomObject]@{
                        CloudPcId = $cpcDev.Id; ManagedDeviceName = $cpcDev.ManagedDeviceName
                        UserPrincipalName = $cpcDev.UserPrincipalName; TotalUsageInHour = $null
                        # LastActiveTime stays NULL on this path. lastModifiedDateTime is when the
                        # Cloud PC RECORD changed (reprovision, rename, policy edit) -- not a
                        # connection. :289-301 below derives a "days since last connection" from
                        # whatever sits here, so putting a modification time in it rendered
                        # "last Cloud PC connection N days ago" from a fact that is not a connection.
                        CreatedDate = $null; LastActiveTime = $null
                        PcType = $cpcDev.ServicePlanName; DaysSinceLastSignIn = $null
                        NeverSignedIn = $null; CloudPCStatus = if ($cpcDev.PSObject.Properties['Status']) { $cpcDev.Status } else { $null }
                    })
                }
                # No flag assignment here BY DESIGN -- see the derivation on the success path.
                # The fallback supplies inventory (type, device name) but measures no hours, and
                # an unmeasured collection must never present as a measured zero.
            }
        } else {
            if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
                Write-Verbose -Message "    No Cloud PCs provisioned - skipping usage report"
            } else {
                Write-Host "    No Cloud PCs provisioned - skipping usage report" -ForegroundColor Yellow
            }
        }
    } else {
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "  No CPC/W365 SKUs in tenant."
        } else {
            Write-Host "  No CPC/W365 SKUs in tenant." -ForegroundColor DarkGray
        }
    }

    # -- Cloud PC lookups --
    # CreatedDate has been in the Graph select since this collector was written but was never
    # read anywhere, so a Cloud PC's PROVISIONING AGE was unavailable to any consumer. It is the
    # missing floor under every zero-usage finding: a machine built last week has no usage for a
    # reason that is not waste. Newest (smallest age) across the user's machines, because that is
    # the conservative direction -- if any of them is new, part of the booked cost is not yet
    # assessable.
    $lkpCloudPcCreatedDate     = @{}
    $_cpcHourLookups           = Get-LoaCloudPcUsageHourLookups -UsageData $cloudPcUsageData
    $lkpCloudPcUsageHours      = $_cpcHourLookups.Hours
    $lkpCloudPcUsageUnread     = $_cpcHourLookups.Unread
    $lkpCloudPcDaysSinceSignIn = @{}
    $lkpCloudPcNeverSignedIn   = @{}
    $lkpCloudPcStatus          = @{}
    $lkpCloudPcType            = @{}
    $lkpCloudPcLastActive      = @{}
    $lkpCloudPcDeviceName      = @{}
    foreach ($cpc in $cloudPcUsageData) {
        $cpcUpn = $cpc.UserPrincipalName
        if (-not $cpcUpn) { continue }
        $cpcUpnKey = $cpcUpn.ToString().Trim().ToLower()
        $dsls = $null
        # Same coercion class as 050:90 / 150:127, and it goes LIVE with the request fix above:
        # a Cloud PC connected TODAY reports DaysSinceLastSignIn = 0, and `0 -ne ''` is FALSE, so
        # the real measured value was discarded and the code fell through to deriving a date from
        # LastActiveTime instead. Measured zero is a value, not an absence.
        if (-not [string]::IsNullOrWhiteSpace([string]$cpc.DaysSinceLastSignIn)) {
            try { $dsls = [int]$cpc.DaysSinceLastSignIn } catch { }
        }
        if ($null -eq $dsls -and $cpc.LastActiveTime) {
            # BF-170: the value may already BE a [datetime] (ConvertFrom-Json materializes ISO
            # 8601), and .ToString() on one renders in the MACHINE culture, which an invariant
            # parse then reads as MM/dd. ConvertTo-LoaCpcDateTime uses a [datetime] as-is and
            # keeps the InvariantCulture/RoundtripKind parse for strings + UtcNow (matches
            # UserContext sign-in parsing): a culture-sensitive Parse against local Get-Date
            # misreads non-ISO sessions and inflates the day count by the machine UTC offset.
            $_lastActiveDt = ConvertTo-LoaCpcDateTime $cpc.LastActiveTime
            if ($null -ne $_lastActiveDt) {
                $dsls = [int][math]::Floor(([datetime]::UtcNow - $_lastActiveDt).TotalDays)
            }
        }
        if ($null -ne $dsls) {
            if ($dsls -lt 0) { $dsls = 0 }
            if (-not $lkpCloudPcDaysSinceSignIn.ContainsKey($cpcUpnKey) -or $dsls -lt $lkpCloudPcDaysSinceSignIn[$cpcUpnKey]) {
                $lkpCloudPcDaysSinceSignIn[$cpcUpnKey] = $dsls
            }
        }
        if ($null -ne $cpc.NeverSignedIn) {
            $nsi = Test-LoaCpcNeverSignedIn $cpc.NeverSignedIn
            if ($nsi) { $lkpCloudPcNeverSignedIn[$cpcUpnKey] = $true }
            elseif (-not $lkpCloudPcNeverSignedIn.ContainsKey($cpcUpnKey)) { $lkpCloudPcNeverSignedIn[$cpcUpnKey] = $false }
        }
        $cpcSt = if ($cpc.CloudPCStatus) { $cpc.CloudPCStatus.ToString().Trim() } else { '' }
        if ($cpcSt) {
            if ($lkpCloudPcStatus.ContainsKey($cpcUpnKey)) { $lkpCloudPcStatus[$cpcUpnKey] += "; $cpcSt" }
            else { $lkpCloudPcStatus[$cpcUpnKey] = $cpcSt }
        }
        # BF-170: the value is usually already a [datetime] (ConvertFrom-Json materializes ISO
        # 8601), and the old comment here claimed "Culture-safe: InvariantCulture + RoundtripKind"
        # -- true for STRING input only. .ToString() on a [datetime] renders in the MACHINE
        # culture (en-BE: dd/MM/yyyy) and the invariant re-parse then swapped day/month (day <= 12,
        # which can land in the FUTURE and clamp the age to 0) or failed outright (day > 12), so on
        # any non-invariant machine NO row ever got a correct age. ConvertTo-LoaCpcDateTime uses a
        # [datetime] as-is and keeps the InvariantCulture/RoundtripKind parse for strings.
        # Direction: with a real age the 150-CloudPcUtilization machine-age floor can both give
        # money back (a genuinely old machine is no longer hedged by a false 0-day age) and
        # legitimately hedge (a genuinely new machine now measured correctly). Both are correct --
        # the floor finally runs on real input.
        if ($cpc.CreatedDate) {
            $_cd = ConvertTo-LoaCpcDateTime $cpc.CreatedDate
            if ($null -ne $_cd) {
                $_age = [int][math]::Floor(([datetime]::UtcNow - $_cd).TotalDays)
                if ($_age -lt 0) { $_age = 0 }
                if (-not $lkpCloudPcCreatedDate.ContainsKey($cpcUpnKey) -or $_age -lt $lkpCloudPcCreatedDate[$cpcUpnKey]) {
                    $lkpCloudPcCreatedDate[$cpcUpnKey] = $_age
                }
            }
        }
        $pt = if ($cpc.PcType) { $cpc.PcType.ToString().Trim() } else { '' }
        if ($pt) {
            if ($lkpCloudPcType.ContainsKey($cpcUpnKey)) { $lkpCloudPcType[$cpcUpnKey] += "; $pt" }
            else { $lkpCloudPcType[$cpcUpnKey] = $pt }
        }
        # LastActiveTime - most recent across all Cloud PCs for this user.
        # Compare as parsed datetimes -- a lexicographic string compare breaks when the
        # API mixes timestamp precisions/offsets; fall back to string compare only when
        # either side fails to parse.
        # BF-170: parse the new candidate ONCE through the helper, because the value is usually
        # already a [datetime] and .ToString() on one renders in the machine culture. When it
        # parses, the STORED value is normalized to a culture-neutral sortable form -- which also
        # makes the string-compare fallback below a CORRECT lexicographic ordering instead of a
        # dd/MM one. That stored value's only consumer is OutputWriter.psm1:321, the display-only
        # CSV cell "Cloud PC Last Active" (verified: no scenario reads it), so the format change
        # is safe. The raw .ToString() below is reached ONLY when the helper returned $null, i.e.
        # the value was NOT a [datetime], so it can never culture-render a date.
        if ($cpc.LastActiveTime) {
            $_latDt = ConvertTo-LoaCpcDateTime $cpc.LastActiveTime
            $lat = if ($null -ne $_latDt) { $_latDt.ToString('yyyy-MM-dd HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture) }
                   else { $cpc.LastActiveTime.ToString().Trim() }
            if ($lat) {
                $_replaceLat = -not $lkpCloudPcLastActive.ContainsKey($cpcUpnKey)
                if (-not $_replaceLat) {
                    $_curLat = ConvertTo-LoaCpcDateTime $lkpCloudPcLastActive[$cpcUpnKey]
                    $_replaceLat = if ($null -ne $_latDt -and $null -ne $_curLat) { $_latDt -gt $_curLat } else { $lat -gt $lkpCloudPcLastActive[$cpcUpnKey] }
                }
                if ($_replaceLat) { $lkpCloudPcLastActive[$cpcUpnKey] = $lat }
            }
        }
        # DeviceName - semicolon-joined for multi-CPC users
        $dn = if ($cpc.ManagedDeviceName) { $cpc.ManagedDeviceName.ToString().Trim() } else { '' }
        if ($dn) {
            if ($lkpCloudPcDeviceName.ContainsKey($cpcUpnKey)) { $lkpCloudPcDeviceName[$cpcUpnKey] += "; $dn" }
            else { $lkpCloudPcDeviceName[$cpcUpnKey] = $dn }
        }
    }

    # -- Subscription lifecycle --
    $lkpSubscription = @{}
    try {
        Read-LoaSubscriptionLifecycle -Map $lkpSubscription
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "  $($subscribedSkus.Count) SKU(s), $($lkpSubscription.Count) subscription(s)."
        } else {
            Write-Host "  $($subscribedSkus.Count) SKU(s), $($lkpSubscription.Count) subscription(s)." -ForegroundColor Green
        }
    } catch {
        Write-Log "Subscription lifecycle retrieval failed" -Level ERROR -ErrorRecord $_
        Write-Warning "  Could not retrieve subscription lifecycle: $($_.Exception.Message)"
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Subscription lifecycle - $($_.Exception.Message)") }
    }

    # -- Cloud Licensing API (beta) --
    # A persistent 403 Forbidden here on every run (even with CloudLicensing.Read.All
    # granted) is not necessarily a permission bug: per Microsoft Learn's own permissions
    # table for this endpoint, Directory.Read.All (or Directory.ReadWrite.All) is listed
    # as a valid "higher privileged" Application-permission fallback for
    # /admin/cloudLicensing/allotments -- Graph will accept either credential. This app
    # registration gained Directory.Read.All separately (sign-in log evidence, PR #86), so
    # once a customer re-consents for that change, this 403 may resolve as a side effect if
    # the root cause was a stale/failed grant on CloudLicensing.Read.All specifically. This
    # is also a /beta-only, preview-status API ("not supported in production applications"
    # per Microsoft Learn); either way the failure already degrades gracefully below
    # (CloudLicensingLoaded=$false).
    $cloudLicensingData   = @{}
    $clAssignmentErrors   = @{}
    $clWaitingMembers     = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $cloudLicensingLoaded = $false
    # Sub-fetch completeness (cubic PR #101): the assignmentErrors fetch has its own
    # catch below, so allotments can succeed (CloudLicensingLoaded=$true) while the
    # errors map is silently empty. This flag lets UserContext's per-row CloudLicensing
    # marker fire on that partial failure too. Defaults $true -- the outer catch path is
    # already covered by CloudLicensingLoaded staying $false.
    $clAssignmentErrorsLoaded = $true
    try {
        Write-Host "  Loading Cloud Licensing API (beta) ..." -ForegroundColor DarkGray
        $allotUri = "https://graph.microsoft.com/beta/admin/cloudLicensing/allotments"
        while ($allotUri) {
            $allotResp = Invoke-GraphWithRetry -Method GET -Uri $allotUri
            foreach ($allot in $allotResp['value']) {
                $skuPart = $allot['skuPartNumber']; $allotted = $allot['allottedUnits']; $consumed = $allot['consumedUnits']; $allotId = $allot['id']
                $capacityPct = if ($allotted -gt 0) { [math]::Round(($consumed / $allotted) * 100) } else { 0 }
                $isTrial = $false; $subState = "unknown"; $subStartDate = $null; $subNextLifecycle = $null
                $subs = $allot['subscriptions']
                if ($subs) {
                    foreach ($sub in $subs) {
                        $tags = $sub['tags']
                        if ($tags -and ($tags -match 'trial' -or ($tags -is [System.Collections.IEnumerable] -and $tags -contains 'trial'))) { $isTrial = $true }
                        $st = $sub['state']; if ($st) { $subState = $st }
                        if ($sub['startDate']) { $subStartDate = $sub['startDate'] }
                        if ($sub['nextLifecycleDate']) { $subNextLifecycle = $sub['nextLifecycleDate'] }
                    }
                }
                if (-not $cloudLicensingData.ContainsKey($skuPart)) {
                    $cloudLicensingData[$skuPart] = @{ IsTrial = $isTrial; State = $subState; StartDate = $subStartDate; NextLifecycle = $subNextLifecycle; CapacityPct = $capacityPct; AllottedUnits = $allotted; ConsumedUnits = $consumed }
                } else {
                    $ex = $cloudLicensingData[$skuPart]
                    if ($isTrial) { $ex.IsTrial = $true }
                    $ex.AllottedUnits += $allotted; $ex.ConsumedUnits += $consumed
                    if ($ex.AllottedUnits -gt 0) { $ex.CapacityPct = [math]::Round($ex.ConsumedUnits / $ex.AllottedUnits * 100, 0) }
                    # TryParse Invariant/RoundtripKind (mirrors Add-SubscriptionToLifecycleMap):
                    # a bare [datetime] cast is culture-sensitive and throws on a malformed
                    # date, killing the whole Cloud Licensing load under EAP=Stop.
                    if ($subNextLifecycle) {
                        $_newLc = [datetime]::MinValue
                        if ([datetime]::TryParse([string]$subNextLifecycle, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$_newLc)) {
                            $_curLc = [datetime]::MinValue
                            $_haveCurLc = $ex.NextLifecycle -and [datetime]::TryParse([string]$ex.NextLifecycle, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$_curLc)
                            if (-not $_haveCurLc -or ($_newLc -lt $_curLc)) { $ex.NextLifecycle = $subNextLifecycle }
                        }
                    }
                }
                if ($consumed -ge $allotted -and $allotted -gt 0) {
                    try {
                        $wmUri = "https://graph.microsoft.com/beta/admin/cloudLicensing/allotments/$allotId/waitingMembers"
                        while ($wmUri) { $wmResp = Invoke-GraphWithRetry -Method GET -Uri $wmUri; foreach ($wm in $wmResp['value']) { if ($wm['id']) { [void]$clWaitingMembers.Add($wm['id']) } }; $wmUri = $wmResp['@odata.nextLink'] }
                    } catch {
                        # Non-fatal (allotment data itself loaded), but never silent: an empty
                        # waiting-members list must be distinguishable from a failed fetch.
                        Write-Log "Cloud Licensing waitingMembers fetch failed for allotment $allotId -- waiting-member data is incomplete" -Level WARN -ErrorRecord $_
                        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Cloud Licensing waitingMembers (allotment $allotId) - $($_.Exception.Message)") }
                    }
                }
            }
            $allotUri = $allotResp['@odata.nextLink']
        }
        try {
            $errUri = "https://graph.microsoft.com/beta/admin/cloudLicensing/assignmentErrors"
            while ($errUri) {
                $errResp = Invoke-GraphWithRetry -Method GET -Uri $errUri
                foreach ($err in $errResp['value']) {
                    $targetId = $err['assignedTo']
                    if (-not $targetId) { $ab = $err['assignedTo@odata.bind']; if ($ab) { $targetId = ($ab -split '/')[-1] -replace "[()']","" } }
                    if ($targetId) {
                        $errMsg = $err['errorCode']; if (-not $errMsg) { $errMsg = $err['message'] }; if (-not $errMsg) { $errMsg = "Unknown" }
                        if (-not $clAssignmentErrors.ContainsKey($targetId)) { $clAssignmentErrors[$targetId] = [System.Collections.Generic.List[string]]::new() }
                        $clAssignmentErrors[$targetId].Add($errMsg)
                    }
                }
                $errUri = $errResp['@odata.nextLink']
            }
        } catch {
            # Non-fatal, but never silent: the per-user 'Cloud License Errors' CSV column is
            # populated from $clAssignmentErrors -- on a failed fetch an empty column would
            # otherwise read as "no errors" when the truth is "could not check".
            Write-Log "Cloud Licensing assignmentErrors fetch failed -- the per-user 'Cloud License Errors' column may be incomplete for this run" -Level WARN -ErrorRecord $_
            if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Cloud Licensing assignmentErrors - $($_.Exception.Message)") }
            $clAssignmentErrorsLoaded = $false
        }
        $cloudLicensingLoaded = $true
        $trialCount = @($cloudLicensingData.GetEnumerator() | Where-Object { $_.Value.IsTrial }).Count
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "  Cloud Licensing: $($cloudLicensingData.Count) allotment(s), $trialCount trial(s)."
        } else {
            Write-Host "  Cloud Licensing: $($cloudLicensingData.Count) allotment(s), $trialCount trial(s)." -ForegroundColor Green
        }
    } catch {
        Write-Log "Cloud Licensing API not available" -Level WARN -ErrorRecord $_
        Write-Warning "  Cloud Licensing API not available: $($_.Exception.Message)"
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Cloud Licensing API (beta) - $($_.Exception.Message)") }
    }

    # -- [5/12] Users --
    Write-Host "`n[5/12] Retrieving users ..." -ForegroundColor Cyan
    Write-Log "[5/12] Retrieving users"
    $userLicenseMap      = @{}
    # createdDateTime: non-default property, requires explicit $select (per Microsoft Learn
    # user resource type reference). Used by 030-NeverSignedIn to disambiguate "truly never
    # signed in" from "sign-in beyond Graph retention (~180 days)". Property is null for
    # users created before June 2018 or on-prem-synced before June 2018 -- consumers must
    # handle null.
    # creationType / externalUserState (2026-09-07, the guest-mailbox question): a guest
    # INVITED from another organisation through B2B collaboration carries
    # creationType = 'Invitation' and an externalUserState (PendingAcceptance / Accepted);
    # an internal guest -- credentials in this tenant, or a member converted to Guest --
    # carries neither. Both are plain v1.0 user properties (no new permission), both are
    # non-default so they must be named here, and both are null on every member. Consumed
    # by UserContext.psm1 (IsB2BInvitedGuest / ExternalUserState) and, through it, by
    # 125-GuestReview: Learn ("Common considerations for multitenant user management")
    # states a B2B external user cannot be issued a token for Exchange Online even when
    # licensed, so the GUEST can never open the mailbox such a licence provisions -- which is
    # not the same as the mailbox being unused, so 125 drops the replacement plan only on an
    # idle, unheld, unarchived, non-forwarding mailbox.
    $selectProps = "id,userPrincipalName,displayName,accountEnabled,department,jobTitle,usageLocation,userType,assignedLicenses,companyName,country,createdDateTime,creationType,externalUserState"
    $userGraphUri = "/v1.0/users?`$select=$selectProps&`$top=999"
    $lkpUserObj   = @{}; $idToUpn = @{}; $upnToId = @{}; $lkpAssignedLicenses = @{}
    $totalUserCount = 0; $disabledAccountCount = 0

    do {
        $response = Invoke-GraphWithRetry -Method GET -Uri $userGraphUri
        foreach ($u in $response['value']) {
            $upn = $u['userPrincipalName']; if (-not $upn) { continue }
            $upnKey = $upn.ToString().Trim().ToLower(); $totalUserCount++
            $lkpUserObj[$upnKey] = [PSCustomObject]@{ DisplayName = $u['displayName']; UserType = $u['userType']; Department = $u['department']; CompanyName = $u['companyName']; Country = $u['country']; AccountEnabled = $u['accountEnabled']; CreatedDateTime = $u['createdDateTime']; CreationType = $u['creationType']; ExternalUserState = $u['externalUserState'] }
            if ($u['id']) { $idToUpn[$u['id']] = $upnKey; $upnToId[$upnKey] = $u['id'] }
            $assigned = $u['assignedLicenses']
            if ($assigned -and $assigned.Count -gt 0) { $lkpAssignedLicenses[$upnKey] = $assigned } else { $userLicenseMap[$upnKey] = "[UNLICENSED]" }
            if ($u['accountEnabled'] -eq $false) { $disabledAccountCount++ }
        }
        $userGraphUri = $response['@odata.nextLink']
        if ($totalUserCount % 5000 -eq 0 -and $totalUserCount -gt 0) { Write-Host "    $totalUserCount users fetched ..." -ForegroundColor DarkGray }
    } while ($userGraphUri)

    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "  $totalUserCount user(s) retrieved$(if ($disabledAccountCount -gt 0) { " ($disabledAccountCount disabled)" })."
    } else {
        Write-Host "  $totalUserCount user(s) retrieved$(if ($disabledAccountCount -gt 0) { " ($disabledAccountCount disabled)" })." -ForegroundColor Green
    }

    # -- [6/12] Sign-in & license assignment states --
    Write-Host "`n[6/12] Fetching sign-in activity & license assignment states (beta) ..." -ForegroundColor Cyan
    Write-Log "[6/12] Fetching sign-in activity & license assignment states"
    $lkpSignIn = @{}; $lkpLicAssignment = @{}; $groupNameCache = @{}; $signInDataLoaded = $false
    try {
        $betaUri = "https://graph.microsoft.com/v1.0/users?`$select=userPrincipalName,signInActivity,licenseAssignmentStates&`$top=999"
        $betaPageCount = 0
        while ($betaUri) {
            $betaPageCount++
            $resp = Invoke-GraphWithRetry -Method GET -Uri $betaUri
            foreach ($u in $resp['value']) {
                $uUpn = $u['userPrincipalName']; if (-not $uUpn) { continue }
                $uUpnKey = $uUpn.ToString().Trim().ToLower()
                $uSia = $u['signInActivity']; if ($uSia) { $lkpSignIn[$uUpnKey] = $uSia }
                $uLas = $u['licenseAssignmentStates']; if ($uLas) { $lkpLicAssignment[$uUpnKey] = $uLas }
            }
            $betaUri = $resp['@odata.nextLink']
            if ($betaPageCount % 10 -eq 0) { Write-Host "    ... $betaPageCount pages" -ForegroundColor DarkGray }
        }
        $groupIds = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($states in $lkpLicAssignment.Values) { foreach ($s in $states) { $abg = $s['assignedByGroup']; if ($abg) { [void]$groupIds.Add($abg) } } }
        foreach ($gid in $groupIds) {
            # A failed or blank lookup leaves the id as the name; the bulk group inventory below may still replace
            # it. ${gid} is delimited because "$gid?" reads as a variable named "gid?" and sends no id.
            try {
                $g = Invoke-GraphWithRetry -Method GET -Uri "https://graph.microsoft.com/v1.0/groups/${gid}?`$select=displayName"
                $groupNameCache[$gid] = if ([string]::IsNullOrWhiteSpace($g['displayName'])) { $gid } else { $g['displayName'] }
            }
            catch { $groupNameCache[$gid] = $gid }
        }
        $signInDataLoaded = ($lkpSignIn.Count -gt 0)
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            if (-not $signInDataLoaded) { Write-Host "  Sign-in: $($lkpSignIn.Count)$(if (-not $signInDataLoaded) { ' [WARNING: no signInActivity data found]' }), Lic-assignment: $($lkpLicAssignment.Count), $($groupIds.Count) group(s). ($betaPageCount pages)" -ForegroundColor $(if ($signInDataLoaded) { 'Green' } else { 'Yellow' }) }
        } else {
            Write-Host "  Sign-in: $($lkpSignIn.Count)$(if (-not $signInDataLoaded) { ' [WARNING: no signInActivity data found]' }), Lic-assignment: $($lkpLicAssignment.Count), $($groupIds.Count) group(s). ($betaPageCount pages)" -ForegroundColor $(if ($signInDataLoaded) { 'Green' } else { 'Yellow' })
        }
        # DR-023 (PR-2 Task 19): a SUCCESSFUL fetch where zero rows carried signInActivity
        # (AuditLog.Read.All not consented, or no Entra tier exposing the property) only
        # printed a console warning -- it never reached the end-of-run warning rollup, so
        # the "SignInData withheld, sign-in scenarios skipped" consequence was easy to miss.
        # Row-count semantics stay conservative by design; this only adds visibility.
        if (-not $signInDataLoaded) {
            if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Sign-in activity - user fetch succeeded but no signInActivity values were returned; sign-in-based scenarios will be skipped") }
        }
    } catch {
        Write-Log "Failed to retrieve beta user data" -Level ERROR -ErrorRecord $_
        Write-Warning "  Could not retrieve beta user data: $($_.Exception.Message)"
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Sign-in activity & license assignment - $($_.Exception.Message)") }
    }

    # -- Group license inventory --
    $groupLicenseInventory = [System.Collections.Generic.List[PSCustomObject]]::new()
    $groupDirectOverlap = @{}
    try {
        $licensedGroups = @(Get-MgGroup -All -Property Id, DisplayName, AssignedLicenses, MembershipRule, Visibility -ErrorAction Stop | ForEach-Object {
            Set-LoaGroupVisibility -Group $_
            if ($_.AssignedLicenses -and $_.AssignedLicenses.Count -gt 0) { $_ }
        })
        foreach ($lg in $licensedGroups) {
            # No Get-MgGroupMember fallback. A zero is useful only with verified access.
            $memberCount = -1
            if (-not (Test-LoaMembershipUnavailable $lg.Id)) {
                try {
                    $rawCount = Invoke-GraphWithRetry -Method GET -Uri "https://graph.microsoft.com/v1.0/groups/$($lg.Id)/members/`$count" -Headers @{ 'ConsistencyLevel' = 'eventual' }
                    if ([string]$rawCount -notmatch '^[0-9]+$') { throw 'Invalid count' }
                    $memberCount = [int]$rawCount
                } catch {
                    Write-Log "Member count unavailable for a licensing group -- /members/`$count endpoint failed" -Level WARN
                }
            }
            $skuNames = @()
            foreach ($alic in $lg.AssignedLicenses) {
                $skuObj = $subscribedSkus | Where-Object { $_.SkuId -eq $alic.SkuId } | Select-Object -First 1
                $skuName = if ($skuObj) { $skuObj.SkuPartNumber } else { $alic.SkuId }
                $disabledCount = if ($alic.DisabledPlans) { $alic.DisabledPlans.Count } else { 0 }
                $skuNames += if ($disabledCount -gt 0) { "$skuName ($disabledCount plans disabled)" } else { $skuName }
            }
            $isDynamic = if ($lg.MembershipRule) { "Dynamic" } else { "Assigned" }
            $groupLicenseInventory.Add([PSCustomObject]@{
                'Group Name' = $lg.DisplayName; 'Group ID' = $lg.Id; 'Membership Type' = $isDynamic
                'Member Count' = $memberCount; 'Also Direct' = 0; 'Assigned Licenses' = ($skuNames -join "; "); 'License Count' = $lg.AssignedLicenses.Count
            })
        }
        foreach ($lg in $licensedGroups) {
            if ($lg.Id -and $lg.DisplayName -and (-not $groupNameCache.ContainsKey($lg.Id) -or $groupNameCache[$lg.Id] -eq $lg.Id)) {
                $groupNameCache[$lg.Id] = $lg.DisplayName
            }
        }
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            if ($groupLicenseInventory.Count -gt 0) { Write-Verbose -Message "  $($groupLicenseInventory.Count) licensing group(s) found." }
        } else {
            if ($groupLicenseInventory.Count -gt 0) { Write-Host "  $($groupLicenseInventory.Count) licensing group(s) found." -ForegroundColor Green }
        }
    } catch {
        Write-Log "Group licensing inventory failed" -Level ERROR -ErrorRecord $_
        Write-Warning "  Could not retrieve group licensing inventory: $($_.Exception.Message)"
    }

    # -- Build per-user license map from assigned licenses --
    $userDisabledPlansMap = @{}
    $userLicenseOffTokensMap = @{}
    foreach ($upnKey in $lkpAssignedLicenses.Keys) {
        $assigned = $lkpAssignedLicenses[$upnKey]
        $skuParts = [System.Collections.Generic.List[string]]::new()
        foreach ($al in $assigned) {
            $skuId = $al['skuId']
            if ($skuId -and $skuIdToPartNumber.ContainsKey($skuId)) { $skuParts.Add($skuIdToPartNumber[$skuId]) }
        }
        # Collect disabled service plans
        $disabledPlanSet = Get-LoaUserDisabledPlanSet -AssignedLicenses $assigned -SkuIdToServicePlans $skuIdToServicePlans -PlanNameToStringId $planNameToStringId -SkuIdToPartNumber $skuIdToPartNumber -SuiteIncludes $suiteIncludes
        if ($skuParts.Count -gt 0) {
            $userLicenseMap[$upnKey] = ($skuParts | Sort-Object) -join "; "
        } else {
            $userLicenseMap[$upnKey] = "[UNLICENSED]"
        }
        if ($disabledPlanSet.Count -gt 0) {
            $userDisabledPlansMap[$upnKey] = $disabledPlanSet
        }
        # The same plans, per held licence (070 reads it): which licence has what switched off.
        $licenseOffTokens = Get-LoaUserLicenseOffTokenMap -AssignedLicenses $assigned -SkuIdToServicePlans $skuIdToServicePlans -PlanNameToStringId $planNameToStringId -SkuIdToPartNumber $skuIdToPartNumber -SuiteIncludes $suiteIncludes
        if ($licenseOffTokens.Count -gt 0) {
            $userLicenseOffTokensMap[$upnKey] = $licenseOffTokens
        }
    }

    # -- B2B guest license ratio --
    $b2bGuestsCovered = $false
    $guestCount = @($lkpUserObj.Values | Where-Object { $_.UserType -eq 'Guest' }).Count
    if ($guestCount -gt 0) {
        $memberCount2 = $totalUserCount - $guestCount
        if ($memberCount2 -gt 0 -and ($guestCount / $memberCount2) -le 5) { $b2bGuestsCovered = $true }
    }

    # -- High-privilege roles set (~54 roles matching golden image) --
    $highPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($r in @(
        # Identity & Access Management
        "Global Administrator","Privileged Role Administrator","Privileged Authentication Administrator",
        "Authentication Administrator","Authentication Extensibility Administrator",
        "Authentication Extensibility Password Administrator","Authentication Policy Administrator",
        "Conditional Access Administrator","Identity Governance Administrator",
        "User Administrator","Password Administrator","Helpdesk Administrator",
        "Groups Administrator","Hybrid Identity Administrator",
        "External Identity Provider Administrator","External ID User Flow Administrator",
        "External ID User Flow Attribute Administrator",
        "B2C IEF Keyset Administrator","B2C IEF Policy Administrator",
        "Permissions Management Administrator","Cloud Device Administrator",
        "Directory Writers","Domain Name Administrator","Directory Synchronization Accounts",
        # Application & Cloud
        "Application Administrator","Cloud Application Administrator",
        "Cloud App Security Administrator","Azure DevOps Administrator",
        "Microsoft Graph Data Connect Administrator",
        # Security & Compliance
        "Security Administrator","Security Operator",
        "Compliance Administrator","Compliance Data Administrator",
        "Azure Information Protection Administrator","Attack Simulation Administrator",
        "Customer Lockbox Access Approver","Global Secure Access Administrator","Global Reader",
        # Workload Admins (write access to Exchange/SharePoint/Teams/Intune)
        "Exchange Administrator","SharePoint Administrator",
        "SharePoint Advanced Management Administrator",
        "Teams Administrator","Teams Communications Administrator",
        "Intune Administrator","Skype for Business Administrator",
        # Finance & Licensing
        "Billing Administrator","License Administrator",
        # Backup & Data
        "Exchange Backup Administrator","SharePoint Backup Administrator",
        "Microsoft 365 Backup Administrator",
        # Attribute & Provisioning (write)
        "Attribute Assignment Administrator","Attribute Definition Administrator",
        "Attribute Log Administrator","Attribute Provisioning Administrator"
    )) {
        [void]$highPrivRoles.Add($r)
    }

    # -- Build allUPNs set --
    $allUPNs = [System.Collections.Generic.List[string]]::new()
    foreach ($upnKey in $lkpUserObj.Keys) { $allUPNs.Add($upnKey) }

    # -- [7/12] EXO mailbox types --
    $lkpMailboxType = @{}; $lkpLitigationHold = @{}; $lkpMailboxPrimarySmtp = @{}; $lkpSmtpToUpn = @{}
    $lkpMailboxHoldEvidence = @{}
    $lkpArchiveStatus = @{}; $lkpAutoExpandingArchive = @{}; $lkpAutoExpandingArchiveKnown = @{}
    $lkpForwardingTarget = @{}; $lkpDeliverAndForward = @{}
    $mailboxSweepLoaded = $false

    if ($exoConnected) {
        Write-Host "`n[7/12] Fetching mailbox types (EXO) ..." -ForegroundColor Cyan
        Write-Log "[7/12] Fetching mailbox types (EXO)"
        $script:_FetchMailboxTypes = {
            param([ref]$SweepCompleted)
            $mailboxSweepErrors = @()
            $allMailboxes = @(Get-EXOMailbox -ResultSize Unlimited -Properties RecipientTypeDetails, UserPrincipalName, PrimarySmtpAddress, LitigationHoldEnabled, InPlaceHolds, ArchiveStatus, AutoExpandingArchiveEnabled, ForwardingAddress, ForwardingSmtpAddress, DeliverToMailboxAndForward -ErrorVariable +mailboxSweepErrors)
            for ($i = 0; $i -lt $allMailboxes.Count; $i++) {
                $mbx = $allMailboxes[$i]; if (-not $mbx.UserPrincipalName) { continue }
                $mbxUpnLower = $mbx.UserPrincipalName.ToString().Trim().ToLower()
                $lkpMailboxType[$mbxUpnLower] = $mbx.RecipientTypeDetails.ToString()
                # LkpLitigationHold is the CONSERVATIVE guard: any marker at all (a hold, a retention policy, an
                # exclusion or something unread) keeps the mailbox hold-bound, so downstream scenario guards
                # (-not $ctx.IsLitigationHold) don't recommend a downgrade/removal that would break a hold.
                # Whether anything is actually preserved is the evidence map's question
                # (Get-LoaMailboxHoldEvidence), read by every consumer that asserts preservation.
                # KNOWN LIMITATION (EX-05, BUGS/expert-answers-2026-08-29.md): org-wide
                # Purview retention policies applied at the ORGANIZATION level do not stamp
                # per-mailbox InPlaceHolds, so this sweep does not detect them as holds.
                # Tenant-level existence IS collected (ComplianceCollection's
                # RetentionPoliciesLoaded / retention policy list) but is not joined
                # per-mailbox -- the join is cost-prohibitive at audit scale. Direction of
                # error is conservative for REMOVAL advice ONLY WHERE THE POLICY RETAINS:
                # Learn (purview/inactive-mailboxes-in-office-365) is explicit that the
                # retention settings must "retain content, or retain and then delete
                # content" for the mailbox to become inactive when the account is deleted,
                # and that "if the retention action is configured to only delete content,
                # the mailbox won't become inactive". A DELETE-ONLY policy therefore
                # provides no such backstop -- a first draft of this note claimed the
                # conversion happens under any retention policy, which overstates the
                # safety net (CodeRabbit #225). Exchange MRM retention policies never
                # create an inactive mailbox at all. What does hold for every case is the
                # weaker guarantee: every removal card tells the reader to verify holds
                # before acting.
                #
                # THAT ARGUMENT DOES NOT COVER DOWNGRADES, and the first draft of this note
                # implied it did (CodeRabbit #225). 120-ExoRightSizing proposes Plan 2 -> Plan 1,
                # which is not a removal: on a CONNECTED run its card carries no hold wording at
                # all (only the EXO-unverified branch asks for a hold and retention check before
                # downgrading), so a mailbox held solely by an org-wide retention policy reads
                # as hold-free and the delta is booked. Plan 1 also carries a smaller Recoverable
                # Items quota, which is the space a retention hold actually consumes. Left as a
                # known gap rather than papered over here: the honest fix is either a three-state
                # hold value (unknown vs measured-clear, ~15 scenario consumers) or a
                # retention-aware caveat on the downgrade cards using the tenant-level fact this
                # audit already holds. Both are their own change; see the follow-up tracker.
                $holdEvidence = Get-LoaMailboxHoldEvidence -Mailbox $mbx
                $lkpMailboxHoldEvidence[$mbxUpnLower] = $holdEvidence
                if ($holdEvidence.State -ne 'None') { $lkpLitigationHold[$mbxUpnLower] = $true }
                if ($mbx.ArchiveStatus) { $lkpArchiveStatus[$mbxUpnLower] = $mbx.ArchiveStatus.ToString() }
                $lkpAutoExpandingArchive[$mbxUpnLower] = ($mbx.AutoExpandingArchiveEnabled -eq $true)
                $knownAutoExpanding = ConvertTo-LoaNullableBoolean $mbx.AutoExpandingArchiveEnabled
                if ($null -ne $knownAutoExpanding) { $lkpAutoExpandingArchiveKnown[$mbxUpnLower] = $knownAutoExpanding }
                $fwdTarget = $null
                if ($mbx.ForwardingSmtpAddress) { $fwdTarget = $mbx.ForwardingSmtpAddress.ToString() -replace '^smtp:','' }
                elseif ($mbx.ForwardingAddress) { $fwdTarget = $mbx.ForwardingAddress.ToString() }
                if ($fwdTarget) { $lkpForwardingTarget[$mbxUpnLower] = $fwdTarget; $lkpDeliverAndForward[$mbxUpnLower] = ($mbx.DeliverToMailboxAndForward -eq $true) }
                $mbxSmtp = if ($mbx.PrimarySmtpAddress) { $mbx.PrimarySmtpAddress.ToString() } else { $mbx.UserPrincipalName }
                $mbxSmtpLower = $mbxSmtp.ToLower()
                $lkpMailboxPrimarySmtp[$mbxUpnLower] = $mbxSmtpLower
                if (-not $lkpSmtpToUpn.ContainsKey($mbxSmtpLower)) { $lkpSmtpToUpn[$mbxSmtpLower] = $mbxUpnLower }
                $allMailboxes[$i] = $null
            }
            $allMailboxes = $null; [System.GC]::Collect()
            if (@($mailboxSweepErrors).Count -eq 0) { $SweepCompleted.Value = $true }
        }

        $exoMbxRetried = $false
        :exoMbxRetry while ($true) {
            try {
                $mailboxSweepAttemptCompleted = $false
                & $script:_FetchMailboxTypes ([ref]$mailboxSweepAttemptCompleted)
                $mailboxSweepLoaded = $mailboxSweepAttemptCompleted
                if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
                    Write-Verbose -Message "  $($lkpMailboxType.Count) mailbox(es) typed."
                } else {
                    Write-Host "  $($lkpMailboxType.Count) mailbox(es) typed." -ForegroundColor Green
                }
                break exoMbxRetry
            } catch {
                if (-not $exoMbxRetried -and $_.Exception.Message -match '401|Unauthorized') {
                    $exoMbxRetried = $true
                    Write-Host "  EXO token expired - reconnecting ..." -ForegroundColor Yellow
                    try {
                        Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue
                        if (-not $orgDomain) {
                            $orgDomain = @((Get-MgOrganization).VerifiedDomains) | Where-Object { $_.IsInitial -eq $true } | Select-Object -First 1 -ExpandProperty Name
                        }
                        Connect-ExchangeOnline -AppId $ClientId -CertificateThumbprint $CertificateThumbprint -Organization $orgDomain -ShowBanner:$false
                        continue exoMbxRetry
                    } catch { Write-Log "EXO reconnect failed" -Level ERROR -ErrorRecord $_ }
                }
                Write-Log "Mailbox type retrieval failed" -Level ERROR -ErrorRecord $_
                Write-Warning "  Could not retrieve mailbox types: $($_.Exception.Message)"
                if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Mailbox types (EXO) - $($_.Exception.Message)") }
                break exoMbxRetry
            }
        }
    } else {
        Write-Host "`n[7/12] Mailbox types - skipped (EXO not connected)." -ForegroundColor DarkGray
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Mailbox types & Litigation Hold - skipped") }
    }

    # -- [7b/12] EXO recipient sweep (hybrid on-premises mailbox detection) --
    # Get-EXOMailbox above returns CLOUD mailboxes only, so on a hybrid tenant it is silent
    # about the majority of the estate (69 of 1,057 paying users on the run that surfaced
    # this). Directory sync represents an on-premises mailbox in Exchange Online as a
    # MailUser, which Get-EXORecipient DOES return -- so this second, cheap sweep is what
    # lets the assessment tell "this mailbox is elsewhere" from "we never looked".
    #
    # No new permission: the app already holds View-Only Recipients, and ExoCollection.psm1
    # already calls Get-EXORecipient successfully in live runs. The bulk form is the change.
    # PropertySets Minimum,Archive is deliberate and minimal: Minimum carries
    # RecipientTypeDetails, Archive carries ArchiveStatus/ArchiveGuid -- the cross-premises
    # archive signal that gates the hold suppression downstream (Helpers Get-HoldDisclosure).
    $lkpRecipientType = @{}; $lkpCrossPremisesArchive = @{}; $lkpRecipientArchiveStatus = @{}
    $recipientSweepLoaded = $false
    if ($exoConnected) {
        Write-Host "`n[7b/12] Fetching recipient types (EXO) ..." -ForegroundColor Cyan
        Write-Log "[7b/12] Fetching recipient types (EXO)"
        $script:_FetchRecipientTypes = {
            $allRecipients = @(Get-EXORecipient -ResultSize Unlimited -PropertySets Minimum,Archive -ErrorAction Stop)
            $archiveSeen = 0; $archiveAnySeen = 0
            for ($i = 0; $i -lt $allRecipients.Count; $i++) {
                $rcp = $allRecipients[$i]
                # Get-EXORecipient's Minimum set has no UserPrincipalName; the stable join key
                # to the Graph-sourced user map is ExternalDirectoryObjectId (the Entra object
                # id), resolved through the IdToUpn map SkuInventory already built.
                $rcpId = if ($rcp.ExternalDirectoryObjectId) { $rcp.ExternalDirectoryObjectId.ToString() } else { $null }
                if (-not $rcpId -or -not $idToUpn.ContainsKey($rcpId)) { $allRecipients[$i] = $null; continue }
                $rcpUpnLower = $idToUpn[$rcpId].ToString().Trim().ToLower()
                if ($rcp.RecipientTypeDetails) { $lkpRecipientType[$rcpUpnLower] = $rcp.RecipientTypeDetails.ToString() }
                # Counted for EVERY recipient regardless of mailbox location -- this is the
                # control that tells a real zero from a dead property (see the log line below).
                # ANY non-empty value counts, INCLUDING 'None'. Excluding 'None' is what made
                # the first version of this control useless: Exchange Online reports 'None' for
                # an account with no archive, and the tenant this was built for has zero Active
                # archives, so the count was 0 whether the property populated perfectly or
                # returned nothing at all. The question this answers is "did the property come
                # back", not "is there an archive" -- $archiveSeen above answers the latter.
                if ($rcp.PSObject.Properties['ArchiveStatus'] -and "$($rcp.ArchiveStatus)".Trim()) { $lkpRecipientArchiveStatus[$rcpUpnLower] = "$($rcp.ArchiveStatus)".Trim(); $archiveAnySeen++ }
                # 'Active' is the provisioned state Microsoft documents for a cloud archive on
                # an on-premises primary mailbox. Only recorded when the account has NO cloud
                # mailbox record -- for a normal cloud mailbox the archive is already covered
                # by LkpArchiveStatus and this flag would be redundant noise.
                if ($rcp.ArchiveStatus -and "$($rcp.ArchiveStatus)" -eq 'Active' -and -not $lkpMailboxType.ContainsKey($rcpUpnLower)) {
                    $lkpCrossPremisesArchive[$rcpUpnLower] = $true
                    $archiveSeen++
                }
                $allRecipients[$i] = $null
            }
            $allRecipients = $null; [System.GC]::Collect()
            # INFO, not DEBUG: a 3,000-user tenant will not be run with -VerboseLog, and this
            # line is the evidence that the Archive property set actually populates for a
            # cross-premises MailUser -- doc-verified but not yet live-verified.
            #
            # $archiveAnySeen is the FALSIFIABILITY half, and it is the whole point of logging
            # two numbers instead of one. On its own, "0 cross-premises archive(s)" cannot
            # distinguish "no on-premises mailbox here has a cloud archive" from "the Archive
            # property set silently returned nothing and the detection is dead" -- and those
            # two have opposite consequences for whether the hold suppression is safe. A
            # non-zero $archiveAnySeen proves the property populates; zero across a whole
            # tenant says the signal itself is suspect and the 0 above means nothing.
            #
            # It counts ANY non-empty ArchiveStatus, 'None' included -- see the counter above.
            # The first version excluded 'None' and was therefore incapable of failing on the
            # reference tenant (no Active archives anywhere), which is the one property a
            # control must never lack. Compare it against the mailbox sweep's own coverage:
            # Get-EXOMailbox populated ArchiveStatus for 75 accounts there, so a comparable
            # figure here means the property works and 0 against 75 means it does not.
            Write-Log "[7b/12] Recipient sweep: $($lkpRecipientType.Count) typed, $archiveSeen cross-premises archive(s), $archiveAnySeen recipient(s) reporting any archive state"
        }

        $exoRcptRetried = $false
        :exoRcptRetry while ($true) {
            try {
                & $script:_FetchRecipientTypes
                $recipientSweepLoaded = $true
                if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
                    Write-Verbose -Message "  $($lkpRecipientType.Count) recipient(s) typed."
                } else {
                    Write-Host "  $($lkpRecipientType.Count) recipient(s) typed." -ForegroundColor Green
                }
                break exoRcptRetry
            } catch {
                if (-not $exoRcptRetried -and $_.Exception.Message -match '401|Unauthorized') {
                    $exoRcptRetried = $true
                    Write-Host "  EXO token expired - reconnecting ..." -ForegroundColor Yellow
                    try {
                        Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue
                        if (-not $orgDomain) {
                            $orgDomain = @((Get-MgOrganization).VerifiedDomains) | Where-Object { $_.IsInitial -eq $true } | Select-Object -First 1 -ExpandProperty Name
                        }
                        Connect-ExchangeOnline -AppId $ClientId -CertificateThumbprint $CertificateThumbprint -Organization $orgDomain -ShowBanner:$false
                        continue exoRcptRetry
                    } catch { Write-Log "EXO reconnect failed" -Level ERROR -ErrorRecord $_ }
                }
                # Soft-fail: $recipientSweepLoaded stays $false, so every user classifies as
                # 'Unknown' and NOTHING is suppressed -- the run degrades to pre-sweep
                # behaviour rather than silently reading a failure as "no mailbox exists".
                Write-Log "Recipient type retrieval failed" -Level ERROR -ErrorRecord $_
                Write-Warning "  Could not retrieve recipient types: $($_.Exception.Message)"
                if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Recipient types (EXO) - $($_.Exception.Message)") }
                break exoRcptRetry
            }
        }
    } else {
        Write-Host "`n[7b/12] Recipient types - skipped (EXO not connected)." -ForegroundColor DarkGray
    }

    # -- [7c/12] EXO archive used size --
    $archiveSizeData = Invoke-LoaArchiveSizeCollection -Lookups $Lookups `
        -LkpArchiveStatus $lkpArchiveStatus `
        -LkpRecipientArchiveStatus $lkpRecipientArchiveStatus `
        -LkpCrossPremisesArchive $lkpCrossPremisesArchive `
        -LkpAutoExpandingArchiveKnown $lkpAutoExpandingArchiveKnown `
        -ExoConnected:$exoConnected -SkipArchiveSize:$SkipArchiveSize `
        -MaxArchiveMailboxes $MaxArchiveMailboxes -ClientId $ClientId `
        -CertificateThumbprint $CertificateThumbprint -OrgDomain $orgDomain

    return @{
        SubscribedSkus        = $subscribedSkus
        SkuIdToPartNumber     = $skuIdToPartNumber
        SkuIdToServicePlans   = $skuIdToServicePlans
        KnownSkuSet           = $knownSkuSet
        KnownPlanSet          = $knownPlanSet
        PlanNameToStringId    = $planNameToStringId
        FreeSkuSet            = $freeSkuSet
        UserLicenseMap        = $userLicenseMap
        UserDisabledPlansMap  = $userDisabledPlansMap
        UserLicenseOffTokensMap = $userLicenseOffTokensMap
        LkpUserObj            = $lkpUserObj
        IdToUpn               = $idToUpn
        UpnToId               = $upnToId
        LkpAssignedLicenses   = $lkpAssignedLicenses
        LkpSignIn             = $lkpSignIn
        LkpLicAssignment      = $lkpLicAssignment
        GroupNameCache        = $groupNameCache
        GroupDirectOverlap    = $groupDirectOverlap
        GroupLicenseInventory = $groupLicenseInventory
        SignInDataLoaded      = $signInDataLoaded
        TotalUserCount        = $totalUserCount
        DisabledAccountCount  = $disabledAccountCount
        AllUPNs               = $allUPNs
        HighPrivRoles         = $highPrivRoles
        B2bGuestsCovered      = $b2bGuestsCovered
        LkpSubscription       = $lkpSubscription
        CloudLicensingData    = $cloudLicensingData
        ClAssignmentErrorsLoaded = $clAssignmentErrorsLoaded
        ClAssignmentErrors    = $clAssignmentErrors
        ClWaitingMembers      = $clWaitingMembers
        CloudLicensingLoaded  = $cloudLicensingLoaded
        CloudPcUsageData      = $cloudPcUsageData
        CloudPcUsageLoaded    = $cloudPcUsageLoaded
        LkpCloudPcUsageHours  = $lkpCloudPcUsageHours
        LkpCloudPcUsageUnread = $lkpCloudPcUsageUnread
        LkpCloudPcDaysSinceSignIn = $lkpCloudPcDaysSinceSignIn
        LkpCloudPcNeverSignedIn   = $lkpCloudPcNeverSignedIn
        LkpCloudPcStatus      = $lkpCloudPcStatus
        LkpCloudPcType        = $lkpCloudPcType
        LkpCloudPcCreatedDate = $lkpCloudPcCreatedDate
        LkpCloudPcLastActive  = $lkpCloudPcLastActive
        LkpCloudPcDeviceName  = $lkpCloudPcDeviceName
        LkpMailboxType        = $lkpMailboxType
        MailboxSweepLoaded    = $mailboxSweepLoaded
        LkpRecipientType      = $lkpRecipientType
        RecipientSweepLoaded  = $recipientSweepLoaded
        LkpRecipientArchiveStatus = $lkpRecipientArchiveStatus
        LkpCrossPremisesArchive = $lkpCrossPremisesArchive
        LkpLitigationHold     = $lkpLitigationHold
        LkpMailboxHoldEvidence = $lkpMailboxHoldEvidence
        LkpMailboxPrimarySmtp = $lkpMailboxPrimarySmtp
        LkpSmtpToUpn          = $lkpSmtpToUpn
        LkpArchiveStatus      = $lkpArchiveStatus
        LkpAutoExpandingArchive = $lkpAutoExpandingArchive
        LkpAutoExpandingArchiveKnown = $lkpAutoExpandingArchiveKnown
        LkpArchiveSizeMB      = $archiveSizeData.LkpArchiveSizeMB
        ArchiveSizeLoaded     = $archiveSizeData.ArchiveSizeLoaded
        ArchiveSizeUnreadCount = $archiveSizeData.ArchiveSizeUnreadCount
        LkpForwardingTarget   = $lkpForwardingTarget
        LkpDeliverAndForward  = $lkpDeliverAndForward
    }
}

Export-ModuleMember -Function Get-TenantSkuInventory
