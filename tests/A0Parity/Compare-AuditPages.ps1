# Run Replay.ps1 in each tree in its own PowerShell 7.7 process. Copy the
# harness to the same relative path on the reference tree before running.
param([Parameter(Mandatory)]$Reference, [Parameter(Mandatory)]$Candidate)
$ErrorActionPreference='Stop'
function Assert-Same($A,$B,$Label) {
    $left=ConvertTo-Json -InputObject $A -Depth 40 -Compress
    $right=ConvertTo-Json -InputObject $B -Depth 40 -Compress
    if ($left -cne $right) { throw "Mismatch in $Label" }
}
function Read-FixtureFile($Folder,$Name) {
    Get-Content "$Folder/$Name.json" -Raw | ConvertFrom-Json -AsHashtable -DateKind String
}
$before=Read-FixtureFile $Reference Bookings
$after=Read-FixtureFile $Candidate Bookings
$base=Read-FixtureFile $Reference Evidence
$actual=Read-FixtureFile $Candidate Evidence
Assert-Same $before.Count 762 'reference account and portfolio count'
Assert-Same @($before.Keys) @($after.Keys) 'booking keys'
Assert-Same @($base.Keys) @($actual.Keys) 'evidence keys'
foreach ($key in $before.Keys) {
    Assert-Same $before[$key] $after[$key] "booking $key"
}
$changed=0
$traces=0
Assert-Same $base.Count 831 'evidence count'
foreach ($key in $base.Keys) {
    $a=$base[$key]
    $b=$actual[$key]
    if (!$a.Contains('Trace')) {
        if ($key -notmatch '/(missing|number|dict|carry|linkHit|lateBad)/') {
            foreach ($field in 'Text','Flow','Copilot','Prompts','Host') {
                Assert-Same $a[$field] $b[$field] "$key $field"
            }
            foreach ($field in 'State','Reason','Window') {
                Assert-Same $a.State[$field] $b.State[$field] "$key $field"
            }
        }
        foreach ($field in 'Flow','Copilot','Prompts','Host') {
            if ($a[$field] -is [string] -or $a[$field] -gt 0) { Assert-Same $a[$field] $b[$field] "$key $field" }
        }
        continue
    }
    $traces++
    foreach ($field in 'Trace','Calls','Observers','Initial','Family') { Assert-Same $a[$field] $b[$field] "$key $field" }
    # The profile is keyed by user, so compare fields independently of hashtable iteration order.
    Assert-Same @($a.Profile.Keys | Sort-Object) @($b.Profile.Keys | Sort-Object) "$key profiles"
    foreach ($userKey in $a.Profile.Keys) {
        Assert-Same @($a.Profile[$userKey].Keys | Sort-Object) @($b.Profile[$userKey].Keys | Sort-Object) "$key fields"
        foreach ($field in $a.Profile[$userKey].Keys) {
            Assert-Same $a.Profile[$userKey][$field] $b.Profile[$userKey][$field] "$key profile $field"
        }
    }
    $defect=($key -match '/(missing|number|dict|carry|linkHit|lateBad|allBad)$' -or $key -like 'window/*')
    $bad=$defect -or $key -match '/(fail|lateFail|mixed)$'
    Assert-Same $b.Complete (!$bad) "$key completion"
    Assert-Same $a.Complete ($defect -or !$bad) "$key original completion"
    if ($defect) { $changed++ }
    $warningCount=if ($key -eq 'quiet/allBad') {3} elseif ($bad -or $key -eq 'quiet/empty') {1} else {0}
    Assert-Same $b.Warnings $warningCount "$key warnings"
    foreach ($family in 'flow','powerapps','copilot') {
        $lost=[int]($defect -and ($family -eq $a.Family -or $key -eq 'quiet/allBad'))
        $x=$a.Families[$family]
        $y=$b.Families[$family]
        foreach ($field in 'ReturnedCount','RecordCount','PipelineObserved','SliceCount') {
            Assert-Same $x[$field] $y[$field] "$key $family $field"
        }
        Assert-Same $y.SlicesDrained ($x.SlicesDrained-$lost) "$key $family drained"
        Assert-Same $y.DaysRead ($x.DaysRead-7*$lost) "$key $family days"
        Assert-Same $y.Complete ($x.Complete -and !$lost) "$key $family complete"
        Assert-Same $y.Loaded ($y.SlicesDrained -gt 0 -or $y.ReturnedCount -gt 0) "$key $family loaded"
    }
    if (!$defect) {
        foreach ($field in 'Days','Loaded','Skip','Warnings') { Assert-Same $a[$field] $b[$field] "$key $field" }
    }
    if ($key -like 'window/*') {
        Assert-Same $b.Measured $false "$key unknown"
        Assert-Same $b.GuestFlow '' "$key guest flow"
        Assert-Same $b.GuestCopilot '' "$key guest copilot"
        if ($b.Family -eq 'flow') { Assert-Same $b.Flow '' "$key flow" }
        if ($b.Family -eq 'copilot') { Assert-Same $b.Copilot '' "$key interactions" }
    }
}
Assert-Same $traces 75 'raw schedules'
Assert-Same $actual['quiet/allBad'].Token $false 'unread availability'
Assert-Same $actual['quiet/empty'].Skip 'no-records-unverified' 'unverified ingestion'
Assert-Same $actual['quiet/carry'].Token $true 'positive only in partial window'
Assert-Same $changed 47 'corrected verdict count'
# ConvertFrom-Json decodes fractional numbers as doubles. Compare like types
# without rounding away even a one-cent error.
foreach ($coverage in 'True','False') {
    foreach ($event in 'flow','author','prompt','apps') {
        foreach ($mode in 'empty','missing','number','fail','hit','dict','carry','linkHit','lateBad','lateFail') {
            $prefix="single/$event/$mode/$coverage"
            $amounts=if ($event -eq 'apps' -or $mode -in 'empty','missing','number','fail') {
                476.04,327.60,229.32,443.28,43.68,76.32
            } elseif ($event -eq 'prompt') { 0,0,0,0,0,0 } else { 0,0,0,366.96,32.28,0 }
            $i=0
            foreach ($case in '050','100E','100B','080','081','265') {
                if ($after["$prefix/$case"].Savings -ne [double]$amounts[$i++]) { throw "Incorrect saving $prefix/$case" }
            }
        }
    }
}
foreach ($mode in 'hit','dict','linkHit','carry','lateBad','lateFail','mixed') {
    $prefix="combined/prompt/$mode"
    foreach ($case in 'never','dormant','idle60','sync','f1','081','265','255') {
        if ($after["$prefix/$case"].Savings -ne 0) { throw "Lost hold $prefix/$case" }
    }
    if ($after["$prefix/260"].Savings -ne 76.32 -or $after["$prefix/260"].Plan.Additional -ne 0) { throw "Lost alternative protection $prefix" }
}
if ($after['combined/prompt/empty/260'].Plan.Additional -ne 170.40 -or
    $after['combined/word/mixed/idle60'].Savings -ne 38.88 -or
    $after['combined/interaction/hit/never'].Savings -ne 803.64) { throw 'Sensitivity controls failed' }
foreach ($mode in 'hit','carry','missing','dict','lateBad','lateFail') {
    $prefix="portfolio/$mode"
    if ($after["$prefix/charged"].Cost -ne 76.92 -or $after["$prefix/control"].Cost -ne 0) { throw "Cost witness $prefix" }
    $buckets=$actual[$prefix].Buckets
    if ($after[$prefix].Plan.Compliance[0].Cost -ne 76.92) { throw "Compliance lane $prefix" }
    if ($mode -eq 'hit') {
        Assert-Same $buckets.Count 4 "$prefix measured"
    } else {
        Assert-Same $buckets.Count 2 "$prefix observed"
        if ($buckets[0].Category -notmatch 'period incomplete') { throw "Missing partial reason $prefix" }
        $positive=[int]($mode -ne 'missing')
        Assert-Same ([int]$buckets[0].Users) $positive "$prefix activity"
        Assert-Same ([int]$buckets[1].Users) (2-$positive) "$prefix unread"
    }
}
"Verified $traces schedules, $changed corrected verdicts, $($after.Count) financial keys."
