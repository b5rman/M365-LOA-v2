# SeatSweep.Compare.psm1 -- the comparator behind tools/Invoke-SeatSweep.ps1.
#
# Pure functions over two worker runs (the JSON tools/SeatSweep.Worker.ps1 emits, loaded or
# built in memory): Compare-SeatSweepRuns classifies every difference between a baseline tree
# and a candidate tree, Format-SeatSweepMarkdown renders the classification as the summary an
# implementer attaches to a PR. Nothing here touches a tree, a module or a scenario -- that is
# the worker's job -- so the whole classification is unit-testable on hand-built runs
# (tests/SeatSweep.Tests.ps1).
#
# What counts as what:
#   FAIL     a candidate row books more than its AnnualCost; a Tier-1 GUEST_REVIEW figure that
#            is not the AnnualCost; a scenario that threw on the candidate; a rec added, removed
#            or changed whose owning scenario file did not change between the trees (advisory
#            instead when a shared module or data file changed, because then any scenario may
#            legitimately move).
#   REVIEW   a Savings Breakdown that newly over-sums the AnnualCost (the row cap resolves it,
#            but it is a second figure on one licence); a removal claim newly co-fired beside a
#            booked card, printed in the same-seat matrix guard's own offender line format --
#            the guard's allow-list decides, this only shows the implementer every new pair.
# Money compares within -Tolerance (0.005 EUR by default) so a re-rounded figure is not a move.
#
# PowerShell note, load-bearing throughout: a function or scriptblock RETURN unrolls a
# one-element array into a scalar and an empty one into $null, and a scalar has no .Count under
# strict mode. Every array-returning site below uses the unary comma (`return , $array`), and
# no caller wraps such a call in @() -- that would nest the array instead.

Set-StrictMode -Version Latest

$script:SweepRecFields = @('tier', 'savings', 'confidence', 'priority', 'flaggedSkus', 'hatch', 'complianceCost', 'category', 'textHash')
$script:SweepMoneyFields = @('savings', 'complianceCost')
$script:SweepInvariant = [System.Globalization.CultureInfo]::InvariantCulture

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
    # Recs keyed 'TAG#n' -- the n-th rec carrying that tag on the seat, in emission order -- so
    # two recs with one tag (110's CA and MDO cards, say) stay distinguishable across runs.
    param($Seat)
    $ordinal = @{}
    $entries = [System.Collections.Generic.List[object]]::new()
    foreach ($r in @(Get-SweepProp $Seat 'recs' @())) {
        $tag = [string](Get-SweepProp $r 'tag' '')
        if (-not $ordinal.ContainsKey($tag)) { $ordinal[$tag] = 0 }
        $ordinal[$tag]++
        $entries.Add([PSCustomObject]@{ key = "$tag#$($ordinal[$tag])"; tag = $tag; rec = $r })
    }
    return , $entries.ToArray()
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
# Touched files
# ---------------------------------------------------------------------------------------------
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

