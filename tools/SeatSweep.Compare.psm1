# SeatSweep.Compare.psm1 -- the comparator behind tools/Invoke-SeatSweep.ps1.
#
# Pure functions over two worker runs (the JSON tools/SeatSweep.Worker.ps1 emits, loaded or
# built in memory): Compare-SeatSweepRuns classifies every difference between a baseline tree
# and a candidate tree, Format-SeatSweepMarkdown renders the classification as the summary an
# implementer attaches to a PR. Nothing here changes a tree, a module or a scenario -- that is
# the worker's job -- so the whole classification is unit-testable on hand-built runs
# (tests/SeatSweep.Tests.ps1). Get-SweepFileHash lives
# here so the worker that records a hash and the diff that compares it share one definition
# of a file's identity.
#
# What counts as what:
#   FAIL     a candidate row books more than its AnnualCost (plus the Dynamics 365 cost a Tier-1
#            sign-in route claimed into it: the seat's unassessedClaimed, 0 on every other seat and
#            on a run from before the claim); a Tier-1 GUEST_REVIEW figure that
#            is not the AnnualCost; a scenario that threw on the candidate; a rec added, removed
#            or changed whose owning scenario file did not change between the trees AND runs
#            before every touched scenario, so it cannot be a priorResults cascade (advisory
#            instead when a shared module or data file changed, because then any scenario may
#            legitimately move).
#   REVIEW   a rec that moved in an untouched file running AFTER a touched scenario (a possible
#            cascade through priorResults -- the implementer explains it); a Savings Breakdown
#            that newly over-sums the AnnualCost (the row cap resolves it, but it is a second
#            figure on one licence); a Tier-1 figure below the AnnualCost on a producer other
#            than 125 (a retained add-on is legitimate there); a removal claim newly co-fired
#            beside a booked card, printed in the line form of the same-seat matrix guard's
#            offender list (figures to two decimals, where the guard prints the raw decimal) --
#            the guard's allow-list decides, this only shows the implementer every new pair.
# Money compares within -Tolerance (0.005 EUR by default) so a re-rounded figure is not a move.
#
# PowerShell note, load-bearing throughout: a function or scriptblock RETURN unrolls a
# one-element array into a scalar and an empty one into $null, and a scalar has no .Count under
# strict mode. Every array-returning site below uses the unary comma (`return , $array`), and
# no caller wraps such a call in @() -- that would nest the array instead.

Set-StrictMode -Version Latest

# hasHatch is diffed as well as read: a hatch KEY that appears with an empty value changes what
# the rec is (a claim, exempt from the Tier-1 zero rule) while every other field stays equal.
# claimsUnassessed is the Dynamics 365 cost a Tier-1 sign-in route added to its own figure ('' when the rec claims none, and absent in a run
# from before the claim, which reads the same): a claim that appears, disappears or changes is a change of the rec like any other field.
$script:SweepRecFields = @('tier', 'savings', 'confidence', 'priority', 'flaggedSkus', 'hatch', 'hasHatch', 'claimsUnassessed', 'complianceCost', 'category', 'textHash')
$script:SweepMoneyFields = @('savings', 'complianceCost')
$script:SweepInvariant = [System.Globalization.CultureInfo]::InvariantCulture
# This file, for the threads of Compare-SeatSweepRuns -Parallel, which import it on their own.
$script:SweepModulePath = $PSCommandPath
# Compare-SeatSweepRuns -Parallel Auto takes the threads from this many seats (both runs together) up: below it the
# threads' start-up costs more than they save.
$script:SweepParallelSeats = 10000
# The most groups a run's seats are divided into when -Groups is left at 0 (one thread a group, two runs at once).
$script:SweepMaxGroups = 8

# ---------------------------------------------------------------------------------------------
# Reading a run (hashtable or PSCustomObject alike)
# ---------------------------------------------------------------------------------------------
function Get-SweepProp {
    # Reads a property from a hashtable OR a PSCustomObject (ConvertFrom-Json gives
    # PSCustomObjects, tests build hashtables), $Default when absent.
    param($Object, [string]$Name, $Default = $null)
    if ($null -eq $Object) { return $Default }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $Default
    }
    $p = $Object.PSObject.Properties[$Name]
    if ($null -ne $p) { return $p.Value }
    return $Default
}

function ConvertTo-SweepMap {
    # A string-keyed hashtable from a hashtable or a PSCustomObject (the JSON 'files' map).
    param($Object)
    $map = @{}
    if ($null -eq $Object) { return $map }
    if ($Object -is [System.Collections.IDictionary]) {
        foreach ($k in $Object.Keys) { $map[[string]$k] = $Object[$k] }
        return $map
    }
    foreach ($p in $Object.PSObject.Properties) { $map[[string]$p.Name] = $p.Value }
    return $map
}

function Get-SweepNumber {
    # A [decimal] from whatever the JSON or the fixture carried: $null and '' are 0, strings are
    # parsed with the invariant culture (the worker writes JSON numbers, never localised text).
    param($Value)
    if ($null -eq $Value) { return [decimal]0 }
    if ($Value -is [string]) {
        if ([string]::IsNullOrWhiteSpace($Value)) { return [decimal]0 }
        return [decimal]::Parse($Value, [System.Globalization.NumberStyles]::Any, $script:SweepInvariant)
    }
    return [decimal]$Value
}

function Format-SweepMoney {
    param([decimal]$Value)
    return $Value.ToString('0.00', $script:SweepInvariant)
}

function Get-SweepSortedStrings {
    param([System.Collections.Generic.IEnumerable[string]]$Items)
    $a = @($Items)
    [array]::Sort($a, [StringComparer]::Ordinal)
    return , $a
}

function Get-SweepSeatMap {
    param($Run)
    $map = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    foreach ($s in @(Get-SweepProp $Run 'seats' @())) {
        $id = [string](Get-SweepProp $s 'seat' '')
        if ([string]::IsNullOrWhiteSpace($id)) { continue }
        $map[$id] = $s
    }
    return $map
}

function Get-SweepRecEntries {
    # Recs keyed 'TAG#n' -- the n-th rec carrying that tag on the seat -- so two recs with one
    # tag (110's CA and MDO cards, say) stay distinguishable across runs. Within one tag the
    # ordinal follows a CONTENT signature, not emission order: two identical cards that merely
    # swap places are then the same keys on both sides, while a real change to one of them
    # still lands on exactly one key.
    param($Seat)
    $groups = [ordered]@{}
    $fieldCount = $script:SweepRecFields.Count
    foreach ($r in @(Get-SweepProp $Seat 'recs' @())) {
        # Get-SweepProp's own rules, read in one pass: a dictionary by key, an object by property, '' when the card, the key
        # or its value is absent. This runs for every card of every seat of both runs, where a function call per field (and
        # a ForEach-Object pipeline before it) was most of the comparison's time.
        $vals = [string[]]::new($fieldCount)
        $tag = ''
        if ($null -eq $r) {
            for ($i = 0; $i -lt $fieldCount; $i++) { $vals[$i] = '' }
        } elseif ($r -is [System.Collections.IDictionary]) {
            if ($r.Contains('tag')) { $tag = [string]$r['tag'] }
            for ($i = 0; $i -lt $fieldCount; $i++) { $f = $script:SweepRecFields[$i]; $vals[$i] = if ($r.Contains($f)) { [string]$r[$f] } else { '' } }
        } else {
            $props = $r.PSObject.Properties
            $p = $props['tag']; if ($null -ne $p) { $tag = [string]$p.Value }
            for ($i = 0; $i -lt $fieldCount; $i++) { $p = $props[$script:SweepRecFields[$i]]; $vals[$i] = if ($null -ne $p) { [string]$p.Value } else { '' } }
        }
        if (-not $groups.Contains($tag)) { $groups[$tag] = [System.Collections.Generic.List[object]]::new() }
        $sig = $vals -join '|'
        $groups[$tag].Add([PSCustomObject]@{ sig = $sig; rec = $r })
    }
    $entries = [System.Collections.Generic.List[object]]::new()
    foreach ($tag in $groups.Keys) {
        # One card needs no sort (most tags hold one card on a seat); two or more keep exactly the sort they always had.
        $sorted = if ($groups[$tag].Count -gt 1) { @($groups[$tag] | Sort-Object -Property @{ Expression = 'sig' }, @{ Expression = { 0 } }) } else { @($groups[$tag]) }
        $n = 0
        foreach ($e in $sorted) { $n++; $entries.Add([PSCustomObject]@{ key = "$tag#$n"; tag = $tag; rec = $e.rec; sig = $e.sig }) }
    }
    return , $entries.ToArray()
}

function Get-SweepRunEntries {
    # Get-SweepRecEntries of every seat of a run, in the run's own seat order (index i is seat i). Compare-SeatSweepRuns builds
    # this once per run and hands it to the co-fire pass and the ledger, which each needed every seat's entries: built once
    # instead of twice per seat. Called without it, those two build the entries themselves, as before.
    param($Run)
    $list = [System.Collections.Generic.List[object]]::new()
    foreach ($seat in @(Get-SweepProp $Run 'seats' @())) { $list.Add((Get-SweepRecEntries $seat)) }
    return , $list.ToArray()
}

function Get-SweepRunSignatures {
    # Per seat id, the seat's cards as one string: every entry's key and content signature (Get-SweepRecEntries: the tag, then
    # each compared field's raw text, in a canonical order). Two seats with the same string hold the same cards, field for
    # field, so pairing them could only find exact twins: Get-SweepSeatDiffs skips the pairing there. Any other difference,
    # one character of one field included, takes the full pairing. A seat id that is empty is left out and a repeated one is
    # the last seat that carries it, as in Get-SweepSeatMap.
    param($Run, [object[]]$SeatEntries)
    $map = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
    $seatIndex = -1
    foreach ($seat in @(Get-SweepProp $Run 'seats' @())) {
        $seatIndex++
        $id = [string](Get-SweepProp $seat 'seat' '')
        if ([string]::IsNullOrWhiteSpace($id)) { continue }
        $parts = foreach ($e in $SeatEntries[$seatIndex]) { "$($e.key)$([char]0x1F)$($e.sig)" }
        $map[$id] = @($parts) -join [string][char]0x1E
    }
    return $map
}

function Test-SweepHatch {
    # The guard's admission rule is "the NoActRightsizeSave KEY is present", whatever it holds.
    # The worker records that as hasHatch; a run without the field (an older worker) falls back
    # to a non-empty hatch value.
    param($Rec)
    $has = Get-SweepProp $Rec 'hasHatch' $null
    if ($null -ne $has) { return [bool]$has }
    return (-not [string]::IsNullOrEmpty([string](Get-SweepProp $Rec 'hatch' '')))
}

function Get-SweepRecSnapshot {
    param($Rec)
    $o = [ordered]@{ tag = [string](Get-SweepProp $Rec 'tag' '') }
    foreach ($f in $script:SweepRecFields) {
        $v = Get-SweepProp $Rec $f $null
        if ($f -in $script:SweepMoneyFields) { $o[$f] = Get-SweepNumber $v }
        elseif ($f -in @('tier', 'priority')) { $o[$f] = [int](Get-SweepNumber $v) }
        else { $o[$f] = [string]$v }
    }
    return [PSCustomObject]$o
}

function Get-SweepChangedFields {
    param($A, $B, [decimal]$Tolerance)
    $changed = [System.Collections.Generic.List[string]]::new()
    foreach ($f in $script:SweepRecFields) {
        if ($f -in $script:SweepMoneyFields) {
            if ([math]::Abs($A.$f - $B.$f) -gt $Tolerance) { $changed.Add($f) }
        } elseif ("$($A.$f)" -cne "$($B.$f)") {
            $changed.Add($f)
        }
    }
    return , $changed.ToArray()
}

# ---------------------------------------------------------------------------------------------
# Disabled plans on a tree that predates SkuInventory.psm1's helpers
# ---------------------------------------------------------------------------------------------
# A grid seat names its disabled plans the way Graph reports them -- a Microsoft service plan
# switched off on a held licence -- and the worker turns them into the per-user set the
# scenarios read with the SWEPT tree's own code (SkuInventory.psm1's Get-LoaPlanNameToStringIdMap
# and Get-LoaUserDisabledPlanSet). A tree from before those helpers (v0.9.228 and earlier) built
# the set inline in Get-TenantSkuInventory, so for such a tree the worker runs these two
# functions instead -- that inline code, with its loops over subscribedSkus and the user's
# assignedLicenses taken as parameters -- and records disabledPlanResolver = 'worker-copy' in its
# run. They ARE the old behaviour: never edit them to follow the module. tests/SeatSweep.Tests.ps1
# pins them against the module's helpers.
function Get-SweepLegacyPlanNameToStringIdMap {
    param([string[]]$ServicePlanNames, [Parameter(Mandatory)][System.Collections.IDictionary]$SuiteIncludes)
    $allSuiteIncludeValues = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($vals in $SuiteIncludes.Values) {
        foreach ($v in $vals) { [void]$allSuiteIncludeValues.Add($v) }
    }
    $planNameToStringId = @{}
    foreach ($spName in $ServicePlanNames) {
        if (-not $spName) { continue }
        if ($allSuiteIncludeValues.Contains($spName)) { continue }
        if ($planNameToStringId.ContainsKey($spName)) { continue }
        $spNorm = ($spName -replace '_S_','_' -replace '_','').ToUpperInvariant()
        foreach ($sid in $allSuiteIncludeValues) {
            $sidNorm = ($sid -replace '_S_','_' -replace '_','').ToUpperInvariant()
            if ($spNorm -eq $sidNorm) { $planNameToStringId[$spName] = $sid; break }
        }
    }
    return $planNameToStringId
}

function Get-SweepLegacyDisabledPlanSet {
    param($AssignedLicenses, [Parameter(Mandatory)][hashtable]$SkuIdToServicePlans, [Parameter(Mandatory)][hashtable]$PlanNameToStringId)
    $disabledPlanSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($al in $AssignedLicenses) {
        $skuId = $al['skuId']
        if ($skuId -and $SkuIdToServicePlans.ContainsKey($skuId)) {
            $dp = $al['disabledPlans']
            if ($dp) {
                $spList = $SkuIdToServicePlans[$skuId]
                if ($spList) {
                    foreach ($sp in $spList) {
                        if ($dp -contains $sp.ServicePlanId) {
                            [void]$disabledPlanSet.Add($sp.ServicePlanName)
                            if ($PlanNameToStringId.ContainsKey($sp.ServicePlanName)) {
                                [void]$disabledPlanSet.Add($PlanNameToStringId[$sp.ServicePlanName])
                            }
                        }
                    }
                }
            }
        }
    }
    return , $disabledPlanSet
}

# ---------------------------------------------------------------------------------------------
# Touched files
# ---------------------------------------------------------------------------------------------
function Get-SweepFileHash {
    # SHA-256 of a file's CONTENT -- every CR LF folded to LF before digesting -- as lower-case
    # hex. The worker records one per scenario, module and catalogue file and Get-SweepFileDiff
    # decides "touched" by comparing them, so a copy that differs in line endings alone (an
    # editor, a Python write, an archive extracted without conversion, beside a git checkout
    # that writes CRLF) must hash the same: a raw-byte hash reported every module modified and
    # turned the outside-touched FAIL into an advisory. ISO-8859-1 decodes each byte to exactly
    # one char and encodes it back unchanged, so the fold touches nothing but the CR of a CR LF
    # pair -- a BOM, a lone CR and every non-ASCII byte still count as content, and the digest
    # of an LF-only file is its plain SHA-256. GetEncoding(28591), not the Latin1 property: the
    # property arrived with .NET 5 (PowerShell 7.1), after the 7.0 the sweep declared when this was
    # written, and the code page is built into every runtime without a provider.
    param([Parameter(Mandatory)][string]$Path)
    $latin1 = [System.Text.Encoding]::GetEncoding(28591)
    $folded = $latin1.GetBytes($latin1.GetString([System.IO.File]::ReadAllBytes($Path)).Replace("`r`n", "`n"))
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $digest = $sha.ComputeHash($folded) } finally { $sha.Dispose() }
    return ([System.BitConverter]::ToString($digest).Replace('-', '')).ToLowerInvariant()
}