function Get-SweepSeatDiffs {
    # Every per-seat difference over the common seats: row moves (savings and compliance),
    # tier / primary / breakdown / All Tags changes, and recs added / removed / changed.
    param($BaselineMap, $CandidateMap, [string[]]$Common, [decimal]$Tolerance)
    $d = @{}
    foreach ($n in @('higher', 'lower', 'compHigher', 'compLower', 'tierChanged', 'primaryChanged', 'breakdownChanged', 'allTagsChanged', 'recAdded', 'recRemoved', 'recChanged')) {
        $d[$n] = [System.Collections.Generic.List[object]]::new()
    }
    $d.seatsDiffering = 0
    $d.baselineTotal = [decimal]0; $d.candidateTotal = [decimal]0; $d.compBaselineTotal = [decimal]0; $d.compCandidateTotal = [decimal]0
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
        if (($cRow - $bRow) -gt $Tolerance) { $d.higher.Add((New-SweepMove -Seat $c -Id $id -Baseline $bRow -Candidate $cRow)); $differs = $true }
        elseif (($bRow - $cRow) -gt $Tolerance) { $d.lower.Add((New-SweepMove -Seat $c -Id $id -Baseline $bRow -Candidate $cRow)); $differs = $true }
        $bComp = Get-SweepNumber (Get-SweepProp $b 'rowComp' 0); $cComp = Get-SweepNumber (Get-SweepProp $c 'rowComp' 0)
        $d.compBaselineTotal += $bComp; $d.compCandidateTotal += $cComp
        if (($cComp - $bComp) -gt $Tolerance) { $d.compHigher.Add((New-SweepMove -Seat $c -Id $id -Baseline $bComp -Candidate $cComp)); $differs = $true }
        elseif (($bComp - $cComp) -gt $Tolerance) { $d.compLower.Add((New-SweepMove -Seat $c -Id $id -Baseline $bComp -Candidate $cComp)); $differs = $true }
        if (& $stringChange 'tierChanged' 'tier' $b $c $id) { $differs = $true }
        if (& $stringChange 'primaryChanged' 'primary' $b $c $id) { $differs = $true }
        if (& $stringChange 'breakdownChanged' 'breakdown' $b $c $id) { $differs = $true }
        if (& $stringChange 'allTagsChanged' 'allTags' $b $c $id) { $differs = $true }

        $bRecs = @{}; foreach ($e in (Get-SweepRecEntries $b)) { $bRecs[$e.key] = $e }
        $cRecs = @{}; foreach ($e in (Get-SweepRecEntries $c)) { $cRecs[$e.key] = $e }
        foreach ($k in ($cRecs.Keys | Sort-Object)) {
            $snapC = Get-SweepRecSnapshot $cRecs[$k].rec
            if (-not $bRecs.ContainsKey($k)) {
                $d.recAdded.Add([PSCustomObject]@{ seat = $id; key = $k; tag = $snapC.tag; candidate = $snapC }); $differs = $true
                continue
            }
            $snapB = Get-SweepRecSnapshot $bRecs[$k].rec
            $fields = Get-SweepChangedFields -A $snapB -B $snapC -Tolerance $Tolerance
            if ($fields.Count -gt 0) {
                $d.recChanged.Add([PSCustomObject]@{ seat = $id; key = $k; tag = $snapC.tag; fields = $fields; baseline = $snapB; candidate = $snapC }); $differs = $true
            }
        }
        foreach ($k in ($bRecs.Keys | Sort-Object)) {
            if (-not $cRecs.ContainsKey($k)) {
                $snapB = Get-SweepRecSnapshot $bRecs[$k].rec
                $d.recRemoved.Add([PSCustomObject]@{ seat = $id; key = $k; tag = $snapB.tag; baseline = $snapB }); $differs = $true
            }
        }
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

function Get-SweepByTag {
    param($SeatDiffs, $Baseline, $Candidate, [System.Collections.Generic.HashSet[string]]$TouchedScenarios)
    $owners = Get-SweepTagOwners -Baseline $Baseline -Candidate $Candidate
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
        $list.Add([PSCustomObject]@{ tag = $tag; added = $e.added; removed = $e.removed; changed = $e.changed; fieldsChanged = (Get-SweepSortedStrings $e.fieldsChanged); owners = $own; touched = $isTouched })
    }
    return , $list.ToArray()
}

# ---------------------------------------------------------------------------------------------
# Invariants, co-fire pairs, verdict
# ---------------------------------------------------------------------------------------------
function Get-SweepInvariantCensus {
    # One run's violations: rows above the AnnualCost, breakdowns over-summing it, Tier-1
    # GUEST_REVIEW figures that are not it.
    param($SeatMap, [decimal]$Tolerance)
    $rows = [System.Collections.Generic.List[object]]::new()
    $breakdown = [System.Collections.Generic.List[object]]::new()
    $guest = [System.Collections.Generic.List[object]]::new()
    foreach ($id in ($SeatMap.Keys | Sort-Object)) {
        $s = $SeatMap[$id]
        $annual = Get-SweepNumber (Get-SweepProp $s 'annual' 0)
        $row = Get-SweepNumber (Get-SweepProp $s 'rowSav' 0)
        if ($row -gt ($annual + $Tolerance)) { $rows.Add([PSCustomObject]@{ seat = $id; rowSav = $row; annual = $annual }) }
        $sum = [decimal]0
        foreach ($r in @(Get-SweepProp $s 'recs' @())) {
            $sav = Get-SweepNumber (Get-SweepProp $r 'savings' 0)
            if ($sav -gt 0) { $sum += $sav }
            $tag = [string](Get-SweepProp $r 'tag' '')
            $tier = [int](Get-SweepNumber (Get-SweepProp $r 'tier' 0))
            if ($tag -ceq 'GUEST_REVIEW' -and $tier -eq 1 -and $sav -gt 0 -and [math]::Abs($sav - $annual) -gt $Tolerance) {
                $guest.Add([PSCustomObject]@{ seat = $id; savings = $sav; annual = $annual })
            }
        }
        if ($sum -gt ($annual + $Tolerance)) { $breakdown.Add([PSCustomObject]@{ seat = $id; breakdownSum = $sum; annual = $annual }) }
    }
    return @{ rowsAbove = $rows.ToArray(); breakdownAbove = $breakdown.ToArray(); tier1Guest = $guest.ToArray() }
}