function Get-SweepFileDiff {
    # Names under one prefix ('scenarios/', 'modules/' or '' for the root data files) that were
    # added, removed or modified between the two hash maps.
    param([hashtable]$BaseFiles, [hashtable]$CandFiles, [string]$Prefix, [string[]]$ExcludePrefixes = @())
    $norm = {
        param([hashtable]$m)
        $o = @{}
        foreach ($k in $m.Keys) {
            $kk = [string]$k -replace '\\', '/'
            $skip = $false
            foreach ($ex in $ExcludePrefixes) { if ($kk.StartsWith($ex, [StringComparison]::OrdinalIgnoreCase)) { $skip = $true } }
            if ($skip) { continue }
            if ($Prefix -eq '' -or $kk.StartsWith($Prefix, [StringComparison]::OrdinalIgnoreCase)) { $o[$kk] = [string]$m[$k] }
        }
        return $o
    }
    $b = & $norm $BaseFiles
    $c = & $norm $CandFiles
    $added = [System.Collections.Generic.List[string]]::new()
    $removed = [System.Collections.Generic.List[string]]::new()
    $modified = [System.Collections.Generic.List[string]]::new()
    foreach ($n in $c.Keys) { if (-not $b.ContainsKey($n)) { $added.Add($n.Substring($Prefix.Length)) } elseif ($b[$n] -cne $c[$n]) { $modified.Add($n.Substring($Prefix.Length)) } }
    foreach ($n in $b.Keys) { if (-not $c.ContainsKey($n)) { $removed.Add($n.Substring($Prefix.Length)) } }
    return [ordered]@{ added = (Get-SweepSortedStrings $added); removed = (Get-SweepSortedStrings $removed); modified = (Get-SweepSortedStrings $modified) }
}

function Get-SweepTouched {
    param($Baseline, $Candidate)
    $bFiles = ConvertTo-SweepMap (Get-SweepProp $Baseline 'files' @{})
    $cFiles = ConvertTo-SweepMap (Get-SweepProp $Candidate 'files' @{})
    $scenarios = Get-SweepFileDiff -BaseFiles $bFiles -CandFiles $cFiles -Prefix 'scenarios/'
    $modules = Get-SweepFileDiff -BaseFiles $bFiles -CandFiles $cFiles -Prefix 'modules/'
    $data = Get-SweepFileDiff -BaseFiles $bFiles -CandFiles $cFiles -Prefix '' -ExcludePrefixes @('scenarios/', 'modules/')
    $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($n in @($scenarios.added) + @($scenarios.removed) + @($scenarios.modified)) { [void]$set.Add($n) }
    $sharedNames = @(@($modules.added) + @($modules.modified) + @($modules.removed) + @($data.added) + @($data.modified) + @($data.removed))
    return @{
        scenarios = $scenarios; modules = $modules; data = $data
        scenarioSet = $set; sharedNames = $sharedNames; sharedCodeChanged = ($sharedNames.Count -gt 0)
    }
}

# ---------------------------------------------------------------------------------------------
# Per-seat classification
# ---------------------------------------------------------------------------------------------
function New-SweepMove {
    param($Seat, [string]$Id, [decimal]$Baseline, [decimal]$Candidate)
    return [PSCustomObject][ordered]@{
        seat = $Id; family = [string](Get-SweepProp $Seat 'family' ''); pstn = (Get-SweepProp $Seat 'pstn' $null)
        shape = [string](Get-SweepProp $Seat 'shape' ''); stack = [string](Get-SweepProp $Seat 'stack' '')
        annual = (Get-SweepNumber (Get-SweepProp $Seat 'annual' 0))
        baseline = $Baseline; candidate = $Candidate; delta = ($Candidate - $Baseline)
    }
}

function Get-SweepRecPairing {
    # Pairs the baseline's and the candidate's recs of one seat, tag by tag, each baseline card
    # with the candidate card that differs from it in the FEWEST fields (an exact twin first).
    # A card whose one changed field would have moved it past its sibling in any sort order is
    # still paired with itself, so one change stays one change; the leftovers are added/removed.
    param($BaselineSeat, $CandidateSeat, [decimal]$Tolerance)
    $group = {
        param($seat)
        $g = [ordered]@{}
        foreach ($r in @(Get-SweepProp $seat 'recs' @())) {
            $t = [string](Get-SweepProp $r 'tag' '')
            if (-not $g.Contains($t)) { $g[$t] = [System.Collections.Generic.List[object]]::new() }
            $g[$t].Add((Get-SweepRecSnapshot $r))
        }
        return $g
    }
    $bG = & $group $BaselineSeat
    $cG = & $group $CandidateSeat
    $tags = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($t in $bG.Keys) { [void]$tags.Add($t) }
    foreach ($t in $cG.Keys) { [void]$tags.Add($t) }
    $changed = [System.Collections.Generic.List[object]]::new()
    $added = [System.Collections.Generic.List[object]]::new()
    $removed = [System.Collections.Generic.List[object]]::new()
    foreach ($tag in (Get-SweepSortedStrings $tags)) {
        $B = [System.Collections.Generic.List[object]]::new(); if ($bG.Contains($tag)) { $B.AddRange($bG[$tag]) }
        $C = [System.Collections.Generic.List[object]]::new(); if ($cG.Contains($tag)) { $C.AddRange($cG[$tag]) }
        $n = 0
        while ($B.Count -gt 0 -and $C.Count -gt 0) {
            $bestI = -1; $bestJ = -1; $bestFields = $null
            for ($i = 0; $i -lt $B.Count; $i++) {
                for ($j = 0; $j -lt $C.Count; $j++) {
                    $f = Get-SweepChangedFields -A $B[$i] -B $C[$j] -Tolerance $Tolerance
                    if ($null -eq $bestFields -or $f.Count -lt $bestFields.Count) { $bestI = $i; $bestJ = $j; $bestFields = $f }
                    if ($bestFields.Count -eq 0) { break }
                }
                # An exact twin cannot be beaten: stop searching for this baseline card.
                if ($null -ne $bestFields -and $bestFields.Count -eq 0) { break }
            }
            $n++
            if ($bestFields.Count -gt 0) { $changed.Add([PSCustomObject]@{ key = "$tag#$n"; tag = $tag; fields = $bestFields; baseline = $B[$bestI]; candidate = $C[$bestJ] }) }
            $B.RemoveAt($bestI); $C.RemoveAt($bestJ)
        }
        foreach ($s in $B) { $n++; $removed.Add([PSCustomObject]@{ key = "$tag#$n"; tag = $tag; baseline = $s }) }
        foreach ($s in $C) { $n++; $added.Add([PSCustomObject]@{ key = "$tag#$n"; tag = $tag; candidate = $s }) }
    }
    return @{ changed = $changed.ToArray(); added = $added.ToArray(); removed = $removed.ToArray() }
}

# The six totals Get-SweepSeatDiffs adds up over the seats, and the twelve lists it fills: what the parts of a split are merged by.
$script:SweepDiffTotals = @('baselineTotal', 'candidateTotal', 'compBaselineTotal', 'compCandidateTotal', 'annualBaselineTotal', 'annualCandidateTotal')
$script:SweepDiffLists = @('higher', 'lower', 'compHigher', 'compLower', 'annualChanged', 'tierChanged', 'primaryChanged', 'breakdownChanged', 'allTagsChanged', 'recAdded', 'recRemoved', 'recChanged')

function Get-SweepSeatDiffs {
    # Every per-seat difference over the common seats: row moves (savings and compliance), the
    # AnnualCost, tier / primary / breakdown / All Tags changes, and recs added / removed / changed.
    # -BaselineSignatures / -CandidateSignatures: Get-SweepRunSignatures of the two runs, if the caller built them; a seat whose
    # two signatures are equal holds the same cards on both sides and skips the card pairing (it could find no difference).
    # -Addends: also every seat's six figures, in the order they were added (d.addends). The totals of several parts are NOT the
    # sum of the parts' totals: a [decimal] sum rounds once it passes 28 digits, so it depends on the order of the additions,
    # and only adding the figures themselves in seat order gives the total one pass over all seats gives.
    param($BaselineMap, $CandidateMap, [string[]]$Common, [decimal]$Tolerance, $BaselineSignatures = $null, $CandidateSignatures = $null, [switch]$Addends)
    $d = @{}
    $add = $null
    if ($Addends) {
        $add = @{}
        foreach ($n in $script:SweepDiffTotals) { $add[$n] = [System.Collections.Generic.List[decimal]]::new() }
        $d.addends = $add
    }
    foreach ($n in $script:SweepDiffLists) {
        $d[$n] = [System.Collections.Generic.List[object]]::new()
    }
    $d.seatsDiffering = 0
    $d.baselineTotal = [decimal]0; $d.candidateTotal = [decimal]0; $d.compBaselineTotal = [decimal]0; $d.compCandidateTotal = [decimal]0
    $d.annualBaselineTotal = [decimal]0; $d.annualCandidateTotal = [decimal]0
    $stringChange = {
        param([string]$name, [string]$field, $b, $c, [string]$id)
        $bv = [string](Get-SweepProp $b $field ''); $cv = [string](Get-SweepProp $c $field '')
        if ($bv -cne $cv) { $d[$name].Add([PSCustomObject]@{ seat = $id; baseline = $bv; candidate = $cv }); return $true }
        return $false
    }
    foreach ($id in $Common) {
        $b = $BaselineMap[$id]; $c = $CandidateMap[$id]
        $differs = $false
        $bRow = Get-SweepNumber (Get-SweepProp $b 'rowSav' 0); $cRow = Get-SweepNumber (Get-SweepProp $c 'rowSav' 0)
        $d.baselineTotal += $bRow; $d.candidateTotal += $cRow
        if ($null -ne $add) { $add.baselineTotal.Add($bRow); $add.candidateTotal.Add($cRow) }
        if (($cRow - $bRow) -gt $Tolerance) { $d.higher.Add((New-SweepMove -Seat $c -Id $id -Baseline $bRow -Candidate $cRow)); $differs = $true }
        elseif (($bRow - $cRow) -gt $Tolerance) { $d.lower.Add((New-SweepMove -Seat $c -Id $id -Baseline $bRow -Candidate $cRow)); $differs = $true }
        $bComp = Get-SweepNumber (Get-SweepProp $b 'rowComp' 0); $cComp = Get-SweepNumber (Get-SweepProp $c 'rowComp' 0)
        $d.compBaselineTotal += $bComp; $d.compCandidateTotal += $cComp
        if ($null -ne $add) { $add.compBaselineTotal.Add($bComp); $add.compCandidateTotal.Add($cComp) }
        if (($cComp - $bComp) -gt $Tolerance) { $d.compHigher.Add((New-SweepMove -Seat $c -Id $id -Baseline $bComp -Candidate $cComp)); $differs = $true }
        elseif (($bComp - $cComp) -gt $Tolerance) { $d.compLower.Add((New-SweepMove -Seat $c -Id $id -Baseline $bComp -Candidate $cComp)); $differs = $true }
        # The AnnualCost is a figure of its own (a price change moves it on a seat where nothing
        # books), so it is diffed even though no verdict rests on it.
        $bAnn = Get-SweepNumber (Get-SweepProp $b 'annual' 0); $cAnn = Get-SweepNumber (Get-SweepProp $c 'annual' 0)
        $d.annualBaselineTotal += $bAnn; $d.annualCandidateTotal += $cAnn
        if ($null -ne $add) { $add.annualBaselineTotal.Add($bAnn); $add.annualCandidateTotal.Add($cAnn) }
        if ([math]::Abs($cAnn - $bAnn) -gt $Tolerance) { $d.annualChanged.Add((New-SweepMove -Seat $c -Id $id -Baseline $bAnn -Candidate $cAnn)); $differs = $true }
        if (& $stringChange 'tierChanged' 'tier' $b $c $id) { $differs = $true }
        if (& $stringChange 'primaryChanged' 'primary' $b $c $id) { $differs = $true }
        if (& $stringChange 'breakdownChanged' 'breakdown' $b $c $id) { $differs = $true }
        if (& $stringChange 'allTagsChanged' 'allTags' $b $c $id) { $differs = $true }

        $sameCards = $null -ne $BaselineSignatures -and $null -ne $CandidateSignatures -and
            $BaselineSignatures.ContainsKey($id) -and $CandidateSignatures.ContainsKey($id) -and ($BaselineSignatures[$id] -ceq $CandidateSignatures[$id])
        # Not a continue: the rest of the loop (the seat counted as differing on a row move) runs either way.
        $pairs = if ($sameCards) { @{ changed = @(); added = @(); removed = @() } } else { Get-SweepRecPairing -BaselineSeat $b -CandidateSeat $c -Tolerance $Tolerance }
        foreach ($p in $pairs.added) { $d.recAdded.Add([PSCustomObject]@{ seat = $id; key = $p.key; tag = $p.tag; candidate = $p.candidate }); $differs = $true }
        foreach ($p in $pairs.changed) { $d.recChanged.Add([PSCustomObject]@{ seat = $id; key = $p.key; tag = $p.tag; fields = $p.fields; baseline = $p.baseline; candidate = $p.candidate }); $differs = $true }
        foreach ($p in $pairs.removed) { $d.recRemoved.Add([PSCustomObject]@{ seat = $id; key = $p.key; tag = $p.tag; baseline = $p.baseline }); $differs = $true }
        if ($differs) { $d.seatsDiffering++ }
    }
    return $d
}

function Get-SweepClasses {
    # (shape, stack, from, to) classes of a move list, largest euro impact (|delta| x seats)
    # first, then the larger class, then stack and shape for a stable order.
    param([object[]]$Moves)
    $groups = @{}
    foreach ($m in $Moves) {
        $k = '{0}|{1}|{2}|{3}' -f $m.shape, $m.stack, (Format-SweepMoney $m.baseline), (Format-SweepMoney $m.candidate)
        if (-not $groups.ContainsKey($k)) {
            $groups[$k] = [ordered]@{ shape = $m.shape; stack = $m.stack; baseline = [math]::Round([decimal]$m.baseline, 2); candidate = [math]::Round([decimal]$m.candidate, 2); delta = [math]::Round([decimal]$m.candidate - [decimal]$m.baseline, 2); count = 0 }
        }
        $groups[$k].count++
    }
    $list = @($groups.Values | ForEach-Object { [PSCustomObject]$_ } | Sort-Object -Property @{ Expression = { [math]::Abs([decimal]$_.delta) * $_.count }; Descending = $true }, @{ Expression = 'count'; Descending = $true }, 'stack', 'shape')
    return , $list
}

# ---------------------------------------------------------------------------------------------
# Recs by tag, with ownership
# ---------------------------------------------------------------------------------------------
function Get-SweepTagOwners {
    # Tag -> the scenario file(s) that can emit it, from the worker's per-file 'emits' scan
    # (candidate first, baseline as the fallback for a file the candidate no longer has).
    param($Baseline, $Candidate)
    $owners = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.HashSet[string]]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($run in @($Candidate, $Baseline)) {
        foreach ($s in @(Get-SweepProp $run 'scenarios' @())) {
            $file = [string](Get-SweepProp $s 'file' '')
            if ([string]::IsNullOrWhiteSpace($file)) { continue }
            $tags = [System.Collections.Generic.List[string]]::new()
            $top = [string](Get-SweepProp $s 'tag' '')
            if ($top) { $tags.Add($top) }
            foreach ($e in @(Get-SweepProp $s 'emits' @())) { if ($e) { $tags.Add([string]$e) } }
            foreach ($t in $tags) {
                if (-not $owners.ContainsKey($t)) { $owners[$t] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
                [void]$owners[$t].Add($file)
            }
        }
    }
    return $owners
}

function Get-SweepFilePriorities {
    # Scenario file -> its definition Priority (candidate first, baseline for a removed file).
    # Invoke-Scenarios runs in this order and hands priorResults FORWARD only, which is what
    # decides whether a change in an untouched file can be downstream of a touched one.
    param($Baseline, $Candidate)
    $map = [System.Collections.Generic.Dictionary[string, int]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($run in @($Candidate, $Baseline)) {
        foreach ($s in @(Get-SweepProp $run 'scenarios' @())) {
            $file = [string](Get-SweepProp $s 'file' '')
            if ([string]::IsNullOrWhiteSpace($file) -or $map.ContainsKey($file)) { continue }
            $map[$file] = [int](Get-SweepNumber (Get-SweepProp $s 'priority' 0))
        }
    }
    return $map
}

function Get-SweepByTag {
    param($SeatDiffs, $Baseline, $Candidate, [System.Collections.Generic.HashSet[string]]$TouchedScenarios)
    $owners = Get-SweepTagOwners -Baseline $Baseline -Candidate $Candidate
    $priorities = Get-SweepFilePriorities -Baseline $Baseline -Candidate $Candidate
    # The touched files that run EARLIER than a given owner can feed it through priorResults.
    $touchedWithPriority = @($TouchedScenarios | Where-Object { $priorities.ContainsKey($_) } | ForEach-Object { [PSCustomObject]@{ file = $_; priority = $priorities[$_] } })
    $byTag = @{}
    $bump = {
        param([string]$tag, [string]$kind, [string[]]$fields)
        if (-not $byTag.ContainsKey($tag)) {
            $byTag[$tag] = @{ added = 0; removed = 0; changed = 0; fieldsChanged = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal) }
        }
        $byTag[$tag][$kind]++
        foreach ($f in $fields) { [void]$byTag[$tag].fieldsChanged.Add($f) }
    }
    foreach ($r in $SeatDiffs.recAdded) { & $bump $r.tag 'added' @() }
    foreach ($r in $SeatDiffs.recRemoved) { & $bump $r.tag 'removed' @() }
    foreach ($r in $SeatDiffs.recChanged) { & $bump $r.tag 'changed' $r.fields }
    $list = [System.Collections.Generic.List[object]]::new()
    foreach ($tag in ($byTag.Keys | Sort-Object)) {
        $e = $byTag[$tag]
        $own = @()
        if ($owners.ContainsKey($tag)) { $own = Get-SweepSortedStrings $owners[$tag] }
        $isTouched = $false
        foreach ($o in $own) { if ($TouchedScenarios.Contains($o)) { $isTouched = $true } }
        # downstreamOf: every touched file that runs before at least one owner of this tag. An
        # owner with no known priority proves nothing, so it contributes no downstream source.
        $downstream = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        if (-not $isTouched) {
            foreach ($o in $own) {
                if (-not $priorities.ContainsKey($o)) { continue }
                foreach ($t in $touchedWithPriority) { if ($t.priority -lt $priorities[$o]) { [void]$downstream.Add($t.file) } }
            }
        }
        $list.Add([PSCustomObject]@{
            tag = $tag; added = $e.added; removed = $e.removed; changed = $e.changed
            fieldsChanged = (Get-SweepSortedStrings $e.fieldsChanged); owners = $own; touched = $isTouched
            downstreamOf = (Get-SweepSortedStrings $downstream)
        })
    }
    return , $list.ToArray()
}

# ---------------------------------------------------------------------------------------------
# Invariants, co-fire pairs, verdict
# ---------------------------------------------------------------------------------------------
function Get-SweepInvariantCensus {
    # One run's violations: rows above the AnnualCost, breakdowns over-summing it, Tier-1
    # GUEST_REVIEW figures that are not it, Tier-1 figures below it (a census) and Tier-1 zeros
    # without the hatch on a seat that costs something. "Above the AnnualCost" means above the
    # ceiling OutputWriter's cap uses: the AnnualCost plus the Dynamics 365 cost a Tier-1 sign-in
    # route claimed into the figure (the seat's unassessedClaimed; 0 when nothing was claimed and
    # in a run from before the claim, whose seats carry no such field).
    # -Keys: the seat ids to read, in the order given, in place of every id of the map in sorted order. A group of a split
    # passes its own seats; Merge-SweepRunSlices then puts the groups' entries in the sorted order this function gives alone.
    param($SeatMap, [decimal]$Tolerance, [string[]]$Keys = $null)
    $rows = [System.Collections.Generic.List[object]]::new()
    $breakdown = [System.Collections.Generic.List[object]]::new()
    $guest = [System.Collections.Generic.List[object]]::new()
    $tier1Below = [System.Collections.Generic.List[object]]::new()
    $tier1Zero = [System.Collections.Generic.List[object]]::new()
    foreach ($id in $(if ($null -ne $Keys) { $Keys } else { $SeatMap.Keys | Sort-Object })) {
        $s = $SeatMap[$id]
        $annual = Get-SweepNumber (Get-SweepProp $s 'annual' 0)
        $row = Get-SweepNumber (Get-SweepProp $s 'rowSav' 0)
        $claimed = Get-SweepNumber (Get-SweepProp -Object $s -Name 'unassessedClaimed' -Default 0)
        $ceiling = $annual + $claimed
        if ($row -gt ($ceiling + $Tolerance)) { $rows.Add([PSCustomObject]@{ seat = $id; rowSav = $row; annual = $annual; claimed = $claimed }) }
        # The seat carries 125's GUEST_ROOM_REVIEW card: a guest-typed room, or a guest that holds a Teams Rooms licence the audit could not place (owner rulings 2026-11-21 and 2026-11-22).
        # Only the second kind can also carry a guest card, which is assessed without that licence (see the Tier-1 guest check below).
        $roomReviewSeat = $false
        foreach ($rr in @(Get-SweepProp $s 'recs' @())) { if ([string](Get-SweepProp $rr 'tag' '') -ceq 'GUEST_ROOM_REVIEW') { $roomReviewSeat = $true } }
        $sum = [decimal]0
        foreach ($r in @(Get-SweepProp $s 'recs' @())) {
            $sav = Get-SweepNumber (Get-SweepProp $r 'savings' 0)
            if ($sav -gt 0) { $sum += $sav }
            $tag = [string](Get-SweepProp $r 'tag' '')
            $tier = [int](Get-SweepNumber (Get-SweepProp $r 'tier' 0))
            if ($tier -ne 1) { continue }
            if ($sav -le 0) {
                # Build-UserRow re-inflates a Tier-1 rec with Savings 0 to the FULL AnnualCost
                # unless the NoActRightsizeSave hatch is stamped -- so "just zeroing" a Tier-1
                # figure leaves the row at the cost and slips past every other check here. Only a
                # seat that costs something is censused: on one whose AnnualCost is within the
                # tolerance of 0 there is nothing to re-inflate (the disabled shared mailbox that
                # holds only unpriced licences is the case that showed it).
                if ($annual -gt $Tolerance -and -not (Test-SweepHatch $r)) { $tier1Zero.Add([PSCustomObject]@{ seat = $id; tag = $tag; annual = $annual; key = "$id|$tag" }) }
                continue
            }
            if ($tag -ceq 'GUEST_REVIEW') {
                # Structural for 125: every leg is a subset of its whole-view twin, so a Tier-1
                # guest figure IS the AnnualCost. A miss here is a FAIL. ONE exception, by owner
                # ruling 2026-11-22: on a seat that also carries the GUEST_ROOM_REVIEW card the guest
                # card is assessed without the Teams Rooms licences that card names, so its Tier-1
                # figure is the AnnualCost less the price of those licences -- at or below the AnnualCost, never above it.
                $gap = $sav - $annual
                if ($gap -gt $Tolerance -or ($gap -lt (-1 * $Tolerance) -and -not $roomReviewSeat)) { $guest.Add([PSCustomObject]@{ seat = $id; savings = $sav; annual = $annual }) }
            } elseif ($sav -lt ($annual - $Tolerance)) {
                # Other whole-stack producers may legitimately keep an add-on (030/040 retained
                # arms), so a Tier-1 figure below the cost is a census for review, not a FAIL.
                $tier1Below.Add([PSCustomObject]@{ seat = $id; tag = $tag; savings = $sav; annual = $annual; key = "$id|$tag" })
            }
        }
        if ($sum -gt ($ceiling + $Tolerance)) { $breakdown.Add([PSCustomObject]@{ seat = $id; breakdownSum = $sum; annual = $annual; claimed = $claimed }) }
    }
    return @{ rowsAbove = $rows.ToArray(); breakdownAbove = $breakdown.ToArray(); tier1Guest = $guest.ToArray(); tier1Below = $tier1Below.ToArray(); tier1Zero = $tier1Zero.ToArray() }
}

function Get-SweepNewOnCandidate {
    # Entries carrying a 'key' are matched on it (seat + tag); the rest on the seat alone. The
    # match is by COUNT: a second card of the same key on a seat that already had one is new.
    param([object[]]$Base, [object[]]$Cand)
    $keyOf = { param($x) $k = Get-SweepProp $x 'key' $null; if ($null -ne $k) { return [string]$k }; return [string]$x.seat }
    $counts = @{}
    foreach ($x in $Base) { $k = & $keyOf $x; if (-not $counts.ContainsKey($k)) { $counts[$k] = 0 }; $counts[$k]++ }
    $new = [System.Collections.Generic.List[object]]::new()
    foreach ($x in $Cand) {
        $k = & $keyOf $x
        if ($counts.ContainsKey($k) -and $counts[$k] -gt 0) { $counts[$k]--; continue }
        $new.Add($x)
    }
    return , $new.ToArray()
}

function Get-SweepCofire {
    # Every (removal claim -> booked card) pair on every seat of one run, in the matrix guard's
    # line format: '<seat>: A -> B (<A savings> beside <B savings> P<B priority>)'. A claim is a
    # removal-tag rec with Savings > 0 OR the right-size hatch stamped (the guard's own
    # admission rule); the money side is every other rec with Savings > 0. Keyed by seat + pair
    # so a pair that merely changed its figures is not "new". -SeatEntries: Get-SweepRunEntries of this run, if the caller
    # built it (named apart from the loop's $entries: PowerShell variable names ignore case).
    # -Seats with -From / -To: the run's seats as an array and the range of them to read (a group of a split), in place of -Run.
    param($Run, [string[]]$RemovalTags, [object[]]$SeatEntries = $null, [object[]]$Seats = $null, [int]$From = 0, [int]$To = -1)
    $removal = [System.Collections.Generic.HashSet[string]]::new([string[]]$RemovalTags, [StringComparer]::OrdinalIgnoreCase)
    $byPair = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
    if ($null -eq $Seats) { $Seats = @(Get-SweepProp $Run 'seats' @()); $From = 0; $To = $Seats.Count - 1 }
    for ($seatIndex = $From; $seatIndex -le $To; $seatIndex++) {
        $seat = $Seats[$seatIndex]
        $id = [string](Get-SweepProp $seat 'seat' '')
        $entries = if ($null -ne $SeatEntries) { $SeatEntries[$seatIndex] } else { Get-SweepRecEntries $seat }
        # Loops, not Where-Object pipelines: the same conditions, evaluated in the same order.
        $claims = [System.Collections.Generic.List[object]]::new()
        foreach ($e in $entries) {
            if ($removal.Contains($e.tag) -and ((Get-SweepNumber (Get-SweepProp $e.rec 'savings' 0)) -gt 0 -or (Test-SweepHatch $e.rec))) { $claims.Add($e) }
        }
        if ($claims.Count -eq 0) { continue }
        $money = [System.Collections.Generic.List[object]]::new()
        foreach ($e in $entries) { if ((Get-SweepNumber (Get-SweepProp $e.rec 'savings' 0)) -gt 0) { $money.Add($e) } }
        foreach ($a in $claims) {
            foreach ($b in $money) {
                if ($a.key -ceq $b.key) { continue }
                $key = "$($a.tag) -> $($b.tag)"
                $aSav = Get-SweepNumber (Get-SweepProp $a.rec 'savings' 0)
                $bSav = Get-SweepNumber (Get-SweepProp $b.rec 'savings' 0)
                $bPri = [int](Get-SweepNumber (Get-SweepProp $b.rec 'priority' 0))
                $pairId = "$id|$key"
                if (-not $byPair.ContainsKey($pairId)) {
                    $byPair[$pairId] = '{0}: {1} ({2} beside {3} P{4})' -f $id, $key, (Format-SweepMoney $aSav), (Format-SweepMoney $bSav), $bPri
                }
            }
        }
    }
    return $byPair
}

function Get-SweepCofireDiff {
    # -BaselinePairs / -CandidatePairs: Get-SweepCofire of the two runs, if the caller already has them (Get-SweepRunSide).
    param($Baseline, $Candidate, [string[]]$RemovalTags, [object[]]$BaselineEntries = $null, [object[]]$CandidateEntries = $null,
        $BaselinePairs = $null, $CandidatePairs = $null)
    $bPairs = if ($null -ne $BaselinePairs) { $BaselinePairs } else { Get-SweepCofire -Run $Baseline -RemovalTags $RemovalTags -SeatEntries $BaselineEntries }
    $cPairs = if ($null -ne $CandidatePairs) { $CandidatePairs } else { Get-SweepCofire -Run $Candidate -RemovalTags $RemovalTags -SeatEntries $CandidateEntries }
    $newPairs = [System.Collections.Generic.List[string]]::new()
    $removedPairs = [System.Collections.Generic.List[string]]::new()
    foreach ($k in $cPairs.Keys) { if (-not $bPairs.ContainsKey($k)) { $newPairs.Add($cPairs[$k]) } }
    foreach ($k in $bPairs.Keys) { if (-not $cPairs.ContainsKey($k)) { $removedPairs.Add($bPairs[$k]) } }
    $newSorted = Get-SweepSortedStrings $newPairs
    $keyCounts = @{}
    foreach ($line in $newSorted) {
        $m = [regex]::Match($line, ': ([A-Z0-9_]+ -> [A-Z0-9_]+) \(')
        $key = if ($m.Success) { $m.Groups[1].Value } else { '?' }
        if (-not $keyCounts.ContainsKey($key)) { $keyCounts[$key] = 0 }
        $keyCounts[$key]++
    }
    $newPairKeys = @($keyCounts.Keys | Sort-Object -Property @{ Expression = { $keyCounts[$_] }; Descending = $true }, @{ Expression = { $_ } } | ForEach-Object { [PSCustomObject]@{ key = $_; count = $keyCounts[$_] } })
    return [PSCustomObject][ordered]@{
        baselinePairs = $bPairs.Count; candidatePairs = $cPairs.Count
        newPairs = $newSorted; removedPairs = (Get-SweepSortedStrings $removedPairs)
        newPairKeys = $newPairKeys
    }
}