function Get-SweepNewOnCandidate {
    param([object[]]$Base, [object[]]$Cand)
    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($x in $Base) { [void]$seen.Add([string]$x.seat) }
    return , @($Cand | Where-Object { -not $seen.Contains([string]$_.seat) })
}

function Get-SweepCofire {
    # Every (removal claim -> booked card) pair on every seat of one run, in the matrix guard's
    # line format: '<seat>: A -> B (<A savings> beside <B savings> P<B priority>)'. A claim is a
    # removal-tag rec with Savings > 0 OR the right-size hatch stamped (the guard's own
    # admission rule); the money side is every other rec with Savings > 0. Keyed by seat + pair
    # so a pair that merely changed its figures is not "new".
    param($Run, [string[]]$RemovalTags)
    $removal = [System.Collections.Generic.HashSet[string]]::new([string[]]$RemovalTags, [StringComparer]::OrdinalIgnoreCase)
    $byPair = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
    foreach ($seat in @(Get-SweepProp $Run 'seats' @())) {
        $id = [string](Get-SweepProp $seat 'seat' '')
        $entries = Get-SweepRecEntries $seat
        $claims = @($entries | Where-Object {
            $removal.Contains($_.tag) -and
            ((Get-SweepNumber (Get-SweepProp $_.rec 'savings' 0)) -gt 0 -or -not [string]::IsNullOrEmpty([string](Get-SweepProp $_.rec 'hatch' '')))
        })
        if ($claims.Count -eq 0) { continue }
        $money = @($entries | Where-Object { (Get-SweepNumber (Get-SweepProp $_.rec 'savings' 0)) -gt 0 })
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
    param($Baseline, $Candidate, [string[]]$RemovalTags)
    $bPairs = Get-SweepCofire -Run $Baseline -RemovalTags $RemovalTags
    $cPairs = Get-SweepCofire -Run $Candidate -RemovalTags $RemovalTags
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

function Get-SweepVerdict {
    # FAIL / ADVISORY / REVIEW lines from the census, the per-tag attribution and the pairs.
    param($Census, [object[]]$ByTag, $Touched, [int]$OnlyBaseline, [int]$OnlyCandidate, [int]$Common, $Cofire, [int]$BaselineErrors, [int]$CandidateErrors, [object[]]$BreakdownNew)
    $failures = [System.Collections.Generic.List[string]]::new()
    $advisories = [System.Collections.Generic.List[string]]::new()
    $review = [System.Collections.Generic.List[string]]::new()
    $ra = @($Census.candidate.rowsAbove); if ($ra.Count -gt 0) { $failures.Add("$($ra.Count) candidate row(s) book more than the AnnualCost") }
    $tg = @($Census.candidate.tier1Guest); if ($tg.Count -gt 0) { $failures.Add("$($tg.Count) Tier-1 GUEST_REVIEW figure(s) on the candidate are not the AnnualCost") }
    if ($CandidateErrors -gt 0) { $failures.Add("$CandidateErrors scenario error(s) on the candidate run (a scenario threw; see the worker log)") }
    $outside = @($ByTag | Where-Object { -not $_.touched -and ($_.added + $_.removed + $_.changed) -gt 0 })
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
    if (@($Cofire.newPairs).Count -gt 0) { $review.Add("$(@($Cofire.newPairs).Count) removal-claim pair(s) newly co-fired on the candidate ($(@($Cofire.newPairKeys).Count) pair key(s))") }
    if ($BaselineErrors -gt 0) { $advisories.Add("$BaselineErrors scenario error(s) on the BASELINE run") }
    return @{
        verdict = $(if ($failures.Count -eq 0) { 'PASS' } else { 'FAIL' })
        failures = $failures.ToArray(); advisories = $advisories.ToArray(); reviewItems = $review.ToArray()
        outside = @($outside | ForEach-Object { [PSCustomObject]@{ tag = $_.tag; owners = $_.owners; added = $_.added; removed = $_.removed; changed = $_.changed; fieldsChanged = $_.fieldsChanged } })
    }
}

function Get-SweepRunMeta {
    param($Run)
    return [PSCustomObject][ordered]@{
        label = [string](Get-SweepProp $Run 'label' ''); root = [string](Get-SweepProp $Run 'root' '')
        seats = @(Get-SweepProp $Run 'seats' @()).Count
        elapsedSeconds = (Get-SweepNumber (Get-SweepProp $Run 'elapsedSeconds' 0))
        scenarioErrors = [int](Get-SweepNumber (Get-SweepProp $Run 'scenarioErrors' 0))
        generatedUtc = [string](Get-SweepProp $Run 'generatedUtc' '')
        grid = (Get-SweepProp $Run 'grid' $null)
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
        Differing, rows, recs, invariants (verdict/failures/advisories/reviewItems), cofire.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Baseline,
        [Parameter(Mandatory)]$Candidate,
        [Parameter()][string[]]$RemovalTags = @(),
        [Parameter()][decimal]$Tolerance = 0.005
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
    $d = Get-SweepSeatDiffs -BaselineMap $bSeats -CandidateMap $cSeats -Common $commonSorted -Tolerance $Tolerance
    $byTag = Get-SweepByTag -SeatDiffs $d -Baseline $Baseline -Candidate $Candidate -TouchedScenarios $touched.scenarioSet
    $census = @{
        baseline = (Get-SweepInvariantCensus -SeatMap $bSeats -Tolerance $Tolerance)
        candidate = (Get-SweepInvariantCensus -SeatMap $cSeats -Tolerance $Tolerance)
    }
    $breakdownNew = Get-SweepNewOnCandidate -Base $census.baseline.breakdownAbove -Cand $census.candidate.breakdownAbove
    $cofire = Get-SweepCofireDiff -Baseline $Baseline -Candidate $Candidate -RemovalTags $RemovalTags
    $bErr = [int](Get-SweepNumber (Get-SweepProp $Baseline 'scenarioErrors' 0))
    $cErr = [int](Get-SweepNumber (Get-SweepProp $Candidate 'scenarioErrors' 0))
    $v = Get-SweepVerdict -Census $census -ByTag $byTag -Touched $touched -OnlyBaseline $onlyB.Count -OnlyCandidate $onlyC.Count -Common $common.Count `
        -Cofire $cofire -BaselineErrors $bErr -CandidateErrors $cErr -BreakdownNew $breakdownNew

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
            changesOutsideTouched = $v.outside
            scenarioErrors = [PSCustomObject][ordered]@{ baseline = $bErr; candidate = $cErr }
        }
        cofire = $cofire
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
    $o.Add("- Row savings total: $((& $money $Diff.rows.baselineTotal)) -> $((& $money $Diff.rows.candidateTotal)); compliance cost total: $((& $money $Diff.rows.complianceBaselineTotal)) -> $((& $money $Diff.rows.complianceCandidateTotal))")
    $o.Add("- Compared at $($m.comparedUtc), money tolerance $(([decimal]$m.tolerance).ToString('0.###', $script:SweepInvariant)) EUR")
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
    $o.Add("| Scenario errors | $($inv.scenarioErrors.baseline) | $($inv.scenarioErrors.candidate) | - |")
    $o.Add("| Tags changed outside the touched scenarios | - | $(@($inv.changesOutsideTouched).Count) | - |")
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
    Add-SweepSeatList -Out $o -Title 'Candidate rows above AnnualCost' -Items $inv.rowsAboveAnnualCost.candidate -MaxRows $MaxRows -Line { param($i) "$($i.seat): row $((Format-SweepMoney ([decimal]$i.rowSav))) on AnnualCost $((Format-SweepMoney ([decimal]$i.annual)))" }
    Add-SweepSeatList -Out $o -Title 'Tier-1 GUEST_REVIEW figures on the candidate that are not the AnnualCost' -Items $inv.tier1GuestNotAnnualCost.candidate -MaxRows $MaxRows -Line { param($i) "$($i.seat): $((Format-SweepMoney ([decimal]$i.savings))) on AnnualCost $((Format-SweepMoney ([decimal]$i.annual)))" }
    Add-SweepSeatList -Out $o -Title 'Savings Breakdown newly over-summing the AnnualCost' -Items $inv.breakdownAboveAnnualCost.newOnCandidate -MaxRows $MaxRows -Line { param($i) "$($i.seat): slices sum to $((Format-SweepMoney ([decimal]$i.breakdownSum))) on AnnualCost $((Format-SweepMoney ([decimal]$i.annual)))" }
    Add-SweepSeatList -Out $o -Title 'Seats only in the baseline' -Items $Diff.seatsOnlyInBaseline -MaxRows $MaxRows -Line { param($i) "$i" }
    Add-SweepSeatList -Out $o -Title 'Seats only in the candidate' -Items $Diff.seatsOnlyInCandidate -MaxRows $MaxRows -Line { param($i) "$i" }
    return ($o -join $nl) + $nl
}

Export-ModuleMember -Function Compare-SeatSweepRuns, Format-SeatSweepMarkdown