# ---------------------------------------------------------------------------------------------
# The licence ledger (report only: it never changes the verdict)
# ---------------------------------------------------------------------------------------------
# Which licence does each booked euro come from, and does it add up? The row's figure follows OutputWriter's own rule:
# a row with a Tier 1 card (any figure, 0 included) books its Tier 1 figure alone, so no two cards can claim one licence
# there and the row is out of scope; otherwise every booked Tier 2 card (Savings > 0) adds up. A Tier 2 card names the licences it
# acts on in FlaggedSkus. Cards that name a common licence form one group (transitively), and per group:
#   * over-claim -- the group books more than the licences it names cost on this seat (the seat's skuAnnual, the same
#     catalogue the cards read): money is counted that the licences cannot free;
#   * shared     -- two or more cards in the group, within the price: correct by design where a card books only what it
#     adds over the other (105's increment beside 085, 135 netting an earlier card), a defect where two alternatives
#     each book a part of one licence; listed for review, not judged;
#   * unheld     -- a card names a licence the seat does not hold.
# A booked Tier 2 card without FlaggedSkus cannot be attributed: its money is counted as unattributed, so the report
# says how much of the booked money the ledger sees. A run from before the worker recorded skuAnnual has no prices: the
# amount checks are skipped there and the shared groups are still listed.
function Get-SweepLedger {
    # -SeatEntries: Get-SweepRunEntries of this run, if the caller built it (as in Get-SweepCofire).
    # -Seats with -From / -To: the run's seats as an array and the range of them to read (a group of a split), in place of -Run.
    # -Part: the range's lists, counts and every booked figure in the order it was added, for Merge-SweepLedgerParts, in place
    # of the ledger itself (the money totals of several parts are not the sum of the parts' totals: see Get-SweepSeatDiffs).
    param($Run, [decimal]$Tolerance = 0.005, [object[]]$SeatEntries = $null, [object[]]$Seats = $null, [int]$From = 0, [int]$To = -1, [switch]$Part)
    $over = [System.Collections.Generic.List[object]]::new()
    $shared = [System.Collections.Generic.List[object]]::new()
    $unheld = [System.Collections.Generic.List[object]]::new()
    [decimal]$booked = 0; [decimal]$attributed = 0; [decimal]$unattributed = 0
    $checked = 0; $exempt = 0; $priced = 0
    $bookedAdd = $null; $attributedAdd = $null; $unattributedAdd = $null
    if ($Part) {
        $bookedAdd = [System.Collections.Generic.List[decimal]]::new(); $attributedAdd = [System.Collections.Generic.List[decimal]]::new()
        $unattributedAdd = [System.Collections.Generic.List[decimal]]::new()
    }
    if ($null -eq $Seats) { $Seats = @(Get-SweepProp $Run 'seats' @()); $From = 0; $To = $Seats.Count - 1 }
    for ($seatIndex = $From; $seatIndex -le $To; $seatIndex++) {
        $seat = $Seats[$seatIndex]
        $id = [string](Get-SweepProp $seat 'seat' '')
        $all = if ($null -ne $SeatEntries) { $SeatEntries[$seatIndex] } else { Get-SweepRecEntries $seat }
        # Any Tier 1 card, whatever its figure, puts the row out of scope: Build-UserRow overrides the Tier 2 sum whenever one
        # fires (a Savings of 0 falls back to the AnnualCost, the NoActRightsizeSave hatch forces its exact figure, 0 included),
        # so the Tier 2 cards on that row never reach its total. Checked on every card, before the booked filter below.
        # Loops, not Where-Object pipelines: the same conditions, evaluated in the same order.
        $hasTier1 = $false
        foreach ($e in $all) { if ([int](Get-SweepNumber (Get-SweepProp $e.rec 'tier' 0)) -eq 1) { $hasTier1 = $true; break } }
        if ($hasTier1) { $exempt++; continue }
        $entries = [System.Collections.Generic.List[object]]::new()
        foreach ($e in $all) {
            if ([int](Get-SweepNumber (Get-SweepProp $e.rec 'tier' 0)) -eq 2 -and (Get-SweepNumber (Get-SweepProp $e.rec 'savings' 0)) -gt 0) { $entries.Add($e) }
        }
        if ($entries.Count -eq 0) { continue }
        $checked++
        $prices = ConvertTo-SweepMap (Get-SweepProp $seat 'skuAnnual' $null)
        $hasPrices = $prices.Count -gt 0
        if ($hasPrices) { $priced++ }
        # Per card: its licences; union-find over the cards that name a common licence.
        $cards = [System.Collections.Generic.List[object]]::new()
        foreach ($e in $entries) {
            $savings = Get-SweepNumber (Get-SweepProp $e.rec 'savings' 0)
            $booked += $savings
            if ($Part) { $bookedAdd.Add($savings) }
            $skuParts = [System.Collections.Generic.List[string]]::new()
            foreach ($skuText in (([string](Get-SweepProp $e.rec 'flaggedSkus' '')) -split ',')) { $t = $skuText.Trim(); if ($t) { $skuParts.Add($t) } }
            $skus = $skuParts.ToArray()
            if ($skus.Count -eq 0) { $unattributed += $savings; if ($Part) { $unattributedAdd.Add($savings) }; continue }
            $attributed += $savings
            if ($Part) { $attributedAdd.Add($savings) }
            $cards.Add([PSCustomObject]@{ tag = $e.tag; savings = $savings; skus = $skus })
        }
        if ($cards.Count -eq 0) { continue }
        $parent = @{}
        for ($i = 0; $i -lt $cards.Count; $i++) { $parent[$i] = $i }
        $find = { param($x) while ($parent[$x] -ne $x) { $parent[$x] = $parent[$parent[$x]]; $x = $parent[$x] }; $x }
        $owner = @{}
        for ($i = 0; $i -lt $cards.Count; $i++) {
            foreach ($s in $cards[$i].skus) {
                if ($owner.ContainsKey($s)) { $a = & $find $i; $b = & $find $owner[$s]; if ($a -ne $b) { $parent[$a] = $b } } else { $owner[$s] = $i }
            }
        }
        # String keys: an [ordered] dictionary indexed with an [int] reads by POSITION, not by key.
        $groups = [ordered]@{}
        for ($i = 0; $i -lt $cards.Count; $i++) {
            $r = 'g' + (& $find $i)
            if (-not $groups.Contains($r)) { $groups[$r] = [System.Collections.Generic.List[object]]::new() }
            $groups[$r].Add($cards[$i])
        }
        foreach ($g in $groups.Values) {
            $skuSet = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
            foreach ($c in $g) { foreach ($s in $c.skus) { [void]$skuSet.Add($s) } }
            $skuList = @($skuSet)
            $tagList = [System.Collections.Generic.List[string]]::new(); foreach ($c in $g) { $tagList.Add([string]$c.tag) }
            $tags = Get-SweepSortedStrings ([string[]]$tagList.ToArray())
            [decimal]$sum = 0; foreach ($c in $g) { $sum += $c.savings }
            # One card needs no sort (most groups); two or more keep exactly the pipeline they always had.
            $amounts = if ($g.Count -eq 1) { "$($g[0].tag)=$(Format-SweepMoney $g[0].savings)" } else { (@($g | Sort-Object tag | ForEach-Object { "$($_.tag)=$(Format-SweepMoney $_.savings)" })) -join ' + ' }
            $key = "$id|$($skuList -join ',')|$($tags -join ',')"
            $pattern = "$($tags -join ' + ') on $($skuList -join ',')"
            if ($hasPrices) {
                $missing = @($skuList | Where-Object { -not $prices.ContainsKey($_) })
                if ($missing.Count -gt 0) {
                    # The line first: inside .Add( ) the commas of -f would read as method arguments.
                    $line = '{0}: {1} names {2}, which the seat does not hold' -f $id, ($tags -join ' + '), ($missing -join ',')
                    $unheld.Add([PSCustomObject][ordered]@{ seat = $id; key = $key; pattern = $pattern; line = $line })
                    # A licence the seat does not hold is its own defect, not an over-claim at price 0.
                    continue
                }
                [decimal]$price = 0; foreach ($s in $skuList) { if ($prices.ContainsKey($s)) { $price += Get-SweepNumber $prices[$s] } }
                if ($sum -gt $price + $Tolerance) {
                    $line = '{0}: {1} on {2} books {3} against {4}' -f $id, $amounts, ($skuList -join ','), (Format-SweepMoney $sum), (Format-SweepMoney $price)
                    $over.Add([PSCustomObject][ordered]@{ seat = $id; key = $key; pattern = $pattern; booked = $sum; price = $price; line = $line })
                    continue
                }
            }
            if ($g.Count -ge 2) {
                $priceText = if ($hasPrices) { Format-SweepMoney $price } else { 'unpriced' }
                $line = '{0}: {1} share {2}, {3} within {4}' -f $id, $amounts, ($skuList -join ','), (Format-SweepMoney $sum), $priceText
                $shared.Add([PSCustomObject][ordered]@{ seat = $id; key = $key; pattern = $pattern; booked = $sum; line = $line })
            }
        }
    }
    if ($Part) {
        return @{
            over = $over; shared = $shared; unheld = $unheld; checked = $checked; exempt = $exempt; priced = $priced
            booked = $bookedAdd; attributed = $attributedAdd; unattributed = $unattributedAdd
        }
    }
    $pct = if ($booked -gt 0) { [math]::Round($attributed / $booked * 100, 1) } else { [decimal]0 }
    return [PSCustomObject][ordered]@{
        pricesKnown = ($priced -gt 0 -and $priced -eq $checked)
        checkedRows = $checked; exemptTier1Rows = $exempt
        booked = $booked; attributed = $attributed; unattributed = $unattributed; attributedPercent = $pct
        overClaims = $over.ToArray(); shared = $shared.ToArray(); unheld = $unheld.ToArray()
    }
}

function Merge-SweepLedgerParts {
    # The ledger of a run from the -Part results of its groups, in seat order: the lists one after the other, the counts
    # summed, and every booked figure added in the order one pass over all seats adds it.
    param([object[]]$Parts)
    $over = [System.Collections.Generic.List[object]]::new()
    $shared = [System.Collections.Generic.List[object]]::new()
    $unheld = [System.Collections.Generic.List[object]]::new()
    [decimal]$booked = 0; [decimal]$attributed = 0; [decimal]$unattributed = 0
    $checked = 0; $exempt = 0; $priced = 0
    foreach ($part in @($Parts)) {
        $over.AddRange($part.over); $shared.AddRange($part.shared); $unheld.AddRange($part.unheld)
        $checked += $part.checked; $exempt += $part.exempt; $priced += $part.priced
        foreach ($v in $part.booked) { $booked += $v }
        foreach ($v in $part.attributed) { $attributed += $v }
        foreach ($v in $part.unattributed) { $unattributed += $v }
    }
    $pct = if ($booked -gt 0) { [math]::Round($attributed / $booked * 100, 1) } else { [decimal]0 }
    return [PSCustomObject][ordered]@{
        pricesKnown = ($priced -gt 0 -and $priced -eq $checked)
        checkedRows = $checked; exemptTier1Rows = $exempt
        booked = $booked; attributed = $attributed; unattributed = $unattributed; attributedPercent = $pct
        overClaims = $over.ToArray(); shared = $shared.ToArray(); unheld = $unheld.ToArray()
    }
}

function Get-SweepLedgerPatterns {
    # The items grouped by pattern ('A + B on SKU'), most seats first: the inventory's summary table.
    param([object[]]$Items)
    $counts = @{}
    foreach ($i in @($Items)) { if (-not $counts.ContainsKey($i.pattern)) { $counts[$i.pattern] = 0 }; $counts[$i.pattern]++ }
    # The unary comma keeps the array (the module's contract, top of file): a bare @() return would unroll an empty list
    # to $null and a list of one to the object itself, and seat-sweep.json would carry null or an object in its place.
    return , @($counts.Keys | Sort-Object -Property @{ Expression = { $counts[$_] }; Descending = $true }, @{ Expression = { $_ } } |
        ForEach-Object { [PSCustomObject]@{ pattern = $_; count = $counts[$_] } })
}

function Get-SweepLedgerDiff {
    # -BaselineLedger / -CandidateLedger: Get-SweepLedger of the two runs, if the caller already has them (Get-SweepRunSide).
    param($Baseline, $Candidate, [decimal]$Tolerance = 0.005, [object[]]$BaselineEntries = $null, [object[]]$CandidateEntries = $null,
        $BaselineLedger = $null, $CandidateLedger = $null)
    $b = if ($null -ne $BaselineLedger) { $BaselineLedger } else { Get-SweepLedger -Run $Baseline -Tolerance $Tolerance -SeatEntries $BaselineEntries }
    $c = if ($null -ne $CandidateLedger) { $CandidateLedger } else { Get-SweepLedger -Run $Candidate -Tolerance $Tolerance -SeatEntries $CandidateEntries }
    $newOf = {
        param([object[]]$BaseItems, [object[]]$CandItems)
        $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($i in @($BaseItems)) { [void]$seen.Add($i.key) }
        @($CandItems | Where-Object { -not $seen.Contains($_.key) })
    }
    $newOver = @(& $newOf $b.overClaims $c.overClaims)
    $newShared = @(& $newOf $b.shared $c.shared)
    $newUnheld = @(& $newOf $b.unheld $c.unheld)
    return [PSCustomObject][ordered]@{
        baseline = $b; candidate = $c
        newOverClaims = $newOver; newShared = $newShared; newUnheld = $newUnheld
        newOverClaimPatterns = (Get-SweepLedgerPatterns $newOver)
        newSharedPatterns = (Get-SweepLedgerPatterns $newShared)
        candidateOverClaimPatterns = (Get-SweepLedgerPatterns $c.overClaims)
        candidateSharedPatterns = (Get-SweepLedgerPatterns $c.shared)
    }
}

function Get-SweepVerdict {
    # FAIL / ADVISORY / REVIEW lines from the census, the per-tag attribution and the pairs.
    param($Census, [object[]]$ByTag, $Touched, [int]$OnlyBaseline, [int]$OnlyCandidate, [int]$Common, $Cofire, [int]$BaselineErrors, [int]$CandidateErrors, [object[]]$BreakdownNew, [object[]]$Tier1BelowNew, [object[]]$Tier1ZeroNew)
    $failures = [System.Collections.Generic.List[string]]::new()
    $advisories = [System.Collections.Generic.List[string]]::new()
    $review = [System.Collections.Generic.List[string]]::new()
    $ra = @($Census.candidate.rowsAbove); if ($ra.Count -gt 0) { $failures.Add("$($ra.Count) candidate row(s) book more than the AnnualCost (plus the Dynamics 365 cost a sign-in route claimed, where one did)") }
    $tg = @($Census.candidate.tier1Guest); if ($tg.Count -gt 0) { $failures.Add("$($tg.Count) Tier-1 GUEST_REVIEW figure(s) on the candidate are not the AnnualCost") }
    if ($Tier1ZeroNew.Count -gt 0) {
        $tags = @($Tier1ZeroNew | ForEach-Object { $_.tag } | Sort-Object -Unique) -join ', '
        $failures.Add("$($Tier1ZeroNew.Count) Tier-1 figure(s) newly at zero without the right-size hatch ($tags): the row builder re-inflates such a card to the full AnnualCost")
    }
    if ($CandidateErrors -gt 0) { $failures.Add("$CandidateErrors scenario error(s) on the candidate run (a scenario threw; see the worker log)") }
    $moved = @($ByTag | Where-Object { -not $_.touched -and ($_.added + $_.removed + $_.changed) -gt 0 })
    # A moved tag whose owner runs AFTER a touched scenario may be a priorResults cascade: the
    # implementer explains it (review). One that runs before every touched scenario cannot be.
    $downstream = @($moved | Where-Object { @($_.downstreamOf).Count -gt 0 })
    $outside = @($moved | Where-Object { @($_.downstreamOf).Count -eq 0 })
    if ($downstream.Count -gt 0) {
        $names = ($downstream | ForEach-Object { "$($_.tag) <- $(@($_.downstreamOf) -join '/')" }) -join ', '
        $review.Add("$($downstream.Count) tag(s) changed downstream of a touched scenario, to be explained in the PR ($names)")
    }
    if ($outside.Count -gt 0) {
        $tagNames = ($outside | ForEach-Object { $_.tag }) -join ', '
        if ($Touched.sharedCodeChanged) {
            $advisories.Add("shared code or data changed ($($Touched.sharedNames -join ', ')), so the outside-touched check is advisory: $($outside.Count) tag(s) moved outside the touched scenarios ($tagNames)")
        } else {
            $failures.Add("$($outside.Count) tag(s) added, removed or changed outside the touched scenarios: $tagNames")
        }
    }
    if ($OnlyBaseline -gt 0 -or $OnlyCandidate -gt 0) { $advisories.Add("$OnlyBaseline seat(s) only in the baseline and $OnlyCandidate only in the candidate; compared the $Common common seat(s)") }
    if ($BreakdownNew.Count -gt 0) { $review.Add("$($BreakdownNew.Count) seat(s) whose Savings Breakdown newly over-sums the AnnualCost") }
    if ($Tier1BelowNew.Count -gt 0) {
        $tags = @($Tier1BelowNew | ForEach-Object { $_.tag } | Sort-Object -Unique) -join ', '
        $review.Add("$($Tier1BelowNew.Count) Tier-1 figure(s) below the AnnualCost newly on the candidate ($tags)")
    }
    if (@($Cofire.newPairs).Count -gt 0) { $review.Add("$(@($Cofire.newPairs).Count) removal-claim pair(s) newly co-fired on the candidate ($(@($Cofire.newPairKeys).Count) pair key(s))") }
    # A baseline that threw is a truncated baseline: every attribution below is a comparison
    # against a tree that was not fully evaluated, so it fails the sweep as the candidate's would.
    if ($BaselineErrors -gt 0) { $failures.Add("$BaselineErrors scenario error(s) on the BASELINE run: the comparison is incomplete (a scenario threw; see the worker log)") }
    $entry = { param($e) [PSCustomObject]@{ tag = $e.tag; owners = $e.owners; added = $e.added; removed = $e.removed; changed = $e.changed; fieldsChanged = $e.fieldsChanged; downstreamOf = $e.downstreamOf } }
    return @{
        verdict = $(if ($failures.Count -eq 0) { 'PASS' } else { 'FAIL' })
        failures = $failures.ToArray(); advisories = $advisories.ToArray(); reviewItems = $review.ToArray()
        outside = @($outside | ForEach-Object { & $entry $_ })
        downstream = @($downstream | ForEach-Object { & $entry $_ })
    }
}

# Use the worker's line-ending-normalized input hashes, never a path or a
# user-supplied label. Persist the digest so the offline gate can select the
# same reference even after the temporary baseline checkout is gone.
function Get-SweepScopeFingerprint {
    param($Run)
    $files = ConvertTo-SweepMap (Get-SweepProp $Run 'files')
    if (-not $files.Count) { return '' }
    [string[]]$names = $files.Keys
    [array]::Sort($names, [StringComparer]::Ordinal)
    $entries = foreach ($name in $names) { "$name=$($files[$name])" }
    $bytes = [Text.Encoding]::UTF8.GetBytes($entries -join "`n")
    return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
}

function Get-SweepRunMeta {
    param($Run)
    # ConvertFrom-Json re-types the worker's ISO-8601 timestamp into a [DateTime]; a plain
    # [string] cast would then print it in the host culture with no zone. Back to the instant.
    $stamp = Get-SweepProp $Run 'generatedUtc' ''
    if ($stamp -is [DateTime]) { $stamp = $stamp.ToUniversalTime().ToString('o') } else { $stamp = [string]$stamp }
    return [PSCustomObject][ordered]@{
        label = [string](Get-SweepProp $Run 'label' ''); root = [string](Get-SweepProp $Run 'root' '')
        seats = @(Get-SweepProp $Run 'seats' @()).Count
        elapsedSeconds = (Get-SweepNumber (Get-SweepProp $Run 'elapsedSeconds' 0))
        scenarioErrors = [int](Get-SweepNumber (Get-SweepProp $Run 'scenarioErrors' 0))
        generatedUtc = $stamp
        scopeFingerprint = Get-SweepScopeFingerprint $Run
        grid = (Get-SweepProp $Run 'grid' $null)
    }
}

# -- slices (Invoke-SeatSweep -WorkersPerTree) --
# A tree swept by N workers comes back as N runs, slice i holding the seats at grid positions i, i + N, i + 2N, ... in the grid's
# own enumeration order (SeatSweep.Worker.ps1). This puts them back together as the one run a single worker would have written:
# the seats interleaved into that order, the per-seat counters and the scenario errors summed, the trait keys a tree's class does
# not declare united (each slice saw only its own seats' traits). What the tree itself decides -- its label, root, scenario
# catalogue, file hashes and resolvers -- must be the same in every slice; a difference means the slices did not sweep one tree
# with one grid, and that throws rather than merge two different things.
function Merge-SeatSweepSlices {
    param([Parameter(Mandatory)][object[]]$Runs)
    $n = $Runs.Count
    if ($n -eq 0) { throw 'Merge-SeatSweepSlices: no runs' }
    $first = $Runs[0]
    $firstGrid = Get-SweepProp $first 'grid' $null
    if ($null -eq $firstGrid) { throw 'Merge-SeatSweepSlices: slice 1 has no grid' }
    $gridSeats = [int](Get-SweepNumber (Get-SweepProp (Get-SweepProp $firstGrid 'slice' $null) 'gridSeats' 0))
    $same = { param($v) if ($null -eq $v) { return '' } return ($v | ConvertTo-Json -Depth 8 -Compress) }
    $perTree = @('label', 'root', 'schema', 'scenarios', 'files')
    $perTreeGrid = @('path', 'families', 'pstn', 'shapes', 'stacks', 'filtered', 'disabledPlanResolver', 'licenseOffMapResolver',
        'effectiveSetResolver', 'unknownSkuResolver', 'costSplitResolver', 'licenseStateResolver', 'scopeSeats')
    $summed = @('disabledPlanSeats', 'licenseOffMapSeats', 'licenseStateSeats', 'tenantDataSeats')
    $seatLists = [System.Collections.Generic.List[object]]::new()
    $traitKeys = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $sums = @{}; foreach ($k in $summed) { $sums[$k] = 0 }
    [int]$errors = 0; [double]$elapsed = 0; $generated = ''; $generatedAt = [DateTime]::MinValue
    # ConvertFrom-Json re-types the worker's ISO-8601 stamp into a [DateTime], and a plain [string] cast of that drops the UTC
    # designator and the fraction (11/28/2026 15:26:03): written back the round-trip form, as Get-SweepRunMeta does, and the latest
    # chosen by time, never by text (a text order puts 12/31/2026 after 01/01/2027).
    $stampText = { param($v) if ($v -is [DateTime]) { return $v.ToUniversalTime().ToString('o') } if ($v -is [DateTimeOffset]) { return $v.UtcDateTime.ToString('o') } return [string]$v }
    for ($i = 0; $i -lt $n; $i++) {
        $run = $Runs[$i]
        $grid = Get-SweepProp $run 'grid' $null
        $slice = Get-SweepProp $grid 'slice' $null
        $index = [int](Get-SweepNumber (Get-SweepProp $slice 'index' -1))
        $count = [int](Get-SweepNumber (Get-SweepProp $slice 'count' 0))
        if ($index -ne $i -or $count -ne $n) { throw "Merge-SeatSweepSlices: run $($i + 1) is slice $($index + 1) of $count, expected slice $($i + 1) of $n" }
        if ([int](Get-SweepNumber (Get-SweepProp $slice 'gridSeats' 0)) -ne $gridSeats) { throw "Merge-SeatSweepSlices: slice $($i + 1) swept a grid of a different size" }
        foreach ($k in $perTree) { if ((& $same (Get-SweepProp $run $k $null)) -ne (& $same (Get-SweepProp $first $k $null))) { throw "Merge-SeatSweepSlices: slice $($i + 1) differs from slice 1 in '$k'" } }
        foreach ($k in $perTreeGrid) { if ((& $same (Get-SweepProp $grid $k $null)) -ne (& $same (Get-SweepProp $firstGrid $k $null))) { throw "Merge-SeatSweepSlices: slice $($i + 1) differs from slice 1 in grid.$k" } }
        $seats = @(Get-SweepProp $run 'seats' @())
        $expected = 0
        if ($gridSeats -gt $i) { $expected = [int][math]::Floor(($gridSeats - 1 - $i) / $n) + 1 }
        if ($seats.Count -ne $expected) { throw "Merge-SeatSweepSlices: slice $($i + 1) holds $($seats.Count) seats, its share of $gridSeats is $expected" }
        $seatLists.Add($seats)
        foreach ($t in @(Get-SweepProp $grid 'unsupportedTraitKeys' @())) { if ($null -ne $t) { [void]$traitKeys.Add([string]$t) } }
        foreach ($k in $summed) { $sums[$k] += [int](Get-SweepNumber (Get-SweepProp $grid $k 0)) }
        $errors += [int](Get-SweepNumber (Get-SweepProp $run 'scenarioErrors' 0))
        $e = [double](Get-SweepNumber (Get-SweepProp $run 'elapsedSeconds' 0)); if ($e -gt $elapsed) { $elapsed = $e }
        $g = & $stampText (Get-SweepProp $run 'generatedUtc' '')
        $at = [DateTime]::MinValue
        $styles = [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal
        [void][DateTime]::TryParse($g, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$at)
        if ($generated -eq '' -or $at -gt $generatedAt) { $generated = $g; $generatedAt = $at }
    }
    # Grid position k is seat k div n of slice k mod n.
    $merged = [object[]]::new($gridSeats)
    for ($k = 0; $k -lt $gridSeats; $k++) { $merged[$k] = $seatLists[$k % $n][[int][math]::Floor($k / $n)] }
    $gridOut = [ordered]@{}
    $gridNames = if ($firstGrid -is [System.Collections.IDictionary]) { @($firstGrid.Keys) } else { @($firstGrid.PSObject.Properties | ForEach-Object Name) }
    foreach ($name in $gridNames) { if ($name -ne 'slice') { $gridOut[[string]$name] = Get-SweepProp $firstGrid ([string]$name) $null } }
    $gridOut['seats'] = $gridSeats
    $gridOut['unsupportedTraitKeys'] = @(@($traitKeys) | Sort-Object)
    foreach ($k in $summed) { if ($gridOut.Contains($k)) { $gridOut[$k] = $sums[$k] } }
    $gridOut['slices'] = $n
    return [PSCustomObject][ordered]@{
        schema = (Get-SweepProp $first 'schema' 1); label = (Get-SweepProp $first 'label' ''); root = (Get-SweepProp $first 'root' '')
        generatedUtc = $generated; elapsedSeconds = $elapsed; scenarioErrors = $errors
        grid = [PSCustomObject]$gridOut
        scenarios = (Get-SweepProp $first 'scenarios' @()); files = (Get-SweepProp $first 'files' $null)
        seats = $merged
    }
}

function Get-SweepRunSide {
    # Everything Compare-SeatSweepRuns reads from ONE run alone, on one thread: its invariant census, its co-fire pairs and its
    # ledger. With threads, Get-SweepRunSlice does this per group of seats and Merge-SweepRunSlices gives the same three.
    param($Run, $SeatMap, [object[]]$SeatEntries, [string[]]$RemovalTags, [decimal]$Tolerance)
    return @{
        census = (Get-SweepInvariantCensus -SeatMap $SeatMap -Tolerance $Tolerance)
        cofire = (Get-SweepCofire -Run $Run -RemovalTags $RemovalTags -SeatEntries $SeatEntries)
        ledger = (Get-SweepLedger -Run $Run -Tolerance $Tolerance -SeatEntries $SeatEntries)
    }
}

function Get-SweepRanges {
    # 0 .. Count-1 in at most -Groups ranges that follow each other and differ in size by one at most; none is empty.
    param([int]$Count, [int]$Groups)
    $ranges = [System.Collections.Generic.List[object]]::new()
    if ($Count -le 0) { return , $ranges.ToArray() }
    $n = [Math]::Max(1, [Math]::Min($Groups, $Count))
    $size = [Math]::Floor($Count / $n); $extra = $Count % $n
    $from = 0
    for ($g = 0; $g -lt $n; $g++) {
        $to = $from + $size - 1
        if ($g -lt $extra) { $to++ }
        $ranges.Add([PSCustomObject]@{ from = [int]$from; to = [int]$to })
        $from = $to + 1
    }
    return , $ranges.ToArray()
}

function Get-SweepRunSlice {
    # Everything Compare-SeatSweepRuns reads from the seats -From .. -To of ONE run: their entries (written to -Entries at the
    # seat's index), their signatures (written to -Signatures), and the census, co-fire pairs and ledger part of that range. A
    # thread of its own runs it, and the seats of its range are read by that thread alone. Of an id carried by several seats
    # the LAST is the one the seat map holds: only that seat gives the id's signature and is read by the census, as
    # Get-SweepRunSignatures and Get-SweepInvariantCensus do on a whole run.
    param([object[]]$Seats, [int]$From, [int]$To, $SeatMap, [object[]]$Entries, $Signatures, [string[]]$RemovalTags, [decimal]$Tolerance)
    $owned = [System.Collections.Generic.List[string]]::new()
    for ($i = $From; $i -le $To; $i++) {
        $seat = $Seats[$i]
        $seatEntries = Get-SweepRecEntries $seat
        $Entries[$i] = $seatEntries
        $id = [string](Get-SweepProp $seat 'seat' '')
        if ([string]::IsNullOrWhiteSpace($id)) { continue }
        if (-not [object]::ReferenceEquals($SeatMap[$id], $seat)) { continue }
        $parts = foreach ($e in $seatEntries) { "$($e.key)$([char]0x1F)$($e.sig)" }
        $Signatures[$id] = @($parts) -join [string][char]0x1E
        $owned.Add($id)
    }
    return @{
        census = (Get-SweepInvariantCensus -SeatMap $SeatMap -Tolerance $Tolerance -Keys $owned.ToArray())
        cofire = (Get-SweepCofire -Run $null -RemovalTags $RemovalTags -SeatEntries $Entries -Seats $Seats -From $From -To $To)
        ledger = (Get-SweepLedger -Run $null -Tolerance $Tolerance -SeatEntries $Entries -Seats $Seats -From $From -To $To -Part)
    }
}

function Get-SweepKeyRanks {
    # Each seat id's place in the order Get-SweepInvariantCensus reads a whole run in.
    param($SeatMap)
    $ranks = [System.Collections.Generic.Dictionary[string, int]]::new([StringComparer]::Ordinal)
    $n = 0
    foreach ($id in ($SeatMap.Keys | Sort-Object)) { $ranks[$id] = $n; $n++ }
    return $ranks
}

function Merge-SweepRunSlices {
    # One run's side (what Get-SweepRunSide returns) from the Get-SweepRunSlice results of its groups, in seat order.
    param([object[]]$Slices, $Ranks)
    $census = @{}
    foreach ($name in @('rowsAbove', 'breakdownAbove', 'tier1Guest', 'tier1Below', 'tier1Zero')) {
        $all = [System.Collections.Generic.List[object]]::new()
        foreach ($slice in @($Slices)) { $all.AddRange([object[]]@($slice.census[$name])) }
        $items = $all.ToArray()
        if ($items.Count -gt 1) {
            # The census lists follow the sorted seat ids; a group holds its seats in the run's own order. The place of the entry
            # in the groups' lists breaks the tie between two entries of one seat, which keeps them in the order they were found.
            # Sorted through an array of positions: [array]::Sort(keys, items) is handed a COPY of an array of objects by
            # PowerShell, so it would sort the keys and leave the entries where they were.
            $keys = [long[]]::new($items.Count)
            $order = [int[]]::new($items.Count)
            for ($i = 0; $i -lt $items.Count; $i++) { $keys[$i] = ([long]$Ranks[[string]$items[$i].seat] * 4294967296L) + $i; $order[$i] = $i }
            [array]::Sort($keys, $order)
            $sorted = [object[]]::new($items.Count)
            for ($i = 0; $i -lt $order.Length; $i++) { $sorted[$i] = $items[$order[$i]] }
            $items = $sorted
        }
        $census[$name] = $items
    }
    # Of a pair found on several seats of one id, the first seat's line stands, as in one pass over all seats.
    $cofire = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
    foreach ($slice in @($Slices)) {
        foreach ($pair in $slice.cofire.GetEnumerator()) { if (-not $cofire.ContainsKey($pair.Key)) { $cofire[$pair.Key] = $pair.Value } }
    }
    $ledgerParts = [System.Collections.Generic.List[object]]::new()
    foreach ($slice in @($Slices)) { $ledgerParts.Add($slice.ledger) }
    return @{ census = $census; cofire = $cofire; ledger = (Merge-SweepLedgerParts -Parts $ledgerParts.ToArray()) }
}

function Merge-SweepSeatDiffs {
    # The seat diffs of all common seats from the -Addends results of their parts, in the order of the common seats.
    param([object[]]$Parts, [decimal]$Tolerance)
    $d = Get-SweepSeatDiffs -BaselineMap @{} -CandidateMap @{} -Common ([string[]]@()) -Tolerance $Tolerance
    foreach ($part in @($Parts)) {
        foreach ($n in $script:SweepDiffLists) { $d[$n].AddRange($part[$n]) }
        $d.seatsDiffering += $part.seatsDiffering
        foreach ($n in $script:SweepDiffTotals) { foreach ($v in $part.addends[$n]) { $d[$n] += $v } }
    }
    return $d
}

# Join by the independently expanded grid, including seats with no differences.
# Use the actual worker records, never policy names or assessment text.
function Get-SweepScopeCensus {
    param($ScopeCases,$Before,$After)
    foreach ($shape in ($ScopeCases.Keys | Sort-Object)) {
        $case = $ScopeCases[$shape]
        $key = "$($case.Family)/pstn=True/$shape/$($case.Stack)"
        if (-not $Before.ContainsKey($key) -or -not $After.ContainsKey($key)) { throw "Missing scope seat $shape" }
        $b = $Before[$key]
        $c = $After[$key]
        if ($c.scope.states.Count -ne 4 -or $c.scope.states -contains $null) { throw "Missing candidate evidence on $shape" }
        if (($b.scope.shared | ConvertTo-Json -Compress) -cne ($c.scope.shared | ConvertTo-Json -Compress)) {
            throw "Unequal scope inputs on $shape"
        }
        $observations = foreach ($seat in $b,$c) {
            $i = 0
            [ordered]@{
                states=$seat.scope.states; savings=$seat.rowSav; compliance=$seat.rowComp
                cards=@(foreach ($r in $seat.recs) {
                    [ordered]@{ target=$seat.scope.targets[$i]; targetMetadata=$seat.scope.targetMetadata[$i++]
                        priority=$r.priority; tag=$r.tag; tier=$r.tier; confidence=$r.confidence
                        savings=$r.savings; compliance=$r.complianceCost; claim=$r.flaggedSkus }
                })
            }
        }
        [ordered]@{
            shape=$shape; stack=$case.Stack; traits=$case.Traits; shared=$c.scope.shared
            baseline=$observations[0]; candidate=$observations[1]
            # JSON rehydrates money as binary doubles. Display the difference
            # in cents, leaving both inputs and the comparator tolerance alone.
            savingsDelta=[math]::Round(([decimal]$c.rowSav - [decimal]$b.rowSav),2)
            complianceDelta=[math]::Round(([decimal]$c.rowComp - [decimal]$b.rowComp),2)
        }
    }
}

function Compare-SeatSweepRuns {
    <#
    .SYNOPSIS
        Classifies every difference between two seat-sweep runs.
    .PARAMETER Baseline
        The baseline run (the worker's JSON, parsed, or an equivalent in-memory object).
    .PARAMETER Candidate
        The candidate run.
    .PARAMETER RemovalTags
        The removal-claim tags the co-fire pass treats as claims -- the grid file's RemovalTags,
        kept in lockstep with the matrix guard's typed list in tests/Scenarios.Tests.ps1.
    .PARAMETER Tolerance
        Money equality tolerance in EUR (default 0.005).
    .OUTPUTS
        A PSCustomObject: meta, touched, seatsOnlyInBaseline/Candidate, seatsCompared/Equal/
        Differing, rows, recs, invariants (verdict/failures/advisories/reviewItems), cofire, ledger (the
        licence ledger of both runs and what is new on the candidate; report only, not part of the verdict).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Baseline,
        [Parameter(Mandatory)]$Candidate,
        [Parameter()][string[]]$RemovalTags = @(),
        [Parameter()][decimal]$Tolerance = 0.005,
        # Never: one thread. Always: each run's seats in -Groups groups, every group on a thread of its own (entries, signatures,
        # census, co-fire pairs and ledger), then the seat diffs, which read both runs, in groups of the common seats. At any
        # moment a seat is read by one thread. Auto (the default): Always from $script:SweepParallelSeats seats up. The result
        # is the same either way, to the character.
        [Parameter()][ValidateSet('Auto', 'Always', 'Never')][string]$Parallel = 'Auto',
        # The groups a run's seats are divided into with threads. 0 (the default): by the processors of this machine, two runs
        # at once and two processors left alone, $script:SweepMaxGroups at most.
        [Parameter()][ValidateRange(0, 64)][int]$Groups = 0,
        [hashtable]$ScopeCases = @{}
    )

    $bSeats = Get-SweepSeatMap $Baseline
    $cSeats = Get-SweepSeatMap $Candidate
    $onlyB = [System.Collections.Generic.List[string]]::new()
    $onlyC = [System.Collections.Generic.List[string]]::new()
    $common = [System.Collections.Generic.List[string]]::new()
    foreach ($k in $bSeats.Keys) { if ($cSeats.ContainsKey($k)) { $common.Add($k) } else { $onlyB.Add($k) } }
    foreach ($k in $cSeats.Keys) { if (-not $bSeats.ContainsKey($k)) { $onlyC.Add($k) } }
    $commonSorted = Get-SweepSortedStrings $common

    $touched = Get-SweepTouched -Baseline $Baseline -Candidate $Candidate
    $useThreads = $Parallel -eq 'Always' -or ($Parallel -eq 'Auto' -and ($bSeats.Count + $cSeats.Count) -ge $script:SweepParallelSeats)
    if ($useThreads) {
        if ($Groups -le 0) { $Groups = [Math]::Max(1, [Math]::Min($script:SweepMaxGroups, [int][Math]::Floor(([Environment]::ProcessorCount - 2) / 2))) }
        $modulePath = $script:SweepModulePath
        # First the work that reads ONE run: a thread per group of its seats, and one that ranks its seat ids. The seats are
        # handed over as an array and a range, so no thread reads the run object itself. The entries land in one array per run
        # (each thread writes the indexes of its own range) and the signatures in a dictionary made for several writers.
        $tasks = [System.Collections.Generic.List[object]]::new()
        $runSides = @{}
        foreach ($side in @(
                [PSCustomObject]@{ name = 'baseline'; run = $Baseline; map = $bSeats }
                [PSCustomObject]@{ name = 'candidate'; run = $Candidate; map = $cSeats })) {
            $seatArray = [object[]]@(Get-SweepProp $side.run 'seats' @())
            $entries = [object[]]::new($seatArray.Count)
            $signatures = [System.Collections.Concurrent.ConcurrentDictionary[string, string]]::new([StringComparer]::Ordinal)
            $ranges = Get-SweepRanges -Count $seatArray.Count -Groups $Groups
            $runSides[$side.name] = @{ signatures = $signatures; slices = $ranges.Count }
            $tasks.Add([PSCustomObject]@{ id = "$($side.name):ranks"; kind = 'ranks'; map = $side.map })
            for ($g = 0; $g -lt $ranges.Count; $g++) {
                $tasks.Add([PSCustomObject]@{ id = "$($side.name):$g"; kind = 'slice'; seats = $seatArray; from = $ranges[$g].from; to = $ranges[$g].to
                        map = $side.map; entries = $entries; signatures = $signatures })
            }
        }
        # -Parallel takes no -ErrorAction: a thread's error is collected here instead, and a task without its one result stops
        # the comparison below with that error.
        $threadErrors = $null
        $done = @($tasks | ForEach-Object -ThrottleLimit ([Math]::Max(1, [Math]::Min($tasks.Count, [Environment]::ProcessorCount))) -ErrorVariable threadErrors -Parallel {
            $task = $_
            # Any error ends the task: a task that went on after one would hand back a result that looks whole.
            $ErrorActionPreference = 'Stop'
            Import-Module $using:modulePath -ErrorAction Stop
            $result = & (Get-Module SeatSweep.Compare) {
                param($t, [string[]]$rt, [decimal]$tol)
                $ErrorActionPreference = 'Stop'
                if ($t.kind -ceq 'ranks') { Get-SweepKeyRanks -SeatMap $t.map }
                else { Get-SweepRunSlice -Seats $t.seats -From $t.from -To $t.to -SeatMap $t.map -Entries $t.entries -Signatures $t.signatures -RemovalTags $rt -Tolerance $tol }
            } $task @($using:RemovalTags) $using:Tolerance
            [PSCustomObject]@{ id = $task.id; result = $result }
        })
        $byId = @{}
        foreach ($item in $done) { $byId[[string]$item.id] = $item.result }
        if (@($threadErrors).Count -gt 0 -or $done.Count -ne $tasks.Count -or $byId.Count -ne $tasks.Count) {
            $why = if (@($threadErrors).Count -gt 0) { ": $(@($threadErrors)[0])" } else { '' }
            throw "Compare-SeatSweepRuns: the threads returned $($done.Count) result(s), not one for each of the $($tasks.Count) task(s)$why"
        }
        foreach ($name in @('baseline', 'candidate')) {
            $slices = [System.Collections.Generic.List[object]]::new()
            for ($g = 0; $g -lt $runSides[$name].slices; $g++) { $slices.Add($byId["${name}:$g"]) }
            $runSides[$name].side = Merge-SweepRunSlices -Slices $slices.ToArray() -Ranks $byId["${name}:ranks"]
        }
        $bSide = $runSides.baseline.side; $cSide = $runSides.candidate.side
        # Then the seat diffs, which read both runs: the common seats in groups, a seat of either run read by the one thread
        # that holds its id. Twice the groups: both runs' threads are free now.
        $bSignatures = $runSides.baseline.signatures; $cSignatures = $runSides.candidate.signatures
        $diffTasks = Get-SweepRanges -Count $commonSorted.Count -Groups (2 * $Groups)
        $diffParts = @()
        if ($diffTasks.Count -gt 0) {
            $threadErrors = $null
            $diffDone = @($diffTasks | ForEach-Object -ThrottleLimit ([Math]::Max(1, [Math]::Min($diffTasks.Count, [Environment]::ProcessorCount))) -ErrorVariable threadErrors -Parallel {
                $task = $_
                $ErrorActionPreference = 'Stop'
                Import-Module $using:modulePath -ErrorAction Stop
                $result = & (Get-Module SeatSweep.Compare) {
                    param($t, $bMap, $cMap, [string[]]$common, [decimal]$tol, $bSig, $cSig)
                    $ErrorActionPreference = 'Stop'
                    $ids = [string[]]::new($t.to - $t.from + 1)
                    [array]::Copy($common, $t.from, $ids, 0, $ids.Length)
                    Get-SweepSeatDiffs -BaselineMap $bMap -CandidateMap $cMap -Common $ids -Tolerance $tol -BaselineSignatures $bSig -CandidateSignatures $cSig -Addends
                } $task $using:bSeats $using:cSeats $using:commonSorted $using:Tolerance $using:bSignatures $using:cSignatures
                [PSCustomObject]@{ from = $task.from; result = $result }
            })
            if (@($threadErrors).Count -gt 0 -or $diffDone.Count -ne $diffTasks.Count) {
                $why = if (@($threadErrors).Count -gt 0) { ": $(@($threadErrors)[0])" } else { '' }
                throw "Compare-SeatSweepRuns: the threads returned $($diffDone.Count) seat-diff result(s), not one for each of the $($diffTasks.Count) group(s)$why"
            }
            $diffParts = @($diffDone | Sort-Object -Property from | ForEach-Object { $_.result })
        }
        $d = Merge-SweepSeatDiffs -Parts $diffParts -Tolerance $Tolerance
        $byTag = Get-SweepByTag -SeatDiffs $d -Baseline $Baseline -Candidate $Candidate -TouchedScenarios $touched.scenarioSet
    } else {
        # Every seat's entries once per run, for the seat diffs (their signatures), the co-fire pass and the ledger.
        $bEntries = Get-SweepRunEntries $Baseline
        $cEntries = Get-SweepRunEntries $Candidate
        $d = Get-SweepSeatDiffs -BaselineMap $bSeats -CandidateMap $cSeats -Common $commonSorted -Tolerance $Tolerance `
            -BaselineSignatures (Get-SweepRunSignatures -Run $Baseline -SeatEntries $bEntries) -CandidateSignatures (Get-SweepRunSignatures -Run $Candidate -SeatEntries $cEntries)
        $byTag = Get-SweepByTag -SeatDiffs $d -Baseline $Baseline -Candidate $Candidate -TouchedScenarios $touched.scenarioSet
        $bSide = Get-SweepRunSide -Run $Baseline -SeatMap $bSeats -SeatEntries $bEntries -RemovalTags $RemovalTags -Tolerance $Tolerance
        $cSide = Get-SweepRunSide -Run $Candidate -SeatMap $cSeats -SeatEntries $cEntries -RemovalTags $RemovalTags -Tolerance $Tolerance
    }
    $census = @{ baseline = $bSide.census; candidate = $cSide.census }
    $breakdownNew = Get-SweepNewOnCandidate -Base $census.baseline.breakdownAbove -Cand $census.candidate.breakdownAbove
    $tier1BelowNew = Get-SweepNewOnCandidate -Base $census.baseline.tier1Below -Cand $census.candidate.tier1Below
    $tier1ZeroNew = Get-SweepNewOnCandidate -Base $census.baseline.tier1Zero -Cand $census.candidate.tier1Zero
    $cofire = Get-SweepCofireDiff -Baseline $Baseline -Candidate $Candidate -RemovalTags $RemovalTags -BaselinePairs $bSide.cofire -CandidatePairs $cSide.cofire
    # Report only: the ledger is not an input of Get-SweepVerdict.
    $ledger = Get-SweepLedgerDiff -Baseline $Baseline -Candidate $Candidate -Tolerance $Tolerance -BaselineLedger $bSide.ledger -CandidateLedger $cSide.ledger
    $bErr = [int](Get-SweepNumber (Get-SweepProp $Baseline 'scenarioErrors' 0))
    $cErr = [int](Get-SweepNumber (Get-SweepProp $Candidate 'scenarioErrors' 0))
    $v = Get-SweepVerdict -Census $census -ByTag $byTag -Touched $touched -OnlyBaseline $onlyB.Count -OnlyCandidate $onlyC.Count -Common $common.Count `
        -Cofire $cofire -BaselineErrors $bErr -CandidateErrors $cErr -BreakdownNew $breakdownNew -Tier1BelowNew $tier1BelowNew -Tier1ZeroNew $tier1ZeroNew

    return [PSCustomObject][ordered]@{
        meta = [PSCustomObject][ordered]@{
            baseline = (Get-SweepRunMeta $Baseline)
            candidate = (Get-SweepRunMeta $Candidate)
            removalTags = @($RemovalTags)
            tolerance = $Tolerance
            comparedUtc = [DateTime]::UtcNow.ToString('o')
        }
        touched = [PSCustomObject][ordered]@{
            scenarios = [PSCustomObject]$touched.scenarios
            modules = [PSCustomObject]$touched.modules
            data = [PSCustomObject]$touched.data
            sharedCodeChanged = $touched.sharedCodeChanged
        }
        seatsOnlyInBaseline = (Get-SweepSortedStrings $onlyB)
        seatsOnlyInCandidate = (Get-SweepSortedStrings $onlyC)
        scopeCensus = @(Get-SweepScopeCensus $ScopeCases $bSeats $cSeats)
        seatsCompared = $common.Count
        seatsEqual = ($common.Count - $d.seatsDiffering)
        seatsDiffering = $d.seatsDiffering
        rows = [PSCustomObject][ordered]@{
            baselineTotal = $d.baselineTotal; candidateTotal = $d.candidateTotal
            higher = $d.higher.ToArray(); lower = $d.lower.ToArray()
            higherTotal = (($d.higher | ForEach-Object { [decimal]$_.delta } | Measure-Object -Sum).Sum)
            lowerTotal = (($d.lower | ForEach-Object { [decimal]$_.delta } | Measure-Object -Sum).Sum)
            higherClasses = (Get-SweepClasses -Moves $d.higher.ToArray())
            lowerClasses = (Get-SweepClasses -Moves $d.lower.ToArray())
            complianceBaselineTotal = $d.compBaselineTotal; complianceCandidateTotal = $d.compCandidateTotal
            complianceHigher = $d.compHigher.ToArray(); complianceLower = $d.compLower.ToArray()
            annualBaselineTotal = $d.annualBaselineTotal; annualCandidateTotal = $d.annualCandidateTotal
            annualChanged = $d.annualChanged.ToArray()
            tierChanged = $d.tierChanged.ToArray(); primaryChanged = $d.primaryChanged.ToArray()
            breakdownChanged = $d.breakdownChanged.ToArray(); allTagsChanged = $d.allTagsChanged.ToArray()
        }
        recs = [PSCustomObject][ordered]@{
            added = $d.recAdded.ToArray(); removed = $d.recRemoved.ToArray(); changed = $d.recChanged.ToArray()
            byTag = $byTag
        }
        invariants = [PSCustomObject][ordered]@{
            verdict = $v.verdict
            failures = $v.failures
            advisories = $v.advisories
            reviewItems = $v.reviewItems
            rowsAboveAnnualCost = [PSCustomObject][ordered]@{ baseline = $census.baseline.rowsAbove; candidate = $census.candidate.rowsAbove; newOnCandidate = (Get-SweepNewOnCandidate -Base $census.baseline.rowsAbove -Cand $census.candidate.rowsAbove) }
            breakdownAboveAnnualCost = [PSCustomObject][ordered]@{ baseline = $census.baseline.breakdownAbove; candidate = $census.candidate.breakdownAbove; newOnCandidate = $breakdownNew }
            tier1GuestNotAnnualCost = [PSCustomObject][ordered]@{ baseline = $census.baseline.tier1Guest; candidate = $census.candidate.tier1Guest; newOnCandidate = (Get-SweepNewOnCandidate -Base $census.baseline.tier1Guest -Cand $census.candidate.tier1Guest) }
            tier1BelowAnnualCost = [PSCustomObject][ordered]@{ baseline = $census.baseline.tier1Below; candidate = $census.candidate.tier1Below; newOnCandidate = $tier1BelowNew }
            tier1ZeroNoHatch = [PSCustomObject][ordered]@{ baseline = $census.baseline.tier1Zero; candidate = $census.candidate.tier1Zero; newOnCandidate = $tier1ZeroNew }
            changesOutsideTouched = $v.outside
            changesDownstream = $v.downstream
            scenarioErrors = [PSCustomObject][ordered]@{ baseline = $bErr; candidate = $cErr }
        }
        cofire = $cofire
        ledger = $ledger
    }
}

# ---------------------------------------------------------------------------------------------
# Markdown
# ---------------------------------------------------------------------------------------------
function Format-SweepList {
    param($Items)
    if (@($Items).Count -eq 0) { return 'none' }
    return (@($Items) -join ', ')
}

function Add-SweepClassTable {
    param([System.Collections.Generic.List[string]]$Out, [string]$Title, [object[]]$Moves, [object[]]$Classes, $Total, [int]$MaxRows)
    $Out.Add("## $Title ($(@($Moves).Count) seats, $((Format-SweepMoney ([decimal]$Total))) EUR)")
    $Out.Add('')
    if (@($Moves).Count -eq 0) { $Out.Add('No row moved.'); $Out.Add(''); return }
    $Out.Add('| Shape | Stack | Baseline | Candidate | Seats |')
    $Out.Add('|---|---|---|---|---|')
    $shown = 0
    foreach ($c in @($Classes)) {
        if ($shown -ge $MaxRows) { break }
        $Out.Add("| $($c.shape) | $($c.stack) | $((Format-SweepMoney ([decimal]$c.baseline))) | $((Format-SweepMoney ([decimal]$c.candidate))) | $($c.count) |")
        $shown++
    }
    if (@($Classes).Count -gt $shown) { $Out.Add(''); $Out.Add("... and $(@($Classes).Count - $shown) more classes (see the JSON).") }
    $Out.Add('')
}

function Add-SweepSeatList {
    param([System.Collections.Generic.List[string]]$Out, [string]$Title, [object[]]$Items, [scriptblock]$Line, [int]$MaxRows)
    if (@($Items).Count -eq 0) { return }
    $Out.Add("## $Title ($(@($Items).Count))")
    $Out.Add('')
    $shown = 0
    foreach ($i in @($Items)) { if ($shown -ge $MaxRows) { break }; $Out.Add('- ' + (& $Line $i)); $shown++ }
    if (@($Items).Count -gt $shown) { $Out.Add("- ... and $(@($Items).Count - $shown) more (see the JSON).") }
    $Out.Add('')
}

function Add-SweepLedgerSection {
    # The licence ledger in the markdown summary: both runs side by side, then what is new on the candidate, then the
    # candidate's own over-claims and shared claims by pattern (the inventory). A diff from before the ledger has none.
    param([System.Collections.Generic.List[string]]$Out, $Ledger, [int]$MaxRows)
    if ($null -eq $Ledger) { return }
    $b = $Ledger.baseline; $c = $Ledger.candidate
    $eur = { param($v) Format-SweepMoney ([decimal]$v) }
    $Out.Add('## Licence ledger (report only: it does not change the verdict)')
    $Out.Add('')
    $Out.Add('Per account and licence: the booked Tier 2 cards that name a licence (FlaggedSkus), grouped where they name a common one, against what those licences cost on the seat. A row with a Tier 1 card (any figure, 0 included) books that figure alone and is out of scope.')
    foreach ($side in @(@{ Name = 'baseline'; L = $b }, @{ Name = 'candidate'; L = $c })) {
        if (-not $side.L.pricesKnown -and $side.L.checkedRows -gt 0) { $Out.Add("- NOTE: the $($side.Name) run carries no licence prices (a run from before the ledger): its amount checks are skipped, its shared claims are still listed.") }
    }
    $Out.Add('')
    $Out.Add('| Measure | Baseline | Candidate | New on candidate |')
    $Out.Add('|---|---|---|---|')
    $Out.Add("| Rows checked (booked Tier 2, no Tier 1 card) | $($b.checkedRows) | $($c.checkedRows) | - |")
    $Out.Add("| Rows out of scope (a Tier 1 card books alone) | $($b.exemptTier1Rows) | $($c.exemptTier1Rows) | - |")
    $Out.Add("| Booked money attributed to a licence | $((& $eur $b.attributed)) ($($b.attributedPercent) %) | $((& $eur $c.attributed)) ($($c.attributedPercent) %) | - |")
    $Out.Add("| Booked money without FlaggedSkus (not attributable) | $((& $eur $b.unattributed)) | $((& $eur $c.unattributed)) | - |")
    $Out.Add("| Over-claims (a group books more than its licences cost) | $(@($b.overClaims).Count) | $(@($c.overClaims).Count) | $(@($Ledger.newOverClaims).Count) |")
    $Out.Add("| Shared claims within the price (review) | $(@($b.shared).Count) | $(@($c.shared).Count) | $(@($Ledger.newShared).Count) |")
    $Out.Add("| Cards naming a licence the seat does not hold | $(@($b.unheld).Count) | $(@($c.unheld).Count) | $(@($Ledger.newUnheld).Count) |")
    $Out.Add('')
    foreach ($block in @(
            @{ Title = 'Over-claims new on the candidate'; Patterns = $Ledger.newOverClaimPatterns; Items = $Ledger.newOverClaims }
            @{ Title = 'Shared claims new on the candidate (review)'; Patterns = $Ledger.newSharedPatterns; Items = $Ledger.newShared }
            @{ Title = 'Cards naming an unheld licence, new on the candidate'; Patterns = @(); Items = $Ledger.newUnheld }
            @{ Title = 'Inventory: over-claims on the candidate by pattern'; Patterns = $Ledger.candidateOverClaimPatterns; Items = @() }
            @{ Title = 'Inventory: shared claims on the candidate by pattern'; Patterns = $Ledger.candidateSharedPatterns; Items = @() })) {
        # A plain loop: Measure-Object -Sum over an empty list returns nothing, and .Sum on that throws under strict mode.
        $count = @($block.Items).Count
        if ($count -eq 0) { foreach ($p in @($block.Patterns)) { $count += [int]$p.count } }
        $Out.Add("### $($block.Title) ($count)")
        $Out.Add('')
        if ($count -eq 0) { $Out.Add('None.'); $Out.Add(''); continue }
        if (@($block.Patterns).Count -gt 0) {
            $Out.Add('| Pattern | Seats |')
            $Out.Add('|---|---|')
            $shownPatterns = 0
            foreach ($p in @($block.Patterns)) { if ($shownPatterns -ge $MaxRows) { break }; $Out.Add("| $($p.pattern) | $($p.count) |"); $shownPatterns++ }
            if (@($block.Patterns).Count -gt $shownPatterns) { $Out.Add("| ... and $(@($block.Patterns).Count - $shownPatterns) more pattern(s) (see the JSON) | |") }
            $Out.Add('')
        }
        if (@($block.Items).Count -gt 0) {
            $Out.Add('```')
            $shown = 0
            foreach ($i in @($block.Items)) { if ($shown -ge $MaxRows) { break }; $Out.Add($i.line); $shown++ }
            if (@($block.Items).Count -gt $shown) { $Out.Add("... and $(@($block.Items).Count - $shown) more (see the JSON).") }
            $Out.Add('```')
            $Out.Add('')
        }
    }
}

function Format-SeatSweepMarkdown {
    <#
    .SYNOPSIS
        Renders a Compare-SeatSweepRuns result as the markdown summary an implementer attaches
        to a PR: verdict, invariant table, touched files, row moves by class, recs by tag, the
        changes outside the touched scenarios, and the new co-fired pairs.
    .PARAMETER Diff
        The object Compare-SeatSweepRuns returned.
    .PARAMETER MaxRows
        Cap on every class or line list (the JSON keeps everything).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Diff,
        [Parameter()][int]$MaxRows = 40
    )
    $nl = [Environment]::NewLine
    $o = [System.Collections.Generic.List[string]]::new()
    $m = $Diff.meta
    $money = { param($v) Format-SweepMoney ([decimal]$v) }
    $o.Add("# Seat sweep -- $($m.baseline.label) vs $($m.candidate.label)")
    $o.Add('')
    $o.Add("- Baseline: ``$($m.baseline.root)`` ($($m.baseline.label)), $($m.baseline.seats) seats, $((& $money $m.baseline.elapsedSeconds)) s")
    $o.Add("- Candidate: ``$($m.candidate.root)`` ($($m.candidate.label)), $($m.candidate.seats) seats, $((& $money $m.candidate.elapsedSeconds)) s")
    $o.Add("- Compared $($Diff.seatsCompared) common seats: $($Diff.seatsEqual) identical, $($Diff.seatsDiffering) differing; $(@($Diff.seatsOnlyInBaseline).Count) only in the baseline, $(@($Diff.seatsOnlyInCandidate).Count) only in the candidate")
    $scope = @(Get-SweepProp $Diff 'scopeCensus' @())
    if ($scope.Count) {
        $o.Add("- Conditional Access controls compared on both trees including unchanged seats: $($scope.Count). See scopeCensus in seat-sweep.json for the paired claims, confidence and amounts.")
        $book = Get-SweepScopeForecast
        $digest = [string](Get-SweepProp $m.baseline 'scopeFingerprint')
        $notice = Get-SweepScopeOverrideNotice $book.references[$digest] $scope
        if ($notice) { $o.Add("- $notice") }
    } elseif (Get-SweepProp (Get-SweepProp $m.candidate 'grid') 'filtered' $false) {
        $o.Add('- 0 Conditional Access controls (filtered run).')
    }
    $o.Add("- Row savings total: $((& $money $Diff.rows.baselineTotal)) -> $((& $money $Diff.rows.candidateTotal)); compliance cost total: $((& $money $Diff.rows.complianceBaselineTotal)) -> $((& $money $Diff.rows.complianceCandidateTotal)); AnnualCost total: $((& $money $Diff.rows.annualBaselineTotal)) -> $((& $money $Diff.rows.annualCandidateTotal))")
    $o.Add("- Compared at $($m.comparedUtc), money tolerance $(([decimal]$m.tolerance).ToString('0.###', $script:SweepInvariant)) EUR")
    # A trait key a tree's [UserContext] does not declare was skipped by that tree's worker
    # (grid.unsupportedTraitKeys in the run JSON; the seat kept the class default there).
    foreach ($side in @(@{ Name = 'baseline'; Meta = $m.baseline }, @{ Name = 'candidate'; Meta = $m.candidate })) {
        $skipped = @(Get-SweepProp (Get-SweepProp $side.Meta 'grid' $null) 'unsupportedTraitKeys' @())
        if ($skipped.Count -gt 0) { $o.Add("- NOTE: the $($side.Name) tree's [UserContext] does not declare $($skipped -join ', ') -- those trait keys were skipped there and the property kept its class default") }
        # A tree from before SkuInventory.psm1's disabled-plan helpers had its seats with a plan
        # switched off resolved by the sweep's copy of that tree's inline code (above).
        $resolver = [string](Get-SweepProp (Get-SweepProp $side.Meta 'grid' $null) 'disabledPlanResolver' '')
        $offSeats = [int](Get-SweepProp (Get-SweepProp $side.Meta 'grid' $null) 'disabledPlanSeats' 0)
        if ($resolver -eq 'worker-copy' -and $offSeats -gt 0) { $o.Add("- NOTE: the $($side.Name) tree predates SkuInventory.psm1's disabled-plan helpers -- its $offSeats seat(s) with a plan switched off were resolved by the sweep's copy of that tree's inline code") }
    }
    $o.Add('')
    $inv = $Diff.invariants
    $o.Add("## Verdict: **$($inv.verdict)**")
    $o.Add('')
    foreach ($f in @($inv.failures)) { $o.Add("- FAIL: $f") }
    foreach ($a in @($inv.advisories)) { $o.Add("- ADVISORY: $a") }
    foreach ($r in @($inv.reviewItems)) { $o.Add("- REVIEW: $r") }
    if (@($inv.failures).Count -eq 0 -and @($inv.advisories).Count -eq 0 -and @($inv.reviewItems).Count -eq 0) { $o.Add('- Every invariant holds and nothing needs review.') }
    $o.Add('')
    $o.Add('| Invariant | Baseline | Candidate | New on candidate |')
    $o.Add('|---|---|---|---|')
    $o.Add("| Rows above AnnualCost | $(@($inv.rowsAboveAnnualCost.baseline).Count) | $(@($inv.rowsAboveAnnualCost.candidate).Count) | $(@($inv.rowsAboveAnnualCost.newOnCandidate).Count) |")
    $o.Add("| Savings Breakdown above AnnualCost | $(@($inv.breakdownAboveAnnualCost.baseline).Count) | $(@($inv.breakdownAboveAnnualCost.candidate).Count) | $(@($inv.breakdownAboveAnnualCost.newOnCandidate).Count) |")
    $o.Add("| Tier-1 GUEST_REVIEW figure != AnnualCost | $(@($inv.tier1GuestNotAnnualCost.baseline).Count) | $(@($inv.tier1GuestNotAnnualCost.candidate).Count) | $(@($inv.tier1GuestNotAnnualCost.newOnCandidate).Count) |")
    $o.Add("| Tier-1 figures below AnnualCost (other producers, review) | $(@($inv.tier1BelowAnnualCost.baseline).Count) | $(@($inv.tier1BelowAnnualCost.candidate).Count) | $(@($inv.tier1BelowAnnualCost.newOnCandidate).Count) |")
    $o.Add("| Tier-1 figures at zero without the hatch, on a seat that costs something (re-inflated by the row builder) | $(@($inv.tier1ZeroNoHatch.baseline).Count) | $(@($inv.tier1ZeroNoHatch.candidate).Count) | $(@($inv.tier1ZeroNoHatch.newOnCandidate).Count) |")
    $o.Add("| Scenario errors | $($inv.scenarioErrors.baseline) | $($inv.scenarioErrors.candidate) | - |")
    $o.Add("| Tags changed outside the touched scenarios | - | $(@($inv.changesOutsideTouched).Count) | - |")
    $o.Add("| Tags changed downstream of a touched scenario (review) | - | $(@($inv.changesDownstream).Count) | - |")
    $o.Add("| Co-fired removal-claim pairs | $($Diff.cofire.baselinePairs) | $($Diff.cofire.candidatePairs) | $(@($Diff.cofire.newPairs).Count) |")
    $o.Add('')
    $o.Add('## Touched files')
    $o.Add('')
    $t = $Diff.touched
    $o.Add("- Scenarios modified: $((Format-SweepList $t.scenarios.modified)); added: $((Format-SweepList $t.scenarios.added)); removed: $((Format-SweepList $t.scenarios.removed))")
    $o.Add("- Modules modified: $((Format-SweepList $t.modules.modified)); added: $((Format-SweepList $t.modules.added)); removed: $((Format-SweepList $t.modules.removed))")
    $o.Add("- Data files modified: $((Format-SweepList $t.data.modified)); added: $((Format-SweepList $t.data.added)); removed: $((Format-SweepList $t.data.removed))")
    $o.Add('')
    Add-SweepClassTable -Out $o -Title 'Rows higher' -Moves $Diff.rows.higher -Classes $Diff.rows.higherClasses -Total $Diff.rows.higherTotal -MaxRows $MaxRows
    Add-SweepClassTable -Out $o -Title 'Rows lower' -Moves $Diff.rows.lower -Classes $Diff.rows.lowerClasses -Total $Diff.rows.lowerTotal -MaxRows $MaxRows
    $o.Add("- Compliance cost higher on $(@($Diff.rows.complianceHigher).Count) seat(s), lower on $(@($Diff.rows.complianceLower).Count)")
    $o.Add("- Assessment Tier changed on $(@($Diff.rows.tierChanged).Count) seat(s); primary category changed on $(@($Diff.rows.primaryChanged).Count)")
    $o.Add("- Savings Breakdown changed on $(@($Diff.rows.breakdownChanged).Count) seat(s); All Tags changed on $(@($Diff.rows.allTagsChanged).Count)")
    $o.Add("- AnnualCost changed on $(@($Diff.rows.annualChanged).Count) seat(s) (a licence price moved)")
    $o.Add('')
    $o.Add("## Recs by tag ($(@($Diff.recs.added).Count) added, $(@($Diff.recs.removed).Count) removed, $(@($Diff.recs.changed).Count) changed)")
    $o.Add('')
    if (@($Diff.recs.byTag).Count -eq 0) {
        $o.Add('No rec was added, removed or changed.')
    } else {
        $o.Add('| Tag | Added | Removed | Changed | Fields changed | Owning scenario file(s) | File touched |')
        $o.Add('|---|---|---|---|---|---|---|')
        foreach ($e in @($Diff.recs.byTag)) {
            $o.Add("| $($e.tag) | $($e.added) | $($e.removed) | $($e.changed) | $((Format-SweepList $e.fieldsChanged)) | $((Format-SweepList $e.owners)) | $(if ($e.touched) { 'yes' } else { 'NO' }) |")
        }
    }
    $o.Add('')
    $o.Add("## Changes outside the touched scenarios ($(@($inv.changesOutsideTouched).Count))")
    $o.Add('')
    if (@($inv.changesOutsideTouched).Count -eq 0) { $o.Add('None.') }
    foreach ($e in @($inv.changesOutsideTouched)) {
        $o.Add("- $($e.tag) (owner: $((Format-SweepList $e.owners))): $($e.added) added, $($e.removed) removed, $($e.changed) changed$(if (@($e.fieldsChanged).Count -gt 0) { ' [' + (@($e.fieldsChanged) -join ', ') + ']' })")
    }
    $o.Add('')
    $o.Add("## Changes downstream of a touched scenario ($(@($inv.changesDownstream).Count))")
    $o.Add('')
    if (@($inv.changesDownstream).Count -eq 0) { $o.Add('None.') } else { $o.Add('These owners run after a touched scenario and read its results; the PR explains each cascade.'); $o.Add('') }
    foreach ($e in @($inv.changesDownstream)) {
        $o.Add("- $($e.tag) (owner: $((Format-SweepList $e.owners)); downstream of $((Format-SweepList $e.downstreamOf))): $($e.added) added, $($e.removed) removed, $($e.changed) changed$(if (@($e.fieldsChanged).Count -gt 0) { ' [' + (@($e.fieldsChanged) -join ', ') + ']' })")
    }
    $o.Add('')
    $o.Add("## Co-fired removal claims new on the candidate ($(@($Diff.cofire.newPairs).Count) pairs, $(@($Diff.cofire.newPairKeys).Count) keys)")
    $o.Add('')
    if (@($Diff.cofire.newPairs).Count -eq 0) {
        $o.Add('None.')
    } else {
        $o.Add('| Pair | Seats |')
        $o.Add('|---|---|')
        foreach ($k in @($Diff.cofire.newPairKeys)) { $o.Add("| $($k.key) | $($k.count) |") }
        $o.Add('')
        $o.Add('```')
        $shown = 0
        foreach ($line in @($Diff.cofire.newPairs)) { if ($shown -ge $MaxRows) { break }; $o.Add($line); $shown++ }
        if (@($Diff.cofire.newPairs).Count -gt $shown) { $o.Add("... and $(@($Diff.cofire.newPairs).Count - $shown) more (see the JSON).") }
        $o.Add('```')
    }
    if (@($Diff.cofire.removedPairs).Count -gt 0) { $o.Add(''); $o.Add("$(@($Diff.cofire.removedPairs).Count) pair(s) present on the baseline are gone on the candidate (see the JSON).") }
    $o.Add('')
    Add-SweepLedgerSection -Out $o -Ledger (Get-SweepProp $Diff 'ledger' $null) -MaxRows $MaxRows
    Add-SweepSeatList -Out $o -Title 'Candidate rows above AnnualCost' -Items $inv.rowsAboveAnnualCost.candidate -MaxRows $MaxRows -Line { param($i) "$($i.seat): row $((Format-SweepMoney ([decimal]$i.rowSav))) on AnnualCost $((Format-SweepMoney ([decimal]$i.annual)))$(if ((Get-SweepNumber (Get-SweepProp -Object $i -Name 'claimed' -Default 0)) -gt 0) { " + claimed $((Format-SweepMoney ([decimal]$i.claimed)))" })" }
    Add-SweepSeatList -Out $o -Title 'Tier-1 GUEST_REVIEW figures on the candidate that are not the AnnualCost' -Items $inv.tier1GuestNotAnnualCost.candidate -MaxRows $MaxRows -Line { param($i) "$($i.seat): $((Format-SweepMoney ([decimal]$i.savings))) on AnnualCost $((Format-SweepMoney ([decimal]$i.annual)))" }
    Add-SweepSeatList -Out $o -Title 'Savings Breakdown newly over-summing the AnnualCost' -Items $inv.breakdownAboveAnnualCost.newOnCandidate -MaxRows $MaxRows -Line { param($i) "$($i.seat): slices sum to $((Format-SweepMoney ([decimal]$i.breakdownSum))) on AnnualCost $((Format-SweepMoney ([decimal]$i.annual)))$(if ((Get-SweepNumber (Get-SweepProp -Object $i -Name 'claimed' -Default 0)) -gt 0) { " + claimed $((Format-SweepMoney ([decimal]$i.claimed)))" })" }
    Add-SweepSeatList -Out $o -Title 'Tier-1 figures below AnnualCost newly on the candidate' -Items $inv.tier1BelowAnnualCost.newOnCandidate -MaxRows $MaxRows -Line { param($i) "$($i.seat): $($i.tag) $((Format-SweepMoney ([decimal]$i.savings))) on AnnualCost $((Format-SweepMoney ([decimal]$i.annual)))" }
    Add-SweepSeatList -Out $o -Title 'Tier-1 figures at zero without the hatch, newly on the candidate' -Items $inv.tier1ZeroNoHatch.newOnCandidate -MaxRows $MaxRows -Line { param($i) "$($i.seat): $($i.tag) books 0 on AnnualCost $((Format-SweepMoney ([decimal]$i.annual))) -- the row reads the full cost" }
    Add-SweepSeatList -Out $o -Title 'Seats only in the baseline' -Items $Diff.seatsOnlyInBaseline -MaxRows $MaxRows -Line { param($i) "$i" }
    Add-SweepSeatList -Out $o -Title 'Seats only in the candidate' -Items $Diff.seatsOnlyInCandidate -MaxRows $MaxRows -Line { param($i) "$i" }
    return ($o -join $nl) + $nl
}

# -- the gate a pull request is held to (.github/workflows/seat-sweep.yml) --
# The sweep's result as actions for whoever implements the pull request, a coding session included: what must be fixed
# before the merge (errors), what must be fixed or explained in the pull request (warnings), and what the pull request
# moved (notices). An error fails the check:
#   * every invariant failure (the verdict's FAIL lines);
#   * every ledger over-claim new on the candidate: two or more booked cards claiming more than the licence they name costs;
#   * every card new on the candidate that names a licence the seat does not hold.
# The ledger stays out of the verdict (the comparator reports it); it is this gate that holds a pull request to it.
# Warnings: the verdict's advisories and review items, and every shared claim new on the candidate (within the price,
# correct for an increment or a netting card, a defect for two alternatives: the pull request says which). Notices: rows
# higher and lower, which a money change moves on purpose and the pull request explains. Each list shows at most MaxItems
# lines and says how many more there are; the JSON report holds them all.
# The frozen C6 forecast is independent of the run being judged. Card columns are
# priority, tag, tier, confidence, savings, compliance, claim, primary target and target metadata.
# For an intentional change pin the prior tree's digest in references and
# record its old rows in overrides. The candidate always uses current.
# Unchanged rows share current, with legacy taking precedence for trees
# predating scope evidence. A revision override supersedes both defaults.
function Get-SweepScopeForecast {
    $path = Join-Path $PSScriptRoot 'SeatSweep.Scope.json'
    Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable -ErrorAction Stop
}

# Report only the approved exceptions actually reached by this run. A
# filtered replay must not imply that it checked the entire reference.
function Get-SweepScopeOverrideNotice {
    param($Reference, $Pairs)
    if ($null -eq $Reference -or -not $Reference.overrides.Count) { return }
    $used = @(foreach ($pair in $Pairs) {
        $shape = [string](Get-SweepProp $pair 'shape')
        if ($Reference.overrides.Contains($shape)) { $shape }
    })
    if ($used.Count) {
        "Baseline forecast overrides for $($Reference.commit) ($($used.Count)) - $(($used | Sort-Object) -join ', ')"
    }
}

function Get-SweepScopeMismatch {
    param($Pair,$Expected,$Reference)
    if ($null -eq $Expected) { return 'unknown shape' }
    if ($Pair.stack -cne $Expected.stack) { return 'stack' }
    if ((ConvertTo-Json -InputObject $Pair.shared -Compress) -cne
        (ConvertTo-Json -InputObject $Expected.shared -Compress)) { return 'shared inputs' }
    $fields = 'priority','tag','tier','confidence','savings','compliance','claim','target','targetMetadata'
    foreach ($side in 'baseline','candidate') {
        $actual = $Pair.$side
        $forecast = $Expected.current
        $states = $Expected.states
        if ($side -eq 'baseline' -and $null -ne $Reference) {
            if ($Reference.legacy) {
                $states = @()
                if ($Expected.Contains('legacy')) { $forecast = $Expected.legacy }
            }
            if ($Reference.overrides.Contains($Pair.shape)) {
                $forecast = $Reference.overrides[$Pair.shape]
                if ($forecast.Contains('states')) { $states = $forecast.states }
            }
        }
        if ((ConvertTo-Json -InputObject $actual.states -Compress) -cne
            (ConvertTo-Json -InputObject $states -Compress)) { return "$side states" }
        foreach ($field in 'savings','compliance') {
            if ($actual.$field -isnot [ValueType] -or $actual.$field -is [bool] -or [decimal]$actual.$field -ne [decimal]$forecast.$field) { return "$side $field" }
        }
        if ($null -eq $actual.cards -or $actual.cards.Count -ne $forecast.cards.Count) { return "$side card count" }
        for ($i=0; $i -lt $forecast.cards.Count; $i++) {
            $card = $actual.cards[$i]
            $values = $forecast.cards[$i]
            if ($values.Count -ne $fields.Count) { return "$side incomplete card forecast" }
            for ($j=0; $j -lt $fields.Count; $j++) {
                $key = $fields[$j]
                if ($key -eq 'targetMetadata') {
                    # Compare keys independently of JSON object order. Preserve
                    # the order and cardinality of ExchangeTargetSkus, even one SKU.
                    $metadata = Get-SweepProp $card $key
                    $expectedTargets = $values[$j]
                    $reason = "$side card $i targetMetadata"
                    if (($metadata -isnot [Collections.IDictionary] -and $metadata -isnot [pscustomobject]) -or
                        $expectedTargets -isnot [Collections.IDictionary]) { return $reason }
                    $targets = ConvertTo-SweepMap $metadata
                    if ($targets.Count -ne $expectedTargets.Count) { return $reason }
                    foreach ($name in $expectedTargets.Keys) {
                        if ($name -cnotin $targets.Keys -or
                            (ConvertTo-Json -InputObject $targets[$name] -Compress) -cne
                            (ConvertTo-Json -InputObject $expectedTargets[$name] -Compress)) { return "$reason $name" }
                    }
                    continue
                }
                $v = $card.$key
                if ($null -eq $v) { return "$side card $i missing $key" }
                if ($key -in 'savings','compliance','priority','tier') {
                    if ($v -isnot [ValueType] -or $v -is [bool] -or [decimal]$v -ne [decimal]$values[$j]) { return "$side card $i $key" }
                } elseif ($v -isnot [string] -or $v -cne $values[$j]) { return "$side card $i $key" }
            }
        }
    }
}

function Get-SeatSweepGate {
    param([Parameter(Mandatory)]$Diff, [int]$MaxItems = 20)
    $errors = [System.Collections.Generic.List[string]]::new()
    $warnings = [System.Collections.Generic.List[string]]::new()
    $notices = [System.Collections.Generic.List[string]]::new()
    # Also verify a reloaded report, where the per-tree runs are unavailable.
    $meta = Get-SweepProp $Diff 'meta'
    $candidateGrid = Get-SweepProp (Get-SweepProp $meta 'candidate') 'grid'
    $required = [int](Get-SweepProp $candidateGrid 'scopeSeats' 0)
    $pairs = @(Get-SweepProp $Diff 'scopeCensus' @())
    $full = (Get-SweepProp $candidateGrid 'filtered') -eq $false
    if ($required -or $pairs.Count -or $full) {
        $baselineGrid = Get-SweepProp (Get-SweepProp $meta 'baseline') 'grid'
        $legacy = @(Get-SweepProp $baselineGrid 'unsupportedTraitKeys' @()) -contains 'scope.CaScopeEvidence'
        $book = Get-SweepScopeForecast
        $forecast = $book.controls
        $digest = [string](Get-SweepProp (Get-SweepProp $meta 'baseline') 'scopeFingerprint')
        $reference = $book.references[$digest]
        if ($digest -cnotmatch '^[0-9a-f]{64}$') {
            $errors.Add('Missing or invalid policy baseline fingerprint. Regenerate the report.')
        } elseif ($legacy -and $null -eq $reference) {
            $errors.Add("Unrecognized legacy policy baseline $digest. Review and pin its forecast.")
        } elseif ($null -ne $reference -and $reference.legacy -ne $legacy) {
            $errors.Add('Policy baseline schema differs from its pinned forecast.')
        }
        if ($full -and $required -ne $forecast.Count) { $errors.Add("Full grid requires $($forecast.Count) Conditional Access controls") }
        $notice = Get-SweepScopeOverrideNotice $reference $pairs
        if ($notice) { $notices.Add($notice) }
        $seen = [Collections.Generic.HashSet[string]]::new()
        foreach ($pair in $pairs) {
            $name = [string](Get-SweepProp $pair 'shape')
            if (-not $name -or -not $seen.Add($name)) {
                $errors.Add('Invalid or duplicate Conditional Access control in scopeCensus')
                break
            }
            try { $problem = Get-SweepScopeMismatch $pair $forecast[$name] $reference }
            catch { $problem = 'missing or malformed evidence' }
            if ($problem) { $errors.Add("Conditional Access forecast mismatch on $name ($problem)") }
        }
        if ($seen.Count -ne $required) { $errors.Add("Expected $required Conditional Access controls, found $($seen.Count)") }
    }
    $scopeFailed = $errors.Count -gt 0
    $inv = Get-SweepProp $Diff 'invariants' $null
    $ledger = Get-SweepProp $Diff 'ledger' $null
    $addItems = {
        param($List, [object[]]$Items, [string]$Head)
        $all = @($Items | Where-Object { $null -ne $_ })
        if ($all.Count -eq 0) { return }
        $List.Add("$Head ($($all.Count)):")
        $shown = 0
        foreach ($i in $all) {
            if ($shown -ge $MaxItems) { break }
            $text = Get-SweepProp $i 'line' $null
            if ($null -eq $text) { $text = [string]$i }
            $List.Add("  $text"); $shown++
        }
        if ($all.Count -gt $shown) { $List.Add("  ... and $($all.Count - $shown) more (seat-sweep.json)") }
    }
    foreach ($f in @(Get-SweepProp $inv 'failures' @())) { if ($null -ne $f) { $errors.Add("Invariant failure: $f") } }
    & $addItems $errors @(Get-SweepProp $ledger 'newOverClaims' @()) 'New licence over-claims: two or more booked cards claim more than the licence they name costs'
    & $addItems $errors @(Get-SweepProp $ledger 'newUnheld' @()) 'New cards naming a licence the seat does not hold'
    foreach ($a in @(Get-SweepProp $inv 'advisories' @())) { if ($null -ne $a) { $warnings.Add("Advisory: $a") } }
    foreach ($r in @(Get-SweepProp $inv 'reviewItems' @())) { if ($null -ne $r) { $warnings.Add("Review: $r") } }
    & $addItems $warnings @(Get-SweepProp $ledger 'newShared' @()) 'New shared licence claims within the price (an increment or a netting card is correct, two alternatives are a defect)'
    $rows = Get-SweepProp $Diff 'rows' $null
    $higher = @(Get-SweepProp $rows 'higher' @()).Count; $lower = @(Get-SweepProp $rows 'lower' @()).Count
    if ($higher -gt 0 -or $lower -gt 0) {
        $notices.Add(('Rows moved: {0} higher (+{1}), {2} lower ({3}); explain them in the pull request' -f $higher,
            (Format-SweepMoney ([decimal](Get-SweepNumber (Get-SweepProp $rows 'higherTotal' 0)))), $lower,
            (Format-SweepMoney ([decimal](Get-SweepNumber (Get-SweepProp $rows 'lowerTotal' 0))))))
    }
    return [PSCustomObject][ordered]@{
        failed = ($errors.Count -gt 0)
        verdict = if ($scopeFailed) { 'FAIL' } else { [string](Get-SweepProp $inv 'verdict' '') }
        errors = $errors.ToArray(); warnings = $warnings.ToArray(); notices = $notices.ToArray()
    }
}

# These controls are sparse. Do not cross each role state with every stack.
function Get-SweepScopeMatrix {
    param([hashtable]$Grid, [array]$Shapes, [array]$Stacks, [array]$Families, [array]$Pstn)
    $cases = @{}
    # A filtered core run never silently picks up an extra control.
    if (-not $Shapes -and ($Stacks -or $Families -or ($null -ne $Pstn -and $Pstn.Count))) { return $cases }
    if (-not $Grid.ContainsKey('ScopeProfiles')) { return $cases }
    foreach ($name in $Grid.ScopeProfiles.Keys) {
        $spec = $Grid.ScopeProfiles[$name]
        if ($Stacks -and $spec.Stack -notin $Stacks) { continue }
        $modes = foreach ($set in $spec.Sets) { $Grid.ScopeSets[$set] }
        foreach ($mode in $modes) {
            $shape = "scope-$name-$mode"
            $traits = @('exchangeRows','archiveConfirmedAbsent','scopeDefaults') + $spec.Traits.Split(' ') + $Grid.ScopeModes[$mode].Split(' ')
            foreach ($trait in $traits) {
                if (-not $Grid.Traits.ContainsKey($trait)) { throw "Unknown scope trait on $shape" }
            }
            $family = if ($spec['Family']) { $spec.Family } else { 'Enterprise' }
            if ($Shapes -and $shape -notin $Shapes) { continue }
            if ($Families -and $family -notin $Families) { continue }
            if ($null -ne $Pstn -and $Pstn.Count -and $true -notin $Pstn) { continue }
            $cases.Add($shape, @{ Family=$family; Stack=$spec.Stack; Traits=$traits; Mode=$mode; Profile=$name })
        }
    }
    if (-not $Shapes -and $cases.Count -ne $Grid.ScopeCount) { throw 'Incomplete policy control grid' }
    return $cases
}

Export-ModuleMember -Function Get-SweepScopeMatrix, Compare-SeatSweepRuns, Format-SeatSweepMarkdown, Merge-SeatSweepSlices, Get-SeatSweepGate, Get-SweepFileHash, Get-SweepLegacyPlanNameToStringIdMap, Get-SweepLegacyDisabledPlanSet
