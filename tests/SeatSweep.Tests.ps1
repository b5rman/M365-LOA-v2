# SeatSweep.Tests.ps1 -- the differential seat sweep (tools/Invoke-SeatSweep.ps1 and its parts).
#
# The sweep is the IMPLEMENTER gate for any change that decides a euro figure: it runs the full
# scenario set over a grid of synthetic seats on two trees and classifies every difference. This
# file proves three things, in three layers:
#   1. the comparator (tools/SeatSweep.Compare.psm1) classifies hand-built runs correctly --
#      rows higher/lower with totals, recs added/removed/changed by field, the invariants, the
#      co-fire pair list in the same-seat matrix guard's own line format;
#   2. the grid file loads, is internally consistent, and its removal-tag list is in lockstep
#      with the matrix guard's typed list in tests/Scenarios.Tests.ps1 (the guard is the policy
#      holder; the sweep only reports);
#   3. end to end: the same tree swept twice yields zero differences, a mutated tree (a
#      scenario added) is reported as exactly that -- a sweep that cannot see a change is not a
#      gate -- and a copy that differs only in line endings touches nothing (the attribution
#      keys on content, not on bytes).
# Every fixture here is synthetic (contoso.com); nothing identifies a customer.
using module ..\modules\Classes.psm1

BeforeAll {
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:toolsDir = Join-Path $script:repoRoot 'tools'
    Import-Module (Join-Path $script:toolsDir 'SeatSweep.Compare.psm1') -Force
    # ConvertTo-StableDecimal (Helpers.psm1) reads the run JSON's money (doubles after ConvertFrom-Json) the .NET 10 way. Without
    # -Force, and only when it is missing: an import of a Helpers already in the session would reset its module-scope catalogue
    # for every later test (the reason below for parsing Helpers, never importing it), while a first import has nothing to
    # reset. Before this, the file passed only when an earlier test file in the same shard had loaded Helpers.
    if (-not (Get-Command ConvertTo-StableDecimal -ErrorAction SilentlyContinue)) {
        Import-Module (Join-Path $script:repoRoot 'modules\Helpers.psm1') -DisableNameChecking -WarningAction SilentlyContinue
    }

    # -- test-only run builders: the JSON shape the worker emits, as in-memory objects --
    function script:New-SwRec {
        # -HasHatch $null (the default) OMITS the field, which is the shape of a run written by a
        # worker predating it; $true/$false writes it, which is what the worker emits today.
        # -ClaimsUnassessed $null (the default) OMITS the field, which is the shape of a run written by a worker from before the claim; a string
        # writes it ('' is what the worker writes for a rec that claims nothing, '1092.00' for one that claims a Dynamics 365 licence).
        param([string]$Tag, [int]$Tier = 2, [decimal]$Savings = 0, [string]$Confidence = 'Medium',
              [int]$Priority = 100, [string]$FlaggedSkus = '', [string]$Hatch = '', [object]$HasHatch = $null,
              [decimal]$ComplianceCost = 0, [string]$Category = 'Cat', [string]$TextHash = 'aaaaaaaaaaaa', [object]$ClaimsUnassessed = $null)
        $o = [ordered]@{
            tag = $Tag; tier = $Tier; savings = $Savings; confidence = $Confidence; priority = $Priority
            flaggedSkus = $FlaggedSkus; hatch = $Hatch
        }
        if ($null -ne $HasHatch) { $o['hasHatch'] = [bool]$HasHatch }
        if ($null -ne $ClaimsUnassessed) { $o['claimsUnassessed'] = [string]$ClaimsUnassessed }
        $o['complianceCost'] = $ComplianceCost; $o['category'] = $Category; $o['textHash'] = $TextHash
        return [PSCustomObject]$o
    }
    function script:New-SwSeat {
        # -UnassessedClaimed $null (the default) OMITS the seat's unassessedClaimed field, the shape of a run written before the claim existed.
        param([string]$Family = 'Enterprise', [bool]$Pstn = $true, [string]$Shape = 'gMbx',
              [string]$Stack = 'SPE_E3', [decimal]$Annual = 462, [decimal]$RowSav = 0,
              [decimal]$RowComp = 0, [string]$Primary = '', [string]$Tier = '', [object[]]$Recs = @(), [object]$UnassessedClaimed = $null,
              [System.Collections.IDictionary]$SkuAnnual = $null)
        $recs = @($Recs)
        $tags = @($recs | ForEach-Object { $_.tag })
        $bd = @($recs | Where-Object { $_.savings -gt 0 } | ForEach-Object { '{0}={1:0.00}' -f $_.tag, $_.savings })
        $seat = [ordered]@{
            seat = "$Family/pstn=$Pstn/$Shape/$Stack"; family = $Family; pstn = $Pstn; shape = $Shape; stack = $Stack
            annual = $Annual; rowSav = $RowSav; rowComp = $RowComp
            breakdown = ($bd -join ';'); allTags = ($tags -join ';'); primary = $Primary; tier = $Tier
            recs = $recs
        }
        if ($null -ne $UnassessedClaimed) { $seat['unassessedClaimed'] = (ConvertTo-StableDecimal $UnassessedClaimed) }
        # -SkuAnnual $null (the default) OMITS the per-licence prices, the shape of a run written before the licence ledger.
        if ($null -ne $SkuAnnual) { $seat['skuAnnual'] = [PSCustomObject]$SkuAnnual }
        return [PSCustomObject]$seat
    }
    function script:New-SwRun {
        param([string]$Label = 'run', [object[]]$Seats = @(), [hashtable]$Files = @{},
              [object[]]$Scenarios = @(), [int]$ScenarioErrors = 0)
        return [PSCustomObject]@{
            schema = 1; label = $Label; root = "D:\tree-$Label"; generatedUtc = '2026-09-05T00:00:00Z'
            elapsedSeconds = 1.5; scenarioErrors = $ScenarioErrors
            grid = [PSCustomObject]@{ path = 'grid.psd1'; families = @('Enterprise'); pstn = @($true); stacks = 1; shapes = 1; seats = @($Seats).Count }
            scenarios = @($Scenarios)
            files = [PSCustomObject]$Files
            seats = @($Seats)
        }
    }
    function script:New-SwScenario {
        param([string]$File, [string]$Tag, [int]$Priority, [string[]]$Emits = @())
        if ($Emits.Count -eq 0) { $Emits = @($Tag) }
        return [PSCustomObject]@{ file = $File; tag = $Tag; priority = $Priority; tier = 2; emits = $Emits }
    }
    $script:swFiles = @{
        'scenarios/125-GuestReview.ps1' = 'h125'; 'scenarios/090-TeamsUnbundling.ps1' = 'h090'
        'modules/Helpers.psm1' = 'hH'; 'M365SkuData.json' = 'hJ'; 'M365SkuPricing.csv' = 'hP'
    }
    $script:swScenarios = @(
        (New-SwScenario -File '090-TeamsUnbundling.ps1' -Tag 'TEAMS_UNBUNDLING' -Priority 90),
        (New-SwScenario -File '125-GuestReview.ps1' -Tag 'GUEST_REVIEW' -Priority 125)
    )
    $script:swRemoval = @('GUEST_REVIEW', 'DORMANT', 'NO_ACTIVITY')
    function script:Get-ExpectedUnknownSkuResolver {
        # Which unknown-licence helper the CURRENT tree carries, read from its own Helpers exports
        # (2026-10-08, extended 2026-10-09): the worker feeds HasUnknownSku from Get-LoaUnknownSkus
        # where the tree exports it ('tree': understood by the catalogue AND not recognised free),
        # else from Test-SkuUnderstood ('understood'), else from Test-SkuKnown ('known', the rule
        # before those), so the value a run must record is a fact of the tree -- right before and
        # after each helper lands.
        # Parsed, never imported: Import-Module -Force would reset Helpers' module-scope catalogue
        # (Initialize-SkuData) for every test that runs after it in this container.
        $parseTokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:repoRoot 'modules\Helpers.psm1'), [ref]$parseTokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0 -Because 'Helpers.psm1 must parse for its list of exported functions to be read'
        $exportCalls = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Export-ModuleMember' }, $true))
        $exportCalls.Count | Should -BeGreaterThan 0 -Because 'a Helpers with no Export-ModuleMember would read as exporting nothing'
        $exports = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($call in $exportCalls) {
            foreach ($literal in $call.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true)) { [void]$exports.Add([string]$literal.Value) }
        }
        if ($exports.Contains('Get-LoaUnknownSkus')) { return 'tree' }
        if ($exports.Contains('Test-SkuUnderstood')) { return 'understood' }
        if ($exports.Contains('Test-SkuKnown')) { return 'known' }
        return 'none'
    }
    function script:Compare-Sw {
        param($Baseline, $Candidate)
        return Compare-SeatSweepRuns -Baseline $Baseline -Candidate $Candidate -RemovalTags $script:swRemoval
    }
    function script:Get-GridCopyText {
        # The text of the default grid for a test that GROWS a copy of it -- a trait, a shape or a stack of its own -- and sweeps the copy. A copy may pass the data-file
        # size cap Import-PowerShellDataFile applies by default; the sweep's loaders pass -SkipLimitCheck (the Describe on the size limit pins it), so the copy loads as the grid does.
        return [System.IO.File]::ReadAllText((Join-Path $script:toolsDir 'SeatSweep.Grid.psd1'))
    }
    function script:Get-SweepTreeCheck {
        # The tool's OWN Test-SweepTree, lifted off the AST of tools/Invoke-SeatSweep.ps1 -- never a hand copy, so a change to the tool is a change to what the
        # layout Describes run. Returns a script block taking -Path and -What; it throws the tool's message for a tree the tool would refuse.
        $parseTokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'), [ref]$parseTokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0 -Because 'Invoke-SeatSweep.ps1 must parse for its Test-SweepTree to be lifted'
        $definitions = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Test-SweepTree' }, $true))
        $definitions.Count | Should -Be 1 -Because 'the tool defines Test-SweepTree exactly once'
        return $definitions[0].Body.GetScriptBlock()
    }
    function script:New-LayoutTree {
        # A tree for the layout Describes: the repository's own modules and scenarios, and -- with -DataDir -- the two catalogue files under data\.
        # Without the switch the tree holds the catalogue nowhere. (A -RootCopy switch put them at the tree root while the seat sweep's D2 shim accepted
        # that layout; the shim went in v0.9.232 and the switch with it.)
        param([Parameter(Mandatory)][string]$Path, [switch]$DataDir)
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'modules') -Destination (Join-Path $Path 'modules') -Recurse
        Copy-Item -Path (Join-Path $script:repoRoot 'scenarios') -Destination (Join-Path $Path 'scenarios') -Recurse
        if ($DataDir) {
            New-Item -ItemType Directory -Path (Join-Path $Path 'data') -Force | Out-Null
            foreach ($n in @('M365SkuData.json', 'M365SkuPricing.csv')) {
                Copy-Item -LiteralPath (Join-Path $script:repoRoot "data\$n") -Destination (Join-Path $Path 'data')
            }
        }
        return $Path
    }
}

Describe 'Compare-SeatSweepRuns -- identical runs' {
    BeforeAll {
        $guest = New-SwRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings 462 -Priority 125 -FlaggedSkus 'SPE_E3'
        $seat = New-SwSeat -RowSav 462 -Primary 'Guest' -Tier '1' -Recs @($guest)
        $a = New-SwRun -Label 'baseline' -Seats @($seat) -Files $script:swFiles -Scenarios $script:swScenarios
        $b = New-SwRun -Label 'candidate' -Seats @($seat) -Files $script:swFiles -Scenarios $script:swScenarios
        $script:d0 = Compare-Sw -Baseline $a -Candidate $b
    }
    It 'reports every seat compared and none differing' {
        $script:d0.seatsCompared | Should -Be 1
        $script:d0.seatsDiffering | Should -Be 0
        @($script:d0.rows.higher).Count | Should -Be 0
        @($script:d0.rows.lower).Count | Should -Be 0
        @($script:d0.recs.added).Count | Should -Be 0
        @($script:d0.recs.removed).Count | Should -Be 0
        @($script:d0.recs.changed).Count | Should -Be 0
    }
    It 'touches nothing and passes every invariant' {
        $script:d0.touched.sharedCodeChanged | Should -BeFalse
        @($script:d0.touched.scenarios.modified).Count | Should -Be 0
        $script:d0.invariants.verdict | Should -Be 'PASS'
        @($script:d0.invariants.failures).Count | Should -Be 0
        @($script:d0.cofire.newPairs).Count | Should -Be 0
    }
    It 'carries both labels and the removal tags it was given' {
        $script:d0.meta.baseline.label | Should -Be 'baseline'
        $script:d0.meta.candidate.label | Should -Be 'candidate'
        @($script:d0.meta.removalTags) | Should -Contain 'GUEST_REVIEW'
    }
}

Describe 'Compare-SeatSweepRuns -- row moves' {
    BeforeAll {
        $r1 = New-SwRec -Tag 'TEAMS_UNBUNDLING' -Savings 93.48 -Priority 90
        $r2 = New-SwRec -Tag 'TEAMS_UNBUNDLING' -Savings 150.00 -Priority 90
        $sA1 = New-SwSeat -Shape 'gMbx' -Stack 'SPE_E3' -RowSav 93.48 -Primary 'Teams' -Tier '2' -Recs @($r1)
        $sA2 = New-SwSeat -Shape 'gMbx' -Stack 'SPE_E3' -RowSav 150.00 -Primary 'Teams' -Tier '2' -Recs @($r2)
        # a second seat that moves DOWN and changes tier and primary
        $r3 = New-SwRec -Tag 'DORMANT' -Tier 1 -Savings 400 -Priority 40
        $sB1 = New-SwSeat -Shape 'gDormant' -Stack 'ENTERPRISEPACK' -Annual 400 -RowSav 400 -Primary 'Dormant' -Tier '1' -Recs @($r3)
        $sB2 = New-SwSeat -Shape 'gDormant' -Stack 'ENTERPRISEPACK' -Annual 400 -RowSav 0 -Primary 'Guest' -Tier '2' -Recs @()
        # a third seat, Business family, same class as the first (groups with it)
        $sC1 = New-SwSeat -Family 'Business' -Shape 'gMbx' -Stack 'SPE_E3' -RowSav 93.48 -Recs @($r1)
        $sC2 = New-SwSeat -Family 'Business' -Shape 'gMbx' -Stack 'SPE_E3' -RowSav 150.00 -Recs @($r2)
        $touched = $script:swFiles.Clone(); $touched['scenarios/090-TeamsUnbundling.ps1'] = 'h090-new'
        $a = New-SwRun -Label 'base' -Seats @($sA1, $sB1, $sC1) -Files $script:swFiles -Scenarios $script:swScenarios
        $b = New-SwRun -Label 'cand' -Seats @($sA2, $sB2, $sC2) -Files $touched -Scenarios $script:swScenarios
        $script:d1 = Compare-Sw -Baseline $a -Candidate $b
    }
    It 'lists the higher rows with their deltas and a euro total' {
        @($script:d1.rows.higher).Count | Should -Be 2
        $h = @($script:d1.rows.higher | Where-Object { $_.seat -eq 'Enterprise/pstn=True/gMbx/SPE_E3' })[0]
        $h.baseline | Should -Be 93.48
        $h.candidate | Should -Be 150
        [math]::Round((ConvertTo-StableDecimal $h.delta), 2) | Should -Be 56.52d
        [math]::Round((ConvertTo-StableDecimal $script:d1.rows.higherTotal), 2) | Should -Be 113.04d
    }
    It 'lists the lower rows the same way' {
        @($script:d1.rows.lower).Count | Should -Be 1
        $script:d1.rows.lower[0].seat | Should -Be 'Enterprise/pstn=True/gDormant/ENTERPRISEPACK'
        [math]::Round((ConvertTo-StableDecimal $script:d1.rows.lowerTotal), 2) | Should -Be -400
    }
    It 'groups moves into (shape, stack, from, to) classes with a seat count' {
        @($script:d1.rows.higherClasses).Count | Should -Be 1 -Because 'both higher seats are the same shape+stack moving 93.48 -> 150.00'
        $c = $script:d1.rows.higherClasses[0]
        $c.shape | Should -Be 'gMbx'; $c.stack | Should -Be 'SPE_E3'; $c.count | Should -Be 2
        $c.baseline | Should -Be 93.48d; $c.candidate | Should -Be 150
    }
    It 'records tier and primary-category changes per seat' {
        @($script:d1.rows.tierChanged).Count | Should -Be 1
        $script:d1.rows.tierChanged[0].baseline | Should -Be '1'
        $script:d1.rows.tierChanged[0].candidate | Should -Be '2'
        @($script:d1.rows.primaryChanged).Count | Should -Be 1
        $script:d1.rows.primaryChanged[0].candidate | Should -Be 'Guest'
    }
    It 'counts differing seats once each, whatever changed on them' {
        $script:d1.seatsCompared | Should -Be 3
        $script:d1.seatsDiffering | Should -Be 3
        $script:d1.seatsEqual | Should -Be 0
    }
}

Describe 'Compare-SeatSweepRuns -- recs added, removed, changed' {
    BeforeAll {
        $g1 = New-SwRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings 462 -Priority 125 -FlaggedSkus 'SPE_E3' -TextHash '111111111111'
        $g2 = New-SwRec -Tag 'GUEST_REVIEW' -Tier 2 -Savings 300 -Priority 125 -FlaggedSkus 'SPE_E3' -TextHash '222222222222'
        $t1 = New-SwRec -Tag 'TEAMS_UNBUNDLING' -Savings 93.48 -Priority 90
        $n1 = New-SwRec -Tag 'NEW_TAG' -Savings 10 -Priority 300
        $sA = New-SwSeat -RowSav 462 -Recs @($t1, $g1)
        $sB = New-SwSeat -RowSav 300 -Recs @($g2, $n1)
        $touched = $script:swFiles.Clone(); $touched['scenarios/125-GuestReview.ps1'] = 'h125-new'
        $scen = @($script:swScenarios) + (New-SwScenario -File '300-New.ps1' -Tag 'NEW_TAG' -Priority 300)
        $touched['scenarios/300-New.ps1'] = 'h300'
        $a = New-SwRun -Label 'base' -Seats @($sA) -Files $script:swFiles -Scenarios $script:swScenarios
        $b = New-SwRun -Label 'cand' -Seats @($sB) -Files $touched -Scenarios $scen
        $script:d2 = Compare-Sw -Baseline $a -Candidate $b
    }
    It 'names the added and removed recs by seat and tag' {
        @($script:d2.recs.added).Count | Should -Be 1
        $script:d2.recs.added[0].tag | Should -Be 'NEW_TAG'
        $script:d2.recs.added[0].seat | Should -Be 'Enterprise/pstn=True/gMbx/SPE_E3'
        @($script:d2.recs.removed).Count | Should -Be 1
        $script:d2.recs.removed[0].tag | Should -Be 'TEAMS_UNBUNDLING'
    }
    It 'names every field that changed on a rec that survived' {
        @($script:d2.recs.changed).Count | Should -Be 1
        $ch = $script:d2.recs.changed[0]
        $ch.tag | Should -Be 'GUEST_REVIEW'
        @($ch.fields) | Should -Contain 'tier'
        @($ch.fields) | Should -Contain 'savings'
        @($ch.fields) | Should -Contain 'textHash'
        @($ch.fields) | Should -Not -Contain 'flaggedSkus'
        $ch.baseline.savings | Should -Be 462
        $ch.candidate.savings | Should -Be 300
    }
    It 'a claim that appears is a change of the rec: claimsUnassessed is named beside the figure and the stamp (2026-10-12, the second owner decision)' {
        $before = New-SwRec -Tag 'NEVER_SIGNED_IN' -Tier 1 -Savings 476.04 -Priority 30 -FlaggedSkus 'SPE_E3' -ClaimsUnassessed ''
        $after = New-SwRec -Tag 'NEVER_SIGNED_IN' -Tier 1 -Savings 1568.04 -Priority 30 -FlaggedSkus 'DYN365_ENTERPRISE_SALES,SPE_E3' -ClaimsUnassessed '1092.00'
        $touched = $script:swFiles.Clone(); $touched['scenarios/030-NeverSignedIn.ps1'] = 'h030-new'
        $a = New-SwRun -Label 'base' -Seats @((New-SwSeat -Annual 476.04 -RowSav 476.04 -UnassessedClaimed 0 -Recs @($before))) -Files $script:swFiles -Scenarios $script:swScenarios
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat -Annual 476.04 -RowSav 1568.04 -UnassessedClaimed 1092.00 -Recs @($after))) -Files $touched -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $a -Candidate $b
        @($d.recs.changed).Count | Should -Be 1
        @($d.recs.changed[0].fields) | Should -Contain 'claimsUnassessed'
        @($d.recs.changed[0].fields) | Should -Contain 'savings'
        @($d.recs.changed[0].fields) | Should -Contain 'flaggedSkus'
        $d.recs.changed[0].candidate.claimsUnassessed | Should -Be '1092.00'
        $d.recs.changed[0].baseline.claimsUnassessed | Should -Be ''
        # The marker alone (same figure, same stamp) is a change too: the field is compared on its own.
        $marker = New-SwRec -Tag 'NEVER_SIGNED_IN' -Tier 1 -Savings 476.04 -Priority 30 -FlaggedSkus 'SPE_E3' -ClaimsUnassessed '1092.00'
        $d2 = Compare-Sw -Baseline $a -Candidate (New-SwRun -Label 'cand2' -Seats @((New-SwSeat -Annual 476.04 -RowSav 476.04 -Recs @($marker))) -Files $touched -Scenarios $script:swScenarios)
        @($d2.recs.changed[0].fields) | Should -Be @('claimsUnassessed')
        # CONTROL: a run from before the claim (no field) against one whose rec claims nothing ('') is no change at all.
        $legacy = New-SwRec -Tag 'NEVER_SIGNED_IN' -Tier 1 -Savings 476.04 -Priority 30 -FlaggedSkus 'SPE_E3'
        $current = New-SwRec -Tag 'NEVER_SIGNED_IN' -Tier 1 -Savings 476.04 -Priority 30 -FlaggedSkus 'SPE_E3' -ClaimsUnassessed ''
        $dSame = Compare-Sw -Baseline (New-SwRun -Label 'old' -Seats @((New-SwSeat -Annual 476.04 -RowSav 476.04 -Recs @($legacy))) -Files $script:swFiles -Scenarios $script:swScenarios) `
            -Candidate (New-SwRun -Label 'new' -Seats @((New-SwSeat -Annual 476.04 -RowSav 476.04 -UnassessedClaimed 0 -Recs @($current))) -Files $script:swFiles -Scenarios $script:swScenarios)
        @($dSame.recs.changed).Count | Should -Be 0 -Because 'an absent field and an empty one read the same'
        $dSame.seatsDiffering | Should -Be 0
    }
    It 'aggregates by tag with the union of changed fields' {
        $byTag = @($script:d2.recs.byTag)
        $g = @($byTag | Where-Object { $_.tag -eq 'GUEST_REVIEW' })[0]
        $g.changed | Should -Be 1; $g.added | Should -Be 0; $g.removed | Should -Be 0
        @($g.fieldsChanged) | Should -Contain 'savings'
        $n = @($byTag | Where-Object { $_.tag -eq 'NEW_TAG' })[0]
        $n.added | Should -Be 1
        $t = @($byTag | Where-Object { $_.tag -eq 'TEAMS_UNBUNDLING' })[0]
        $t.removed | Should -Be 1
    }
    It 'attributes each tag to its owning scenario file(s) and says whether that file was touched' {
        $byTag = @($script:d2.recs.byTag)
        $g = @($byTag | Where-Object { $_.tag -eq 'GUEST_REVIEW' })[0]
        @($g.owners) | Should -Be @('125-GuestReview.ps1')
        $g.touched | Should -BeTrue
        $t = @($byTag | Where-Object { $_.tag -eq 'TEAMS_UNBUNDLING' })[0]
        $t.touched | Should -BeFalse -Because '090 did not change between the two runs'
    }
    It 'flags the removed TEAMS_UNBUNDLING as a change outside the touched scenarios and FAILS on it' {
        $out = @($script:d2.invariants.changesOutsideTouched)
        @($out | ForEach-Object { $_.tag }) | Should -Contain 'TEAMS_UNBUNDLING'
        @($out | ForEach-Object { $_.tag }) | Should -Not -Contain 'GUEST_REVIEW'
        @($out | ForEach-Object { $_.tag }) | Should -Not -Contain 'NEW_TAG' -Because 'its file was ADDED, which is a touched file'
        $script:d2.invariants.verdict | Should -Be 'FAIL'
        ($script:d2.invariants.failures -join ' ') | Should -Match 'outside'
    }
    It 'lists the touched scenario files by kind' {
        @($script:d2.touched.scenarios.modified) | Should -Be @('125-GuestReview.ps1')
        @($script:d2.touched.scenarios.added) | Should -Be @('300-New.ps1')
        @($script:d2.touched.scenarios.removed).Count | Should -Be 0
        $script:d2.touched.sharedCodeChanged | Should -BeFalse
    }
}

Describe 'Compare-SeatSweepRuns -- shared code changed makes the outside-touched check advisory' {
    It 'keeps the list but does not FAIL on it when a module or data file differs' {
        $t1 = New-SwRec -Tag 'TEAMS_UNBUNDLING' -Savings 93.48 -Priority 90
        $t2 = New-SwRec -Tag 'TEAMS_UNBUNDLING' -Savings 60 -Priority 90
        $a = New-SwRun -Label 'base' -Seats @((New-SwSeat -RowSav 93.48 -Recs @($t1))) -Files $script:swFiles -Scenarios $script:swScenarios
        $f = $script:swFiles.Clone(); $f['modules/Helpers.psm1'] = 'hH-new'
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat -RowSav 60 -Recs @($t2))) -Files $f -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $a -Candidate $b
        $d.touched.sharedCodeChanged | Should -BeTrue
        @($d.touched.modules.modified) | Should -Be @('Helpers.psm1')
        @($d.invariants.changesOutsideTouched).Count | Should -Be 1
        $d.invariants.verdict | Should -Be 'PASS' -Because 'with shared code changed, any scenario may legitimately move; the list is advisory'
        ($d.invariants.advisories -join ' ') | Should -Match 'shared'
    }
}

Describe 'Compare-SeatSweepRuns -- money invariants' {
    It 'FAILS when a candidate row books more than the AnnualCost' {
        $r = New-SwRec -Tag 'DORMANT' -Tier 1 -Savings 500 -Priority 40
        $a = New-SwRun -Label 'base' -Seats @((New-SwSeat -Annual 400 -RowSav 400 -Recs @())) -Files $script:swFiles -Scenarios $script:swScenarios
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat -Annual 400 -RowSav 500 -Recs @($r))) -Files $script:swFiles -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $a -Candidate $b
        @($d.invariants.rowsAboveAnnualCost.candidate).Count | Should -Be 1
        @($d.invariants.rowsAboveAnnualCost.baseline).Count | Should -Be 0
        $d.invariants.verdict | Should -Be 'FAIL'
        ($d.invariants.failures -join ' ') | Should -Match 'AnnualCost'
    }
    It 'FAILS when a Tier-1 GUEST_REVIEW figure is not the AnnualCost, and passes when it is' {
        $bad = New-SwRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings 300 -Priority 125
        $ok  = New-SwRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings 462 -Priority 125
        $t2  = New-SwRec -Tag 'GUEST_REVIEW' -Tier 2 -Savings 300 -Priority 125
        $a = New-SwRun -Label 'base' -Seats @((New-SwSeat -RowSav 462 -Recs @($ok))) -Files $script:swFiles -Scenarios $script:swScenarios
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat -RowSav 300 -Recs @($bad))) -Files $script:swFiles -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $a -Candidate $b
        @($d.invariants.tier1GuestNotAnnualCost.candidate).Count | Should -Be 1
        $d.invariants.tier1GuestNotAnnualCost.candidate[0].savings | Should -Be 300
        $d.invariants.verdict | Should -Be 'FAIL'
        # CONTROL: a Tier-2 GUEST_REVIEW below the AnnualCost is the netted arm, not a violation
        $c = New-SwRun -Label 'cand2' -Seats @((New-SwSeat -RowSav 300 -Recs @($t2))) -Files $script:swFiles -Scenarios $script:swScenarios
        $d2 = Compare-Sw -Baseline $a -Candidate $c
        @($d2.invariants.tier1GuestNotAnnualCost.candidate).Count | Should -Be 0
    }
    It 'reports a breakdown that over-sums the AnnualCost as a review item, new on the candidate only' {
        $g = New-SwRec -Tag 'GUEST_REVIEW' -Tier 2 -Savings 400 -Priority 125
        $t = New-SwRec -Tag 'TEAMS_UNBUNDLING' -Savings 93.48 -Priority 90
        # 090 is marked touched so the ADDED rec is not itself an outside-touched failure --
        # this It isolates the breakdown rule.
        $touched = $script:swFiles.Clone(); $touched['scenarios/090-TeamsUnbundling.ps1'] = 'h090-new'
        $a = New-SwRun -Label 'base' -Seats @((New-SwSeat -Annual 462 -RowSav 400 -Recs @($g))) -Files $script:swFiles -Scenarios $script:swScenarios
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat -Annual 462 -RowSav 462 -Recs @($t, $g))) -Files $touched -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $a -Candidate $b
        @($d.invariants.breakdownAboveAnnualCost.candidate).Count | Should -Be 1
        @($d.invariants.breakdownAboveAnnualCost.newOnCandidate).Count | Should -Be 1
        $d.invariants.verdict | Should -Be 'PASS' -Because 'an over-summed breakdown is a review item, not a hard failure -- the row cap already resolves it'
        @($d.invariants.reviewItems).Count | Should -BeGreaterThan 0
    }
    It 'admits a row at AnnualCost + the Dynamics 365 cost a Tier-1 sign-in route claimed into it, FAILS one cent above that ceiling, and FAILS the same row when nothing was claimed (2026-10-12, the second owner decision)' {
        $claim = New-SwRec -Tag 'NEVER_SIGNED_IN' -Tier 1 -Savings 1568.04 -Priority 30 -FlaggedSkus 'DYN365_ENTERPRISE_SALES,SPE_E3' -ClaimsUnassessed '1092.00'
        $atCeiling = New-SwSeat -Annual 476.04 -RowSav 1568.04 -UnassessedClaimed 1092.00 -Recs @($claim)
        $run = New-SwRun -Label 'run' -Seats @($atCeiling) -Files $script:swFiles -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $run -Candidate $run
        @($d.invariants.rowsAboveAnnualCost.candidate).Count | Should -Be 0 -Because 'a row at AnnualCost 476.04 + claimed 1,092.00 = 1,568.04 is inside the ceiling'
        $d.invariants.verdict | Should -Be 'PASS'
        # one cent above the ceiling
        $above = New-SwSeat -Annual 476.04 -RowSav 1568.05 -UnassessedClaimed 1092.00 -Recs @($claim)
        $dAbove = Compare-Sw -Baseline $run -Candidate (New-SwRun -Label 'cand' -Seats @($above) -Files $script:swFiles -Scenarios $script:swScenarios)
        @($dAbove.invariants.rowsAboveAnnualCost.candidate).Count | Should -Be 1 -Because 'one cent more than AnnualCost + claimed'
        $dAbove.invariants.rowsAboveAnnualCost.candidate[0].claimed | Should -Be 1092.00
        $dAbove.invariants.verdict | Should -Be 'FAIL'
        # CONTROL: the same 1,568.04 row with no claim on record is above the AnnualCost, which is the old rule -- and it is what fails when a card books the
        # Dynamics licence WITHOUT the marker that lifts the cap (the worker would then record unassessedClaimed 0).
        $unclaimed = New-SwSeat -Annual 476.04 -RowSav 1568.04 -UnassessedClaimed 0 -Recs @($claim)
        $dControl = Compare-Sw -Baseline $run -Candidate (New-SwRun -Label 'cand' -Seats @($unclaimed) -Files $script:swFiles -Scenarios $script:swScenarios)
        @($dControl.invariants.rowsAboveAnnualCost.candidate).Count | Should -Be 1
        $dControl.invariants.verdict | Should -Be 'FAIL'
        ($dControl.invariants.failures -join ' ') | Should -Match 'AnnualCost'
    }
    It 'reads a run from before the claim as claiming nothing: a seat without the unassessedClaimed field has the AnnualCost as its ceiling' {
        $old = New-SwSeat -Annual 476.04 -RowSav 1568.04 -Recs @((New-SwRec -Tag 'NEVER_SIGNED_IN' -Tier 1 -Savings 1568.04 -Priority 30))
        $old.PSObject.Properties['unassessedClaimed'] | Should -BeNullOrEmpty -Because 'non-vacuity: the fixture has no such field'
        $run = New-SwRun -Label 'old' -Seats @($old) -Files $script:swFiles -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $run -Candidate $run
        @($d.invariants.rowsAboveAnnualCost.baseline).Count | Should -Be 1 -Because 'the older baseline JSON reads 0 claimed, property-guarded (no throw under strict mode)'
        @($d.invariants.rowsAboveAnnualCost.candidate).Count | Should -Be 1
        # and a row inside the AnnualCost passes with or without the field
        $fine = New-SwSeat -Annual 476.04 -RowSav 476.04 -Recs @((New-SwRec -Tag 'NEVER_SIGNED_IN' -Tier 1 -Savings 476.04 -Priority 30))
        $dFine = Compare-Sw -Baseline (New-SwRun -Label 'a' -Seats @($fine) -Files $script:swFiles -Scenarios $script:swScenarios) -Candidate (New-SwRun -Label 'b' -Seats @($fine) -Files $script:swFiles -Scenarios $script:swScenarios)
        $dFine.invariants.verdict | Should -Be 'PASS'
    }
    It 'the Savings Breakdown ceiling is the same one: slices that sum to AnnualCost + the claimed cost are not over-summing, one cent more is' {
        $claim = New-SwRec -Tag 'NEVER_SIGNED_IN' -Tier 1 -Savings 1568.04 -Priority 30 -FlaggedSkus 'DYN365_ENTERPRISE_SALES,SPE_E3' -ClaimsUnassessed '1092.00'
        $cent = New-SwRec -Tag 'TEAMS_UNBUNDLING' -Savings 0.01 -Priority 90
        $touched = $script:swFiles.Clone(); $touched['scenarios/090-TeamsUnbundling.ps1'] = 'h090-new'
        $even = New-SwSeat -Annual 476.04 -RowSav 1568.04 -UnassessedClaimed 1092.00 -Recs @($claim)
        $over = New-SwSeat -Annual 476.04 -RowSav 1568.04 -UnassessedClaimed 1092.00 -Recs @($claim, $cent)
        $a = New-SwRun -Label 'a' -Seats @($even) -Files $script:swFiles -Scenarios $script:swScenarios
        $b = New-SwRun -Label 'b' -Seats @($over) -Files $touched -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $a -Candidate $b
        @($d.invariants.breakdownAboveAnnualCost.baseline).Count | Should -Be 0 -Because 'slices summing to exactly 1,568.04 are at the ceiling'
        @($d.invariants.breakdownAboveAnnualCost.candidate).Count | Should -Be 1 -Because 'one cent more is over it'
        $d.invariants.breakdownAboveAnnualCost.candidate[0].claimed | Should -Be 1092.00
        # CONTROL: without the claim the 1,568.04 alone already over-sums the AnnualCost
        $bare = New-SwSeat -Annual 476.04 -RowSav 476.04 -UnassessedClaimed 0 -Recs @($claim)
        $dBare = Compare-Sw -Baseline $a -Candidate (New-SwRun -Label 'c' -Seats @($bare) -Files $script:swFiles -Scenarios $script:swScenarios)
        @($dBare.invariants.breakdownAboveAnnualCost.candidate).Count | Should -Be 1
    }
    It 'prints the claimed amount beside a row that is still above the ceiling, so the reader sees the ceiling the row failed' {
        $claim = New-SwRec -Tag 'NEVER_SIGNED_IN' -Tier 1 -Savings 1568.05 -Priority 30 -ClaimsUnassessed '1092.00'
        $above = New-SwSeat -Annual 476.04 -RowSav 1568.05 -UnassessedClaimed 1092.00 -Recs @($claim)
        $run = New-SwRun -Label 'run' -Seats @($above) -Files $script:swFiles -Scenarios $script:swScenarios
        $md = Format-SeatSweepMarkdown -Diff (Compare-Sw -Baseline $run -Candidate $run)
        $md | Should -Match 'row 1568\.05 on AnnualCost 476\.04 \+ claimed 1092\.00'
    }
    It 'FAILS when the candidate run recorded scenario errors' {
        $a = New-SwRun -Label 'base' -Seats @((New-SwSeat)) -Files $script:swFiles -Scenarios $script:swScenarios
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat)) -Files $script:swFiles -Scenarios $script:swScenarios -ScenarioErrors 3
        $d = Compare-Sw -Baseline $a -Candidate $b
        $d.invariants.scenarioErrors.candidate | Should -Be 3
        $d.invariants.verdict | Should -Be 'FAIL'
        ($d.invariants.failures -join ' ') | Should -Match 'error'
    }
}

Describe 'Compare-SeatSweepRuns -- co-fired removal claims in the matrix guard''s line format' {
    BeforeAll {
        $claim = New-SwRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings 462 -Priority 125
        $money = New-SwRec -Tag 'SWEEP_MUTANT' -Tier 1 -Savings 50 -Priority 999
        $old   = New-SwRec -Tag 'TEAMS_UNBUNDLING' -Savings 93.48 -Priority 90
        $hatchOnly = New-SwRec -Tag 'NO_ACTIVITY' -Tier 1 -Savings 0 -Priority 50 -Hatch '100'
        $a = New-SwRun -Label 'base' -Seats @(
            (New-SwSeat -Shape 'gMbx' -RowSav 462 -Recs @($old, $claim)),
            (New-SwSeat -Shape 'noact' -RowSav 0 -Recs @($hatchOnly))
        ) -Files $script:swFiles -Scenarios $script:swScenarios
        $b = New-SwRun -Label 'cand' -Seats @(
            (New-SwSeat -Shape 'gMbx' -RowSav 462 -Recs @($old, $claim, $money)),
            (New-SwSeat -Shape 'noact' -RowSav 0 -Recs @($hatchOnly, $money))
        ) -Files $script:swFiles -Scenarios $script:swScenarios
        $script:d3 = Compare-Sw -Baseline $a -Candidate $b
    }
    It 'prints a NEW pair exactly the way the guard names an offender' {
        $lines = @($script:d3.cofire.newPairs)
        $lines | Should -Contain 'Enterprise/pstn=True/gMbx/SPE_E3: GUEST_REVIEW -> SWEEP_MUTANT (462.00 beside 50.00 P999)'
    }
    It 'admits a Savings-0 claim that carries the right-size hatch VALUE on a run without the hasHatch field (legacy fallback)' {
        @($script:d3.cofire.newPairs) | Should -Contain 'Enterprise/pstn=True/noact/SPE_E3: NO_ACTIVITY -> SWEEP_MUTANT (0.00 beside 50.00 P999)'
    }
    It 'does not report a pair that already existed on the baseline' {
        (@($script:d3.cofire.newPairs) -join "`n") | Should -Not -Match 'GUEST_REVIEW -> TEAMS_UNBUNDLING'
        $script:d3.cofire.baselinePairs | Should -Be 1
        $script:d3.cofire.candidatePairs | Should -Be 3
    }
    It 'counts the new pair keys' {
        $keys = @($script:d3.cofire.newPairKeys)
        @($keys | Where-Object { $_.key -eq 'GUEST_REVIEW -> SWEEP_MUTANT' })[0].count | Should -Be 1
        @($keys | Where-Object { $_.key -eq 'NO_ACTIVITY -> SWEEP_MUTANT' })[0].count | Should -Be 1
    }
}

Describe 'Compare-SeatSweepRuns -- the licence ledger (report only)' {
    # Per account and licence: the booked Tier 2 cards that name a licence (FlaggedSkus), grouped where they name a common
    # one, against what those licences cost on the seat (the worker's skuAnnual). Planted: the #421 shape (085's consolidation
    # and 105's swap both booking against one Teams Phone licence) as an over-claim; 135's netting beside FRONTLINE as a shared
    # claim within the price (correct by design, listed for review); two Tier 1 rows, one booked and one at 0 (out of scope: the
    # row builder books its Tier 1 figure alone); a card
    # without FlaggedSkus (unattributed); a card naming a licence the seat does not hold; three cards chained through two licences.
    BeforeAll {
        $e3 = 476.04d
        $phone = [ordered]@{ SPE_E3 = $e3; MCOEV = 96.00d }
        $swap = New-SwRec -Tag 'TEAMS_PHONE_RIGHTSIZE' -Savings 74.40d -FlaggedSkus 'MCOEV'
        $suite = New-SwRec -Tag 'SUITE_INVERSION' -Savings 47.04d -FlaggedSkus 'MCOEV'
        $front = New-SwRec -Tag 'FRONTLINE' -Savings 302.76d -FlaggedSkus 'SPE_E3'
        $fwd = New-SwRec -Tag 'FORWARDING_MAILBOX' -Savings 173.28d -FlaggedSkus 'SPE_E3'
        $dorm = New-SwRec -Tag 'DORMANT' -Tier 1 -Savings $e3
        # A Tier 1 card at 0 (050's exact-zero right-size hatch): Build-UserRow still overrides the Tier 2 sum, so the row is out of scope.
        $zeroT1 = New-SwRec -Tag 'NO_ACTIVITY' -Tier 1 -Savings 0 -Priority 50 -Hatch '0'
        $x = New-SwRec -Tag 'XTWICE' -Savings $e3 -FlaggedSkus 'SPE_E3'
        $y = New-SwRec -Tag 'YTWICE' -Savings $e3 -FlaggedSkus 'SPE_E3'
        $nostamp = New-SwRec -Tag 'NOSTAMP' -Savings 50d
        $unheld = New-SwRec -Tag 'UNHELD' -Savings 10d -FlaggedSkus 'VISIOCLIENT'
        $chainA = New-SwRec -Tag 'CHAIN_A' -Savings 100d -FlaggedSkus 'SKU1'
        $chainB = New-SwRec -Tag 'CHAIN_B' -Savings 100d -FlaggedSkus 'SKU1,SKU2'
        $chainC = New-SwRec -Tag 'CHAIN_C' -Savings 100d -FlaggedSkus 'SKU2'
        $seats = {
            param([bool]$Candidate)
            @(
                (New-SwSeat -Shape 'phone' -Stack 'SPE_E3+MCOEV' -SkuAnnual $phone -Recs $(if ($Candidate) { @($swap, $suite) } else { @($swap) }))
                (New-SwSeat -Shape 'fwd' -SkuAnnual ([ordered]@{ SPE_E3 = $e3 }) -Recs @($front, $fwd))
                (New-SwSeat -Shape 'tier1' -SkuAnnual ([ordered]@{ SPE_E3 = $e3 }) -Recs @($dorm, $x, $y))
                (New-SwSeat -Shape 'tier1zero' -SkuAnnual ([ordered]@{ SPE_E3 = $e3 }) -Recs @($zeroT1, $x, $y))
                (New-SwSeat -Shape 'nostamp' -SkuAnnual ([ordered]@{ SPE_E3 = $e3 }) -Recs @($nostamp))
                (New-SwSeat -Shape 'unheld' -SkuAnnual ([ordered]@{ SPE_E3 = $e3 }) -Recs $(if ($Candidate) { @($unheld) } else { @() }))
                (New-SwSeat -Shape 'chain' -Stack 'SKU1+SKU2' -SkuAnnual ([ordered]@{ SKU1 = 150d; SKU2 = 140d }) -Recs @($chainA, $chainB, $chainC))
            )
        }
        $base = New-SwRun -Label 'base' -Seats (& $seats $false) -Files $script:swFiles -Scenarios $script:swScenarios
        $cand = New-SwRun -Label 'cand' -Seats (& $seats $true) -Files $script:swFiles -Scenarios $script:swScenarios
        $script:ld = Compare-Sw -Baseline $base -Candidate $cand
        $script:ldMd = Format-SeatSweepMarkdown -Diff $script:ld
    }
    It 'reports the planted over-claim (two cards on one Teams Phone licence above its price) as new on the candidate, in its own line' {
        @($script:ld.ledger.newOverClaims).Count | Should -Be 1
        $script:ld.ledger.newOverClaims[0].line | Should -BeExactly 'Enterprise/pstn=True/phone/SPE_E3+MCOEV: SUITE_INVERSION=47.04 + TEAMS_PHONE_RIGHTSIZE=74.40 on MCOEV books 121.44 against 96.00'
        @($script:ld.ledger.newOverClaimPatterns)[0].pattern | Should -BeExactly 'SUITE_INVERSION + TEAMS_PHONE_RIGHTSIZE on MCOEV'
        @($script:ld.ledger.baseline.overClaims | Where-Object { $_.seat -like '*/phone/*' }).Count | Should -Be 0 -Because 'the swap alone (74.40 of 96.00) is within the price'
    }
    It 'lists a netting pair within the price as a shared claim on both runs, never as an over-claim or as new' {
        $line = 'Enterprise/pstn=True/fwd/SPE_E3: FORWARDING_MAILBOX=173.28 + FRONTLINE=302.76 share SPE_E3, 476.04 within 476.04'
        @($script:ld.ledger.baseline.shared | ForEach-Object line) | Should -Contain $line
        @($script:ld.ledger.candidate.shared | ForEach-Object line) | Should -Contain $line
        @($script:ld.ledger.newShared | Where-Object { $_.seat -like '*/fwd/*' }).Count | Should -Be 0
        @($script:ld.ledger.candidate.overClaims | Where-Object { $_.seat -like '*/fwd/*' }).Count | Should -Be 0
    }
    It 'leaves a row with a Tier 1 card out of scope, a booked one or one at 0, even where two Tier 2 cards would claim its licence twice' {
        $script:ld.ledger.candidate.exemptTier1Rows | Should -Be 2
        @($script:ld.ledger.candidate.overClaims + $script:ld.ledger.candidate.shared | Where-Object { $_.seat -like '*/tier1/*' }).Count | Should -Be 0
        # The row builder overrides on any Tier 1 card, so the Tier 2 money beside one at 0 never reaches the row (Codex, #429).
        @($script:ld.ledger.candidate.overClaims + $script:ld.ledger.candidate.shared | Where-Object { $_.seat -like '*/tier1zero/*' }).Count | Should -Be 0
    }
    It 'returns every pattern list as an array, empty or of one, in memory and in seat-sweep.json (Bugbot, #429)' {
        foreach ($name in @('newOverClaimPatterns', 'newSharedPatterns', 'candidateOverClaimPatterns', 'candidateSharedPatterns')) {
            ($script:ld.ledger.$name -is [array]) | Should -BeTrue -Because "$name is a list, whatever it holds"
        }
        $script:ld.ledger.newOverClaimPatterns.Count | Should -Be 1 -Because 'non-vacuity: a list of one'
        $script:ld.ledger.newSharedPatterns.Count | Should -Be 0 -Because 'non-vacuity: an empty list'
        $json = $script:ld.ledger | ConvertTo-Json -Depth 12
        $json | Should -Match '"newSharedPatterns":\s*\[\s*\]'
        $json | Should -Match '"newOverClaimPatterns":\s*\[\s*\{'
    }
    It 'counts the money of a card without FlaggedSkus as unattributed, and the share of booked money it can see' {
        $c = $script:ld.ledger.candidate
        $c.unattributed | Should -Be 50d
        $c.booked | Should -Be ($c.attributed + $c.unattributed)
        $c.attributed | Should -Be (74.40d + 47.04d + 302.76d + 173.28d + 10d + 300d)
        $c.attributedPercent | Should -Be ([math]::Round($c.attributed / $c.booked * 100, 1))
    }
    It 'reports a card naming a licence the seat does not hold as unheld only, not as an over-claim at price 0' {
        @($script:ld.ledger.newUnheld).Count | Should -Be 1
        $script:ld.ledger.newUnheld[0].line | Should -BeExactly 'Enterprise/pstn=True/unheld/SPE_E3: UNHELD names VISIOCLIENT, which the seat does not hold'
        @($script:ld.ledger.candidate.overClaims | Where-Object { $_.seat -like '*/unheld/*' }).Count | Should -Be 0
    }
    It 'groups cards that name a common licence transitively (A-SKU1, B-SKU1+SKU2, C-SKU2: one group against both prices)' {
        $chain = @($script:ld.ledger.candidate.overClaims | Where-Object { $_.seat -like '*/chain/*' })
        $chain.Count | Should -Be 1
        $chain[0].line | Should -BeExactly 'Enterprise/pstn=True/chain/SKU1+SKU2: CHAIN_A=100.00 + CHAIN_B=100.00 + CHAIN_C=100.00 on SKU1,SKU2 books 300.00 against 290.00'
        @($script:ld.ledger.newOverClaims | Where-Object { $_.seat -like '*/chain/*' }).Count | Should -Be 0 -Because 'it is on the baseline too: inventory, not new'
    }
    It 'prints the ledger section with its table and the new over-claim line' {
        $script:ldMd | Should -Match '## Licence ledger \(report only: it does not change the verdict\)'
        $script:ldMd | Should -Match '\| Over-claims \(a group books more than its licences cost\) \| 1 \| 2 \| 1 \|'
        $script:ldMd.Contains('SUITE_INVERSION=47.04 + TEAMS_PHONE_RIGHTSIZE=74.40 on MCOEV books 121.44 against 96.00') | Should -BeTrue
    }
    It 'never changes the verdict: a run pair that differs only in a licence price gets a new over-claim and the verdict of the same pair without prices' {
        $rec = New-SwRec -Tag 'TEAMS_PHONE_RIGHTSIZE' -Savings 74.40d -FlaggedSkus 'MCOEV'
        $mk = { param($Label, $Prices) New-SwRun -Label $Label -Seats @(New-SwSeat -Shape 'phone' -Stack 'SPE_E3+MCOEV' -RowSav 74.40d -SkuAnnual $Prices -Recs @($rec)) -Files $script:swFiles -Scenarios $script:swScenarios }
        $priced = Compare-Sw -Baseline (& $mk 'base' ([ordered]@{ SPE_E3 = 476.04d; MCOEV = 96d })) -Candidate (& $mk 'cand' ([ordered]@{ SPE_E3 = 476.04d; MCOEV = 60d }))
        $unpriced = Compare-Sw -Baseline (& $mk 'base' $null) -Candidate (& $mk 'cand' $null)
        @($priced.ledger.newOverClaims).Count | Should -Be 1 -Because 'non-vacuity: the cheaper licence makes the swap an over-claim'
        $priced.invariants.verdict | Should -BeExactly $unpriced.invariants.verdict
        @($priced.invariants.failures) | Should -Be @($unpriced.invariants.failures)
        @($priced.invariants.reviewItems) | Should -Be @($unpriced.invariants.reviewItems)
    }
    It 'skips the amount checks on a run from before the ledger (no skuAnnual) and still lists the shared claims' {
        $old = New-SwRun -Label 'old' -Seats @(New-SwSeat -Shape 'phone' -Recs @($swap, $suite)) -Files $script:swFiles -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $old -Candidate $old
        $d.ledger.candidate.pricesKnown | Should -BeFalse
        @($d.ledger.candidate.overClaims).Count | Should -Be 0
        @($d.ledger.candidate.shared).Count | Should -Be 1
        $d.ledger.candidate.shared[0].line | Should -Match 'within unpriced$'
        (Format-SeatSweepMarkdown -Diff $d) | Should -Match 'carries no licence prices'
    }
}

Describe 'Compare-SeatSweepRuns -- seats present on one side only' {
    It 'lists them and compares only the intersection' {
        $s1 = New-SwSeat -Shape 'gMbx'
        $s2 = New-SwSeat -Shape 'gNoMbx'
        $s3 = New-SwSeat -Shape 'gActive'
        $a = New-SwRun -Label 'base' -Seats @($s1, $s2) -Files $script:swFiles -Scenarios $script:swScenarios
        $b = New-SwRun -Label 'cand' -Seats @($s1, $s3) -Files $script:swFiles -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $a -Candidate $b
        @($d.seatsOnlyInBaseline) | Should -Be @('Enterprise/pstn=True/gNoMbx/SPE_E3')
        @($d.seatsOnlyInCandidate) | Should -Be @('Enterprise/pstn=True/gActive/SPE_E3')
        $d.seatsCompared | Should -Be 1
        ($d.invariants.advisories -join ' ') | Should -Match 'seat'
    }
}

Describe 'Format-SeatSweepMarkdown' {
    It 'renders the verdict, the row tables and the per-tag table from a diff' {
        $r1 = New-SwRec -Tag 'TEAMS_UNBUNDLING' -Savings 93.48 -Priority 90
        $r2 = New-SwRec -Tag 'TEAMS_UNBUNDLING' -Savings 150 -Priority 90
        $touched = $script:swFiles.Clone(); $touched['scenarios/090-TeamsUnbundling.ps1'] = 'h090-new'
        $a = New-SwRun -Label 'master' -Seats @((New-SwSeat -RowSav 93.48 -Recs @($r1))) -Files $script:swFiles -Scenarios $script:swScenarios
        $b = New-SwRun -Label 'branch' -Seats @((New-SwSeat -RowSav 150 -Recs @($r2))) -Files $touched -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $a -Candidate $b
        $md = Format-SeatSweepMarkdown -Diff $d
        $md | Should -Match '# Seat sweep'
        $md | Should -Match 'Verdict: \*\*PASS\*\*'
        $md | Should -Match 'Rows higher'
        $md | Should -Match '\| gMbx \| SPE_E3 \| 93\.48 \| 150\.00 \| 1 \|'
        $md | Should -Match '\| TEAMS_UNBUNDLING \|'
        $md | Should -Match '090-TeamsUnbundling\.ps1'
        $md | Should -Match 'master'
        $md | Should -Match 'branch'
    }
    It 'says so when there is nothing to report' {
        $a = New-SwRun -Label 'a' -Seats @((New-SwSeat)) -Files $script:swFiles -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $a -Candidate $a
        $md = Format-SeatSweepMarkdown -Diff $d
        $md | Should -Match 'No row moved'
        $md | Should -Match 'No rec was added, removed or changed'
        $md | Should -Match 'Verdict: \*\*PASS\*\*'
    }
}

Describe 'SeatSweep.Grid.psd1 -- the default grid' {
    BeforeAll {
        $script:gridPath = Join-Path $script:toolsDir 'SeatSweep.Grid.psd1'
        $script:grid = Import-PowerShellDataFile -Path $script:gridPath -SkipLimitCheck
        $script:ctxProps = @([UserContext].GetProperties() | ForEach-Object { $_.Name })
        function script:ConvertTo-GridCanonical {
            # A grid value as one string, the keys of every table sorted and every scalar tagged with its type: two values read alike only when they
            # carry the same keys, types and values (a hashtable's enumeration order is not part of its meaning).
            param($Value)
            if ($null -eq $Value) { return 'null' }
            if ($Value -is [System.Collections.IDictionary]) { return '{' + ((@($Value.Keys | Sort-Object) | ForEach-Object { "$_" + ':' + (ConvertTo-GridCanonical -Value $Value[$_]) }) -join ',') + '}' }
            if ($Value -is [System.Collections.IList]) { return '[' + ((@($Value) | ForEach-Object { ConvertTo-GridCanonical -Value $_ }) -join ',') + ']' }
            return $Value.GetType().Name + '=' + [string]$Value
        }
    }
    It 'loads as restricted-language data with every section the worker reads' {
        foreach ($k in @('Families', 'PstnData', 'Base', 'Tenant', 'TenantWithPstn', 'Traits', 'Shapes', 'Stacks', 'ServicePlans', 'RemovalTags')) {
            $script:grid.ContainsKey($k) | Should -BeTrue -Because "the worker reads $k"
        }
    }
    It 'spans both tenant families and both PstnData states' {
        @($script:grid.Families) | Should -Be @('Enterprise', 'Business')
        @($script:grid.PstnData) | Should -Be @($true, $false)
    }
    It 'names only [UserContext] properties in Base and in every trait (underscore keys are worker ops)' {
        foreach ($k in $script:grid.Base.Keys) { $script:ctxProps | Should -Contain $k -Because "Base sets $k" }
        foreach ($t in $script:grid.Traits.Keys) {
            foreach ($k in $script:grid.Traits[$t].Keys) {
                if (-not $k.StartsWith('_')) { $script:ctxProps | Should -Contain $k -Because "trait $t sets $k" }
                else { @('_Scope','_ScopeMarkers','_DropTokens', '_MacActivation', '_DisabledPlans', '_Tenant', '_TenantData', '_IntuneAppProtection', '_EntraGovernance', '_LicenseStates', '_PstnCalls') | Should -Contain $k -Because "the worker knows only these ops" }
            }
        }
    }
    It 'builds every shape from traits that exist' {
        @($script:grid.Shapes.Keys).Count | Should -BeGreaterThan 20
        foreach ($s in $script:grid.Shapes.Keys) {
            foreach ($t in @($script:grid.Shapes[$s])) { $script:grid.Traits.ContainsKey($t) | Should -BeTrue -Because "shape $s uses trait $t" }
        }
    }
    It 'sets the BF-126 fixture contract in Base (policy fields empty, not null) on a contoso seat' {
        $script:grid.Base.CaPolicies | Should -Be ''
        $script:grid.Base.RiskPolicies | Should -Be ''
        $script:grid.Base.MdoPolicyCoverage | Should -Be ''
        $script:grid.Base.UPN | Should -Match '@contoso\.com$'
        $script:grid.Base.ForwardingTarget | Should -Be '' -Because 'the class default is $null and 135 fires on it'
    }
    It 'keys the PSTN call profile by the Base UPN' {
        $script:grid.TenantWithPstn.PstnCallProfile.ContainsKey($script:grid.Base.UPN) | Should -BeTrue
        $script:grid.TenantWithPstn.PstnDataComplete | Should -BeTrue
    }
    It 'lists stacks as non-empty string arrays with no duplicate stack' {
        @($script:grid.Stacks).Count | Should -BeGreaterThan 50
        $seen = @{}
        foreach ($st in $script:grid.Stacks) {
            @($st).Count | Should -BeGreaterThan 0
            $key = (@($st) -join '+')
            $seen.ContainsKey($key) | Should -BeFalse -Because "stack $key is listed twice"
            $seen[$key] = 1
        }
    }
    It 'covers the expanded Exchange review matrix without removing an existing axis' {
        # The shape and stack counts were pinned here as numbers until 2027-01-01. Two pull requests that each added a shape rewrote
        # the same three lines and conflicted every time; the names are pinned in tests/SeatSweepGridInventory.txt instead (below).
        $script:grid.Shapes.ContainsKey('exConfirmedArchiveAbsent') | Should -BeTrue
        @($script:grid.Shapes['exConfirmedArchiveAbsent']) | Should -Contain 'archiveConfirmedAbsent'
        $confirmedAbsent = $script:grid.Traits['archiveConfirmedAbsent']
        $confirmedAbsent.MailboxHasArchive | Should -BeExactly 'False'
        $confirmedAbsent.HasArchiveMailbox | Should -BeFalse
        $confirmedAbsent.ArchiveStatus | Should -BeExactly 'None'
        $confirmedAbsent.HasCrossPremisesArchive | Should -BeFalse
        @($confirmedAbsent.MissingDataSources).Count | Should -Be 0
        $confirmedAbsent.ContainsKey('ArchiveSizeMB') | Should -BeFalse
        $script:grid.Shapes.ContainsKey('exMeasuredArchiveStaleWeb0') | Should -BeTrue
        @($script:grid.Shapes['exMeasuredArchiveStaleWeb0']) | Should -Contain 'archiveMeasuredStale0'
        $staleZero = $script:grid.Traits['archiveMeasuredStale0']
        $staleZero.ArchiveSizeMB | Should -Be 0
        $staleZero.MailboxHasArchive | Should -BeExactly 'No'
        $staleZero.HasArchiveMailbox | Should -BeFalse
        $staleZero.ArchiveStatus | Should -BeExactly 'None'
        $staleZero.HasCrossPremisesArchive | Should -BeFalse
        $staleZero.AutoExpandingArchive | Should -BeFalse
        @($staleZero.MissingDataSources).Count | Should -Be 0
        $script:grid.Shapes.ContainsKey('exArchiveReadFailedWeb') | Should -BeTrue
        @($script:grid.Shapes['exArchiveReadFailedWeb']) | Should -Contain 'archiveReadFailed'
        $failedArchiveRead = $script:grid.Traits['archiveReadFailed']
        $failedArchiveRead.MailboxHasArchive | Should -BeExactly 'No'
        $failedArchiveRead.HasArchiveMailbox | Should -BeFalse
        $failedArchiveRead.ArchiveStatus | Should -BeExactly 'None'
        $failedArchiveRead.HasCrossPremisesArchive | Should -BeFalse
        @($failedArchiveRead.MissingDataSources) | Should -Contain 'ArchiveSize'
        $failedArchiveRead.ContainsKey('ArchiveSizeMB') | Should -BeFalse
        $script:grid.Shapes.ContainsKey('exCrossPremisesArchiveWeb') | Should -BeTrue
        @($script:grid.Shapes['exCrossPremisesArchiveWeb']) | Should -Contain 'archiveCrossPremises'
        $crossPremisesArchive = $script:grid.Traits['archiveCrossPremises']
        $crossPremisesArchive.HasCrossPremisesArchive | Should -BeTrue
        @($crossPremisesArchive.MissingDataSources) | Should -Contain 'ArchiveSize'
        foreach ($pair in @(
            @{ Shape = 'gMbxArchive0'; Trait = 'archiveMeasured0'; Mb = 0 },
            @{ Shape = 'gMbxArchiveBelow'; Trait = 'archiveMeasuredBelow'; Mb = 51199 },
            @{ Shape = 'gMbxArchiveExact'; Trait = 'archiveMeasuredExact'; Mb = 51200 },
            @{ Shape = 'gMbxArchiveAbove'; Trait = 'archiveMeasuredAbove'; Mb = 51201 }
        )) {
            $script:grid.Shapes.ContainsKey($pair.Shape) | Should -BeTrue
            @($script:grid.Shapes[$pair.Shape]) | Should -Contain $pair.Trait
            $script:grid.Traits[$pair.Trait].ArchiveSizeMB | Should -Be $pair.Mb
        }
        foreach ($pair in @(
            @{ Shape = 'nonGuestArchiveWarningNative'; Trait = 'archiveWarningNative'; Mb = 46080 },
            @{ Shape = 'nonGuestArchiveWarningExpanded'; Trait = 'archiveWarningExpanded'; Mb = 92160 }
        )) {
            $script:grid.Shapes.ContainsKey($pair.Shape) | Should -BeTrue
            @($script:grid.Shapes[$pair.Shape]) | Should -Be @('exchangeRows', 'emailOnly', $pair.Trait)
            $script:grid.Traits[$pair.Trait].ArchiveSizeMB | Should -Be $pair.Mb
        }
        foreach ($shape in @('exMeasuredLegacy', 'exMeasuredLegacyArchive', 'exLegacyHold',
                              'exLegacyAutoExp', 'exLegacyLarge', 'exLegacyHoldCaMdo')) {
            $script:grid.Shapes.ContainsKey($shape) | Should -BeTrue -Because "$shape reaches the legacy-protocol assessment"
            @($script:grid.Shapes[$shape]) | Should -Contain 'legacyPop'
        }
        foreach ($pair in @(
            @{ Prefix = 'exMeasuredLegacyArchive'; Trait = 'archiveMeasured0'; Mb = 0; Suffix = '0' },
            @{ Prefix = 'exMeasuredLegacyArchive'; Trait = 'archiveMeasuredBelow'; Mb = 51199; Suffix = 'Below' },
            @{ Prefix = 'exMeasuredLegacyArchive'; Trait = 'archiveMeasuredExact'; Mb = 51200; Suffix = 'Exact' },
            @{ Prefix = 'exMeasuredLegacyArchive'; Trait = 'archiveMeasuredAbove'; Mb = 51201; Suffix = 'Above' },
            @{ Prefix = 'exMeasuredArchiveWeb'; Trait = 'archiveMeasured0'; Mb = 0; Suffix = '0' },
            @{ Prefix = 'exMeasuredArchiveWeb'; Trait = 'archiveMeasuredBelow'; Mb = 51199; Suffix = 'Below' },
            @{ Prefix = 'exMeasuredArchiveWeb'; Trait = 'archiveMeasuredExact'; Mb = 51200; Suffix = 'Exact' },
            @{ Prefix = 'exMeasuredArchiveWeb'; Trait = 'archiveMeasuredAbove'; Mb = 51201; Suffix = 'Above' }
        )) {
            $shape = "$($pair.Prefix)$($pair.Suffix)"
            $script:grid.Shapes.ContainsKey($shape) | Should -BeTrue
            @($script:grid.Shapes[$shape]) | Should -Contain $pair.Trait
            $script:grid.Traits[$pair.Trait].ArchiveSizeMB | Should -Be $pair.Mb
        }
        foreach ($stack in @('EXCHANGEENTERPRISE+EXCHANGEARCHIVE_ADDON',
                              'EXCHANGEENTERPRISE+EXCHANGEARCHIVE',
                              'EXCHANGEENTERPRISE+EXCHANGEARCHIVE_ADDON+AAD_PREMIUM',
                              'EXCHANGESTANDARD+EXCHANGEARCHIVE_ADDON',
                              'STANDARDPACK+EXCHANGEARCHIVE_ADDON',
                              'EXCHANGESTANDARD+O365_BUSINESS',
                              'EXCHANGEENTERPRISE+O365_BUSINESS')) {
            (@($script:grid.Stacks | ForEach-Object { @($_) -join '+' }) -contains $stack) | Should -BeTrue
        }
        foreach ($shape in @('disabledArchiveMeasured', 'neverArchiveMeasured', 'dormantArchiveMeasured')) {
            $script:grid.Shapes.ContainsKey($shape) | Should -BeTrue -Because "$shape keeps an archive-reading consumer reachable"
            @($script:grid.Shapes[$shape]) | Should -Contain 'archiveMeasured'
        }
        [int]$script:grid.Traits.archiveMeasured.ArchiveSizeMB | Should -Be 1536
    }
    It 'keeps RemovalTags in lockstep with the matrix guard''s typed list in tests/Scenarios.Tests.ps1' {
        $src = [System.IO.File]::ReadAllText((Join-Path $script:repoRoot 'tests\Scenarios.Tests.ps1'))
        $m = [regex]::Match($src, '\$script:ssmRemovalTags\s*=\s*@\(([^)]*)\)')
        $m.Success | Should -BeTrue -Because 'the guard declares $script:ssmRemovalTags = @(...)'
        $guardTags = @([regex]::Matches($m.Groups[1].Value, "'([A-Z0-9_]+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object)
        $guardTags.Count | Should -BeGreaterThan 10
        ((@($script:grid.RemovalTags) | Sort-Object) -join ',') | Should -Be ($guardTags -join ',')
    }
    It 'reaches the guest, dormancy, shared-mailbox, disabled-plan and non-guest axes' {
        foreach ($s in @('gMbx', 'gNoMbxCa', 'gDormant', 'gNever', 'gSharedMbx', 'gNoMbxCaDisP1', 'nonGuestNoAct')) {
            $script:grid.Shapes.ContainsKey($s) | Should -BeTrue -Because "the prototype sweep carried shape $s"
        }
    }
    It 'carries a plain disabled account and a disabled shared mailbox with no archive and no hold (2026-10-08)' {
        # 010's two paid-removal arms for a disabled account holding a licence the catalogue cannot
        # price: before these two shapes every disabled shape carried a hold, an archive or a
        # room, so the standard arm and the shared-mailbox arm had no seat of their own.
        @($script:grid.Shapes['disabledPlain']) | Should -Be @('disabled')
        @($script:grid.Shapes['disabledShared']) | Should -Be @('disabled', 'sharedMbx')
        $script:grid.Traits['disabled'].IsAccountEnabled | Should -BeFalse
        $script:grid.Traits['sharedMbx'].IsSharedMailbox | Should -BeTrue
        foreach ($t in @('disabled', 'sharedMbx')) {
            foreach ($k in @('HasArchiveMailbox', 'IsLitigationHold', 'IsRoomOrEquipment')) {
                $script:grid.Traits[$t].ContainsKey($k) | Should -BeFalse -Because "trait $t must not add the mailbox fact $k to a shape that exists to have none"
            }
        }
    }
    It 'carries a member shared mailbox with no mail and no workload activity, without and with Defender scope (2026-10-12)' {
        # 100's Copilot reclaim beside 020's booked removal: every other shared-mailbox shape carries mail,
        # which routes 100 to its watchlist, so the reclaim arm had no seat on the grid.
        @($script:grid.Shapes['nonGuestSharedMbxIdle'])    | Should -Be @('sharedMbx', 'idleMbx')
        @($script:grid.Shapes['nonGuestSharedMbxIdleMdo']) | Should -Be @('sharedMbx', 'idleMbx', 'mdo')
        $idle = $script:grid.Traits['idleMbx']
        # Each key asserted PRESENT first: a missing key reads $null, [int]$null is 0, and the composed shape would
        # silently keep the 300 mails sharedMbx sets (cubic, PR #359).
        foreach ($k in @('HasAnyActivity', 'EmailReceive', 'EmailTotal')) {
            $idle.ContainsKey($k) | Should -BeTrue -Because "idleMbx must override the $k that sharedMbx sets"
        }
        $idle.HasAnyActivity | Should -BeFalse
        [int]$idle.EmailReceive | Should -Be 0
        [int]$idle.EmailTotal | Should -Be 0
        foreach ($k in @('HasArchiveMailbox', 'IsLitigationHold', 'IsRoomOrEquipment', 'IsGuest', 'IsSharedMailbox')) {
            $idle.ContainsKey($k) | Should -BeFalse -Because "idleMbx only takes the activity away; $k belongs to the traits beside it"
        }
    }
    It 'gives every forwarding shape that must book a measured inbound row, and each kind of mail evidence a seat (audit finding 29)' {
        $trait = { param($shape) $last = @{}; foreach ($name in @($script:grid.Shapes[$shape])) { foreach ($k in $script:grid.Traits[$name].Keys) { $last[$k] = $script:grid.Traits[$name][$k] } }; $last }
        $inbound = @($script:grid.Shapes.Keys | Where-Object { $_ -like '*Inbound' })
        $inbound.Count | Should -Be 12
        foreach ($shape in $inbound) {
            $facts = & $trait $shape
            ($facts.Email.'Send Count', $facts.Email.'Receive Count', $facts.Email.'Read Count') | Should -Be @(0, 7, 0) -Because $shape
            ($facts.EmailSend, $facts.EmailReceive, $facts.EmailRead, $facts.EmailTotal) | Should -Be @(0, 7, 0, 7) -Because "$shape : the counters follow the row"
            $twin = & $trait ($shape -replace 'Inbound$', '')
            $twin.Email.'Send Count' | Should -BeGreaterThan 0 -Because "the twin of $shape sends mail"
            $twin.Email.'Send Count' | Should -Be $twin.EmailSend
        }
        (& $trait 'exForwardOneSend').Email.'Send Count' | Should -Be 1
        (& $trait 'exForwardDormantOneRead').Email.'Read Count' | Should -Be 1
        (& $trait 'exForwardMissingRead').Email.ContainsKey('Read Count') | Should -BeFalse
        (& $trait 'exForwardBlankSendTeamsWeb').Email.'Send Count' | Should -BeExactly ''
        (& $trait 'exForwardNoRowTeamsWeb').Email | Should -BeNullOrEmpty
        foreach ($shape in 'exForwardBlankSendTeamsWeb', 'exForwardNoRowTeamsWeb', 'exForwardZeroTeamsWeb') { (& $trait $shape).TeamsUsesWeb | Should -BeTrue -Because "$shape : or 050 takes the seat before 275" }
    }
    It 'names every shape and every stack of the grid in tests/SeatSweepGridInventory.txt, and nothing else' {
        # One line per shape and per stack, in place of a count: a shape or a stack that silently leaves the grid fails here by
        # name, and two pull requests that each add one touch different lines of the file, so they no longer conflict.
        $inventory = [string[]]@(Get-Content -LiteralPath (Join-Path $PSScriptRoot 'SeatSweepGridInventory.txt'))
        $inventory.Count | Should -BeGreaterThan 800 -Because 'non-vacuity: the grid has about 600 shapes and 290 stacks'
        $fromGrid = [string[]](@($script:grid.Shapes.Keys | ForEach-Object { "shape $_" }) + @($script:grid.Stacks | ForEach-Object { "stack $(@($_) -join '+')" }))
        $listed = [System.Collections.Generic.HashSet[string]]::new($inventory, [System.StringComparer]::Ordinal)
        $present = [System.Collections.Generic.HashSet[string]]::new($fromGrid, [System.StringComparer]::Ordinal)
        @($fromGrid | Where-Object { -not $listed.Contains($_) }) | Should -BeNullOrEmpty -Because 'a shape or a stack added to the grid gets its line in the inventory'
        @($inventory | Where-Object { -not $present.Contains($_) }) | Should -BeNullOrEmpty -Because 'a line whose shape or stack is gone is a seat that silently left the sweep'
    }
    It 'keeps the inventory sorted and free of duplicates, so two additions land on different lines' {
        $inventory = [string[]]@(Get-Content -LiteralPath (Join-Path $PSScriptRoot 'SeatSweepGridInventory.txt'))
        $sorted = [string[]]$inventory.Clone()
        [System.Array]::Sort($sorted, [System.StringComparer]::Ordinal)
        $inventory | Should -BeExactly $sorted -Because 'an unsorted file invites everybody to append at the end, where two additions conflict'
        @($inventory | Group-Object -CaseSensitive | Where-Object Count -gt 1) | Should -BeNullOrEmpty
        @($inventory | Where-Object { $_ -cnotmatch '^(shape|stack) \S' }) | Should -BeNullOrEmpty -Because 'every line is "shape <name>" or "stack <part numbers joined with +>"'
    }
    It 'states no seat total in the grid''s header: every pull request that added a shape rewrote that line' {
        # Until 2027-01-01 the header carried "CURRENT TOTAL: N seats (A shapes x B stacks ...)" and a test held it to the grid. The
        # sweep prints the total when it runs; the header says where the names are and where an addition is described.
        $headerText = [System.IO.File]::ReadAllText($script:gridPath)
        $headerText | Should -Not -Match 'CURRENT TOTAL'
        # The history further down still tells what the grid held at an earlier date; what may not come back is today's count.
        $headerText.Contains("$($script:grid.Shapes.Count) shapes x $(@($script:grid.Stacks).Count) stacks") | Should -BeFalse
        $headerText | Should -Match 'tests/SeatSweepGridInventory\.txt'
    }
    It 'carries the thirty audit-log traits, each with real booleans, a complete family table and a profile entry for the Base UPN, and the facts its group rests on (2026-10-22; the eight Copilot-intensity traits and the two first-party-agent traits 2026-10-24; the two Power Apps review controls 2026-10-24)' {
        # The worker hands each trait's _Tenant block to the swept tree's Set-AuditLogContextFields. A block that lost a key, a real boolean or the
        # profile's lookup key would still parse and still sweep while the stamping quietly stamped nothing, so every fact the discrimination rests on
        # is pinned: six positives that name no list (the seat carries the swept tree's own list, the real state, since 2026-10-25), seven CONFIRMED ones,
        # five zeros -- and, since 2026-10-24, the eight Copilot-intensity
        # traits (three unconfirmed, five confirmed; the exact entries of those are pinned in the It after the shape pins below) and the two first-party-agent
        # traits of the Copilot identity fix (one unconfirmed, one confirmed; their entry is pinned in a Describe of its own further down), and the two
        # Power Apps review controls of PR 4 (measured-zero tenants, coverage stated and every family confirmed, carrying a Copilot, resp. first-party-agent,
        # interaction; their entries are pinned against the traits they are copied from in the Describe of their own after the first-party-agent one).
        $upn = $script:grid.Base.UPN
        $everyFamily = @('powerapps', 'flow', 'copilot')
        $facts = @(
            @{ T = 'alLaunch';           Cover = $false; Conf = $null;          Pos = @('AppLaunches');                    Partial = @() }
            @{ T = 'alFlow';             Cover = $false; Conf = $null;          Pos = @('FlowAuthoringEvents');            Partial = @() }
            @{ T = 'alAgentAuthor';      Cover = $false; Conf = $null;          Pos = @('AgentAuthoringEvents');           Partial = @() }
            @{ T = 'alAgentChat';        Cover = $false; Conf = $null;          Pos = @('AgentInteractions');              Partial = @() }
            @{ T = 'alCopilot';          Cover = $false; Conf = $null;          Pos = @('CopilotInteractions');            Partial = @() }
            @{ T = 'alLaunchPartial';    Cover = $false; Conf = $null;          Pos = @('AppLaunches');                    Partial = @('powerapps') }
            @{ T = 'alLaunchC';          Cover = $false; Conf = $everyFamily;   Pos = @('AppLaunches');                    Partial = @() }
            @{ T = 'alFlowC';            Cover = $false; Conf = $everyFamily;   Pos = @('FlowAuthoringEvents');            Partial = @() }
            @{ T = 'alAgentAuthorC';     Cover = $false; Conf = $everyFamily;   Pos = @('AgentAuthoringEvents');           Partial = @() }
            @{ T = 'alAgentChatC';       Cover = $false; Conf = $everyFamily;   Pos = @('AgentInteractions');              Partial = @() }
            @{ T = 'alCopilotC';         Cover = $false; Conf = $everyFamily;   Pos = @('CopilotInteractions');            Partial = @() }
            @{ T = 'alLaunchPartialC';   Cover = $false; Conf = $everyFamily;   Pos = @('AppLaunches');                    Partial = @('powerapps') }
            @{ T = 'alMixedC';           Cover = $false; Conf = @('powerapps'); Pos = @('AppLaunches', 'FlowAuthoringEvents'); Partial = @() }
            @{ T = 'alZeroUnconfirmed';  Cover = $true;  Conf = 'empty';        Pos = @();                                 Partial = @() }
            @{ T = 'alZeroObserved';     Cover = $false; Conf = $everyFamily;   Pos = @();                                 Partial = @() }
            @{ T = 'alZeroMeasured';     Cover = $true;  Conf = $everyFamily;   Pos = @();                                 Partial = @() }
            @{ T = 'alZeroPartial';      Cover = $true;  Conf = $everyFamily;   Pos = @();                                 Partial = $everyFamily }
            @{ T = 'alZeroDeadPipeline'; Cover = $true;  Conf = $everyFamily;   Pos = @();                                 Partial = @(); Dead = $true }
            @{ T = 'alCopilotPrompt';         Cover = $false; Conf = $null;        Pos = @('CopilotInteractions', 'CopilotPrompts'); Partial = @() }
            @{ T = 'alCopilotPromptC';        Cover = $false; Conf = $everyFamily; Pos = @('CopilotInteractions', 'CopilotPrompts'); Partial = @() }
            @{ T = 'alCopilotTeams';          Cover = $false; Conf = $null;        Pos = @('CopilotInteractions');                   Partial = @() }
            @{ T = 'alCopilotTeamsC';         Cover = $false; Conf = $everyFamily; Pos = @('CopilotInteractions');                   Partial = @() }
            @{ T = 'alCopilotWord';           Cover = $false; Conf = $null;        Pos = @('CopilotInteractions');                   Partial = @() }
            @{ T = 'alCopilotWordC';          Cover = $false; Conf = $everyFamily; Pos = @('CopilotInteractions');                   Partial = @() }
            @{ T = 'alCopilotPromptPartialC'; Cover = $false; Conf = $everyFamily; Pos = @('CopilotInteractions', 'CopilotPrompts'); Partial = @('copilot') }
            @{ T = 'alCopilotUndatedC';       Cover = $false; Conf = $everyFamily; Pos = @('CopilotInteractions');                   Partial = @() }
            @{ T = 'alMsAgent';               Cover = $false; Conf = $null;        Pos = @('MicrosoftAgentInteractions');            Partial = @() }
            @{ T = 'alMsAgentC';              Cover = $false; Conf = $everyFamily; Pos = @('MicrosoftAgentInteractions');            Partial = @() }
            @{ T = 'alZeroMeasuredCopilot';   Cover = $true;  Conf = $everyFamily; Pos = @('CopilotInteractions');                   Partial = @() }
            @{ T = 'alZeroMeasuredMsAgent';   Cover = $true;  Conf = $everyFamily; Pos = @('MicrosoftAgentInteractions');            Partial = @() }
        )
        $facts.Count | Should -Be 30 -Because 'six unconfirmed positives, seven confirmed positives, five zeros, the eight Copilot-intensity traits, the two first-party-agent ones and the two Power Apps review controls (coverage stated, so the Power Platform counts are measured zeros beside the interaction)'
        @($script:grid.Traits.Keys | Where-Object { $_ -cmatch '^al[A-Z]' } | Sort-Object) | Should -Be @($facts | ForEach-Object { $_.T } | Sort-Object) -Because 'exactly the audit-log traits the plan names, no more and no fewer'
        foreach ($f in $facts) {
            $trait = $script:grid.Traits[$f.T]
            $why = "trait $($f.T)"
            @($trait._TenantData) | Should -Be @('AuditLogData') -Because $why
            $tenant = $trait._Tenant
            foreach ($flag in @('AuditLogLoaded', 'AuditLogComplete', 'AuditLogIngestionEnabled', 'AuditLogCoverageConfirmed')) {
                $tenant[$flag] | Should -BeOfType ([bool]) -Because "$why states $flag as a real boolean (the predicate reads nothing else as a statement)"
            }
            $tenant.AuditLogLoaded | Should -BeTrue -Because "$why is a loaded collection (the unloaded case is the test-local trait in the worker test)"
            $tenant.AuditLogIngestionEnabled | Should -BeTrue -Because $why
            $tenant.AuditLogCoverageConfirmed | Should -Be $f.Cover -Because "$why states the operator's coverage statement exactly as its group needs"
            [int]$tenant.AuditLogWindowDays | Should -Be 90 -Because $why
            if ($null -eq $f.Conf) { $tenant.ContainsKey('AuditLogConfirmedFamilies') | Should -BeFalse -Because "$why names no list of its own: the worker gives the seat the swept tree's list, the real state (2026-10-25)" }
            elseif ($f.Conf -is [string] -and $f.Conf -eq 'empty') {
                $tenant.ContainsKey('AuditLogConfirmedFamilies') | Should -BeTrue -Because "$why names an EMPTY list, so it keeps meaning 'no family confirmed' whatever the swept tree confirms (2026-10-25)"
                @($tenant.AuditLogConfirmedFamilies).Count | Should -Be 0 -Because $why
            }
            else { @($tenant.AuditLogConfirmedFamilies) | Should -Be @($f.Conf) -Because $why }
            $tenant.AuditLogProfile.ContainsKey($upn) | Should -BeTrue -Because "$why keys its profile entry by the Base UPN, which the worker passes as the lookup key"
            @($tenant.AuditLogProfile.Keys).Count | Should -Be 1 -Because $why
            $entry = $tenant.AuditLogProfile[$upn]
            @($f.Pos | Where-Object { -not $entry.ContainsKey($_) }).Count | Should -Be 0 -Because "$why carries the positive counts of its group"
            if ($f.Pos.Count -eq 0) { @($entry.Keys).Count | Should -Be 0 -Because "$why is a zero trait: an empty profile entry" }
            foreach ($family in $everyFamily) {
                $state = $tenant.AuditLogFamilies[$family]
                foreach ($flag in @('Loaded', 'Complete', 'PipelineObserved')) { $state[$flag] | Should -BeOfType ([bool]) -Because "$why $family $flag" }
                $state.Loaded | Should -BeTrue -Because "$why $family"
                $state.Complete | Should -Be ($f.Partial -notcontains $family) -Because "$why $family"
                $state.PipelineObserved | Should -Be (-not $f.ContainsKey('Dead')) -Because "$why $family"
                [int]$state.DaysRead | Should -Be ($(if ($f.Partial -contains $family) { 63 } else { 90 })) -Because "$why $family"
            }
            [bool]$tenant.AuditLogComplete | Should -Be ($f.Partial.Count -eq 0) -Because "${why}: the collection is complete only when every family is"
        }
    }
    It 'pins the exact key set of every audit-log trait, its tenant block, its family table and its profile entry, and each confirmed trait is its unconfirmed twin plus the confirmation list (2026-10-24)' {
        # Review note R-2 of the Task 2 review: a key added to BOTH Teams twins -- InactiveSignInDays = 60 in their tenant blocks -- survived this whole file, because every
        # assertion above reads the keys it expects and none says there are no others, and a twin comparison cannot see a key both twins gained. A trait is its _Tenant and
        # its _TenantData and nothing set on the seat; its tenant block holds these keys, and a confirmed trait the confirmation list besides; the family table holds the
        # three families, each with the four state keys; and a profile entry holds the keys of its group (the five zero traits' empty entries are pinned in the It above,
        # the ten Copilot ones in the It below, the two first-party-agent ones and the two Power Apps review controls in the Describes of their own further down).
        $unconfirmed = @('alLaunch', 'alFlow', 'alAgentAuthor', 'alAgentChat', 'alCopilot', 'alLaunchPartial', 'alZeroUnconfirmed', 'alCopilotPrompt', 'alCopilotTeams', 'alCopilotWord', 'alMsAgent')
        $confirmed = @('alLaunchC', 'alFlowC', 'alAgentAuthorC', 'alAgentChatC', 'alCopilotC', 'alLaunchPartialC', 'alMixedC', 'alZeroObserved', 'alZeroMeasured', 'alZeroPartial',
                       'alZeroDeadPipeline', 'alCopilotPromptC', 'alCopilotTeamsC', 'alCopilotWordC', 'alCopilotPromptPartialC', 'alCopilotUndatedC', 'alMsAgentC',
                       'alZeroMeasuredCopilot', 'alZeroMeasuredMsAgent')
        $twins = @(@('alLaunch', 'alLaunchC'), @('alFlow', 'alFlowC'), @('alAgentAuthor', 'alAgentAuthorC'), @('alAgentChat', 'alAgentChatC'), @('alCopilot', 'alCopilotC'),
                   @('alLaunchPartial', 'alLaunchPartialC'), @('alCopilotPrompt', 'alCopilotPromptC'), @('alCopilotTeams', 'alCopilotTeamsC'), @('alCopilotWord', 'alCopilotWordC'), @('alMsAgent', 'alMsAgentC'))
        $alTraits = @($script:grid.Traits.Keys | Where-Object { $_ -cmatch '^al[A-Z]' } | Sort-Object)
        @($unconfirmed + $confirmed | Sort-Object) | Should -Be $alTraits -Because 'the two literal lists name every audit-log trait once: 11 unconfirmed and 19 confirmed'
        $tenantKeys = @('AuditLogComplete', 'AuditLogCoverageConfirmed', 'AuditLogDaysRead', 'AuditLogFamilies', 'AuditLogIngestionEnabled', 'AuditLogLoaded', 'AuditLogProfile', 'AuditLogWindowDays')
        $stateKeys = @('Complete', 'DaysRead', 'Loaded', 'PipelineObserved')
        foreach ($name in $alTraits) {
            $trait = $script:grid.Traits[$name]
            @($trait.Keys | Sort-Object) | Should -Be @('_Tenant', '_TenantData') -Because "$name sets tenant data and nothing on the seat"
            $wantKeys = @($tenantKeys)
            # alZeroUnconfirmed names an EMPTY list (2026-10-25), so it carries the key though it confirms nothing.
            if ($confirmed -contains $name -or $name -eq 'alZeroUnconfirmed') { $wantKeys = @($tenantKeys + 'AuditLogConfirmedFamilies') }
            @($trait._Tenant.Keys | Sort-Object) | Should -Be @($wantKeys | Sort-Object) -Because "$name's tenant block holds exactly these keys"
            @($trait._Tenant.AuditLogFamilies.Keys | Sort-Object) | Should -Be @('copilot', 'flow', 'powerapps') -Because "$name's family table"
            foreach ($family in @('copilot', 'flow', 'powerapps')) {
                @($trait._Tenant.AuditLogFamilies[$family].Keys | Sort-Object) | Should -Be $stateKeys -Because "$name $family state"
            }
        }
        foreach ($pair in $twins) {
            $plainKeys = @($script:grid.Traits[$pair[0]]._Tenant.Keys)
            $confirmedKeys = @($script:grid.Traits[$pair[1]]._Tenant.Keys)
            @($confirmedKeys | Sort-Object) | Should -Be @($plainKeys + 'AuditLogConfirmedFamilies' | Sort-Object) -Because "$($pair[1]) is $($pair[0]) plus the confirmation list, so the pair moves a card on that fact alone"
        }
        $launch = @('AppLaunches', 'AppLastLaunchUtc', 'AppsDistinct')
        $entryKeys = [ordered]@{
            alLaunch = $launch; alLaunchC = $launch; alLaunchPartial = $launch; alLaunchPartialC = $launch; alMixedC = @($launch + 'FlowAuthoringEvents')
            alFlow = @('FlowAuthoringEvents'); alFlowC = @('FlowAuthoringEvents')
            alAgentAuthor = @('AgentAuthoringEvents'); alAgentAuthorC = @('AgentAuthoringEvents')
            alAgentChat = @('AgentInteractions'); alAgentChatC = @('AgentInteractions')
        }
        foreach ($name in $entryKeys.Keys) {
            @($script:grid.Traits[$name]._Tenant.AuditLogProfile[$script:grid.Base.UPN].Keys | Sort-Object) | Should -Be @($entryKeys[$name] | Sort-Object) -Because "$name's profile entry holds the keys of its group"
        }
    }
    It 'carries f1Fit and odSyncOnly, and builds every audit-log shape from a base seat plus the one trait its name ends in (2026-10-22)' {
        $f1 = $script:grid.Traits['f1Fit']
        foreach ($k in @('EmailTotal', 'EmailRead', 'ODTotal', 'SPTotal')) { [int]$f1[$k] | Should -Be 0 -Because "f1Fit: $k is the zero the F1 gate of 080, 081 and 265 reads" }
        (ConvertTo-StableDecimal $f1.MailboxSizeMB) | Should -BeLessThan 5 -Because 'the F1 gate wants a mailbox under 5 MB'
        $f1.UsesWeb | Should -BeTrue
        $f1.HasAnyActivity | Should -BeTrue -Because 'it keeps 050 from claiming the seat'
        $f1.Email | Should -Not -BeNullOrEmpty -Because '080 and 081 want the Exchange report row to exist'
        $f1.OneDrive | Should -Not -BeNullOrEmpty -Because '080 and 081 want the OneDrive report row to exist'
        $od = $script:grid.Traits['odSyncOnly']
        [int]$od.ODSynced | Should -BeGreaterThan 0 -Because 'the BACKGROUND_SYNC shape'
        $od.HasAnyActivity | Should -BeTrue
        foreach ($k in @('EmailTotal', 'TeamsTotal', 'SPViewed', 'UsesWeb', 'UsesDesktop', 'UsesMobile')) { $od.ContainsKey($k) | Should -BeFalse -Because "odSyncOnly is the sync-only seat: it sets no $k" }
        # base seat per shape prefix; the shape is the base plus the single trait named by its suffix (alLaunchC -> AlLaunchC)
        $bases = [ordered]@{
            nonGuestNoActBigMbx = @('bigMbx'); nonGuestNoAct = @(); nonGuestOdSyncBigMbx = @('odSyncOnly', 'bigMbx'); nonGuestOdSync = @('odSyncOnly')
            nonGuestOdSyncStale = @('odSyncOnly', 'syncStaleSignIn')
            nonGuestF1Fit = @('f1Fit'); gNoMbx = @('guest', 'noMbx'); gMbx = @('guest'); exLegacy = @('exchangeRows', 'emailOnly', 'legacyPop')
            exForwardEmailOnly = @('exchangeRows', 'emailOnly', 'b2bFwd', 'fwdInbound'); exForwardDormant = @('exchangeRows', 'b2bFwd', 'dormant', 'fwdZero')
            nonGuestDormantHold = @('dormant', 'hold')
            nonGuestEmailEntitled = @('exchangeRows', 'emailOnlyEntitled')
            # the Power Apps review card (PR 4): the active member, and the controls beside the measured zero -- a shared mailbox, a disabled account and an active admin
            nonGuestActive = @('active'); nonGuestSharedMbx = @('sharedMbx'); disabledPlain = @('disabled'); nonGuestActiveAdmin = @('active', 'admin')
        }
        $alTraits = @($script:grid.Traits.Keys | Where-Object { $_ -cmatch '^al[A-Z]' } | Sort-Object)
        $alTraits.Count | Should -Be 30
        $alShapes = [System.Collections.Generic.List[string]]::new()
        foreach ($traitName in $alTraits) {
            $suffix = 'A' + $traitName.Substring(1)
            foreach ($shape in @($script:grid.Shapes.Keys | Where-Object { $_ -clike "*$suffix" } | Sort-Object)) {
                $baseName = $shape.Substring(0, $shape.Length - $suffix.Length)
                $bases.Contains($baseName) | Should -BeTrue -Because "$shape is a known base seat ($baseName) plus $traitName"
                @($script:grid.Shapes[$shape]) | Should -Be (@($bases[$baseName]) + $traitName) -Because "$shape is $baseName plus $traitName"
                $alShapes.Add($shape)
            }
        }
        $alShapes.Count | Should -Be 90 -Because 'the audit-log shapes: 28 on nonGuestNoAct (18, the eight Copilot-intensity ones and the two first-party-agent ones), 4 big-mailbox (2, and the two first-party-agent ones), 3 sync, 2 stale-sign-in sync, 9 F1-fit (5, the two agent-authoring ones and the two first-party-agent ones), 12 guest (8, the two beside the prompt trait and the two first-party-agent ones), 5 POP3 (3, and the two first-party-agent ones), 5 forward (3, and the two first-party-agent ones), 2 hold-blocked dormant, 4 entitled email-only (a confirmed and an unconfirmed Teams-hosted Copilot interaction beside 256''s zero-Teams gate, and the two first-party-agent ones), 16 for the Power Apps review card (12 on the active member -- the five zero states, the unconfirmed launch, the four confirmed positives and the two D4 controls -- and four controls beside the measured zero: a shared mailbox, a disabled account, a dormant member on a litigation hold and an active admin)'
        @($alShapes | Sort-Object -Unique).Count | Should -Be 90 -Because 'no shape is built twice'
        foreach ($plain in @('nonGuestNoActBigMbx', 'nonGuestOdSync', 'nonGuestOdSyncBigMbx', 'nonGuestOdSyncStale', 'nonGuestF1Fit', 'nonGuestEmailEntitled', 'nonGuestActive', 'disabledPlain')) {
            @($script:grid.Shapes[$plain]) | Should -Be @($bases[$plain]) -Because "$plain is the no-trait control of its family"
        }
        @($script:grid.Shapes['nonGuestNoAct']).Count | Should -Be 0 -Because 'nonGuestNoAct is the empty base the 28 audit-log shapes build on'
    }
    It 'carries the eight Copilot-intensity traits with exactly the entries the PR 3 plan lists -- real ints, real booleans, exact text, no other key -- and the older alCopilot pair gained the day flag (2026-10-24)' {
        # The census of the PR 3 plan (Task 2) and every later consumer rests on these values: the veto reads the prompt count, the intensity sentence the
        # interactions, days, grounded count and hosts, 090 / 091 the host list by label, and the day rule (R4) the CopilotDaysVerified flag. An entry that lost a
        # key, or kept a count as text, would still parse and still sweep while a consumer read nothing (a missing key reads $null, and a blank is a state of its own).
        $upn = $script:grid.Base.UPN
        $date = '2099-01-01T00:00:00.0000000Z'
        $prompt = [ordered]@{ CopilotInteractions = 12; CopilotPrompts = 9; CopilotPromptsVerified = $true; CopilotDaysActive = 5; CopilotDaysVerified = $true; CopilotHosts = 'Teams 7; Word 3; Chat 2'; CopilotGroundedInteractions = 4; CopilotLastInteractionUtc = $date }
        $teams = [ordered]@{ CopilotInteractions = 5; CopilotPrompts = ''; CopilotDaysActive = 2; CopilotDaysVerified = $true; CopilotHosts = 'Teams 3; Word 2' }
        $word = [ordered]@{ CopilotInteractions = 5; CopilotPrompts = ''; CopilotDaysActive = 2; CopilotDaysVerified = $true; CopilotHosts = 'Word 5' }
        $undated = [ordered]@{ CopilotInteractions = 3; CopilotDaysActive = 1; CopilotDaysVerified = $false }
        $older = [ordered]@{ CopilotInteractions = 5; CopilotDaysActive = 2; CopilotDaysVerified = $true }
        $cases = @(
            @{ T = 'alCopilotPrompt'; Want = $prompt }, @{ T = 'alCopilotPromptC'; Want = $prompt }, @{ T = 'alCopilotPromptPartialC'; Want = $prompt }
            @{ T = 'alCopilotTeams'; Want = $teams }, @{ T = 'alCopilotTeamsC'; Want = $teams }
            @{ T = 'alCopilotWord'; Want = $word }, @{ T = 'alCopilotWordC'; Want = $word }
            @{ T = 'alCopilotUndatedC'; Want = $undated }
            @{ T = 'alCopilot'; Want = $older }, @{ T = 'alCopilotC'; Want = $older }
        )
        foreach ($case in $cases) {
            $entry = $script:grid.Traits[$case.T]._Tenant.AuditLogProfile[$upn]
            @($entry.Keys | Sort-Object) | Should -Be @($case.Want.Keys | Sort-Object) -Because "$($case.T) carries exactly the keys the plan lists"
            foreach ($key in $case.Want.Keys) {
                $want = $case.Want[$key]
                $entry[$key].GetType().FullName | Should -Be $want.GetType().FullName -Because "$($case.T).$key keeps its type: a real int, a real boolean or text"
                ([string]$entry[$key] -ceq [string]$want) | Should -BeTrue -Because "$($case.T).$key reads '$want'"
            }
        }
        # A confirmed trait is its unconfirmed twin with the confirmation list added and nothing else, so a pair that moves a card moves it on that fact alone.
        foreach ($pair in @(@('alCopilotPrompt', 'alCopilotPromptC'), @('alCopilotTeams', 'alCopilotTeamsC'), @('alCopilotWord', 'alCopilotWordC'), @('alCopilot', 'alCopilotC'))) {
            $plain = $script:grid.Traits[$pair[0]]._Tenant.Clone()
            $confirmed = $script:grid.Traits[$pair[1]]._Tenant.Clone()
            $plain.ContainsKey('AuditLogConfirmedFamilies') | Should -BeFalse -Because "$($pair[0]) names no list of its own (the worker gives the seat the swept tree's list)"
            @($confirmed['AuditLogConfirmedFamilies']) | Should -Be @('powerapps', 'flow', 'copilot') -Because "$($pair[1]) confirms every family"
            $confirmed.Remove('AuditLogConfirmedFamilies')
            (ConvertTo-GridCanonical -Value $confirmed) | Should -BeExactly (ConvertTo-GridCanonical -Value $plain) -Because "$($pair[1]) differs from $($pair[0]) by the confirmation list alone"
            ConvertTo-GridCanonical -Value $script:grid.Traits[$pair[0]]._TenantData | Should -BeExactly (ConvertTo-GridCanonical -Value $script:grid.Traits[$pair[1]]._TenantData)
        }
        # The partial form: the prompt trait from a copilot read of 63 of the 90 days -- the copilot family and the tenant's own complete flag move, nothing else does.
        $partial = $script:grid.Traits['alCopilotPromptPartialC']._Tenant
        $whole = $script:grid.Traits['alCopilotPromptC']._Tenant
        $partial.AuditLogComplete | Should -BeOfType ([bool])
        $partial.AuditLogComplete | Should -BeFalse
        [int]$partial.AuditLogDaysRead | Should -Be 63
        $partial.AuditLogFamilies.copilot.Complete | Should -BeOfType ([bool])
        $partial.AuditLogFamilies.copilot.Complete | Should -BeFalse
        [int]$partial.AuditLogFamilies.copilot.DaysRead | Should -Be 63
        foreach ($family in @('powerapps', 'flow')) {
            (ConvertTo-GridCanonical -Value $partial.AuditLogFamilies[$family]) | Should -BeExactly (ConvertTo-GridCanonical -Value $whole.AuditLogFamilies[$family]) -Because "the $family family of the partial trait is read in full"
        }
        $partial.AuditLogFamilies.copilot.PipelineObserved | Should -BeTrue
        $partial.AuditLogCoverageConfirmed | Should -Be $whole.AuditLogCoverageConfirmed -Because 'the coverage switch is off on both'
    }
    It 'builds the Copilot-intensity and agent-authoring shapes from the base seats whose arms the census reaches, each confirmed form beside an unconfirmed twin where the plan names one (2026-10-24)' {
        $want = [ordered]@{
            nonGuestNoActAlCopilotPrompt = @('alCopilotPrompt'); nonGuestNoActAlCopilotPromptC = @('alCopilotPromptC')
            nonGuestNoActAlCopilotTeams = @('alCopilotTeams'); nonGuestNoActAlCopilotTeamsC = @('alCopilotTeamsC')
            nonGuestNoActAlCopilotWord = @('alCopilotWord'); nonGuestNoActAlCopilotWordC = @('alCopilotWordC')
            nonGuestNoActAlCopilotPromptPartialC = @('alCopilotPromptPartialC'); nonGuestNoActAlCopilotUndatedC = @('alCopilotUndatedC')
            gNoMbxAlCopilotPrompt = @('guest', 'noMbx', 'alCopilotPrompt'); gNoMbxAlCopilotPromptC = @('guest', 'noMbx', 'alCopilotPromptC')
            nonGuestF1FitAlAgentAuthor = @('f1Fit', 'alAgentAuthor'); nonGuestF1FitAlAgentAuthorC = @('f1Fit', 'alAgentAuthorC')
            nonGuestF1FitAlAgentAuthorPvaOffC = @('f1Fit', 'alAgentAuthorC', 'disPvaO365')
        }
        $want.Count | Should -Be 13 -Because 'ten Copilot shapes and the three F1-fit authoring ones'
        foreach ($name in $want.Keys) {
            $script:grid.Shapes.ContainsKey($name) | Should -BeTrue -Because "the grid carries shape $name"
            @($script:grid.Shapes[$name]) | Should -Be @($want[$name]) -Because "$name is its base seat plus the trait its name ends in"
        }
        # The guest is the seat where 100's reclaim of an idle Copilot holder meets the log with nothing in front of it; the F1-fit seat is the one 080, 081 and 265 move to F1.
        @($script:grid.Shapes['gNoMbx']) | Should -Be @('guest', 'noMbx')
        @($script:grid.Shapes['nonGuestF1Fit']) | Should -Be @('f1Fit')
        $script:grid.Traits['guest'].IsGuest | Should -BeTrue
        # The plan-off control is the confirmed authoring shape plus the plan-off trait and nothing else, so the generic twin rule (one trait apart) holds for it.
        (@($script:grid.Shapes['nonGuestF1FitAlAgentAuthorPvaOffC']) | Where-Object { $_ -ne 'disPvaO365' }) | Should -Be @($script:grid.Shapes['nonGuestF1FitAlAgentAuthorC'])
    }
    It 'carries the entitled email-only seat beside a confirmed and an unconfirmed Teams-hosted Copilot interaction and beside three real Teams events -- the seats 256''s zero-Teams gate meets the Teams host on (2026-10-24)' {
        # 090 and 091 fire on an account that is entitled to Teams and shows no Teams activity, and the grid's emailOnly turns the entitlement OFF, so the seat 256 books beside a
        # confirmed Teams-hosted Copilot interaction (090 withdrawn by decision D2 of the audit-log lane, 256's own gate not yet reading the host) had no row on the grid. The new trait
        # keeps the Base's entitlement; teamsChat3 is the real Teams use the confirmed form must be read as; each shape is the plain seat plus one trait.
        $plainShape = @('exchangeRows', 'emailOnlyEntitled')
        @($script:grid.Shapes['nonGuestEmailEntitled']) | Should -Be $plainShape
        @($script:grid.Shapes['nonGuestEmailEntitledAlCopilotTeamsC']) | Should -Be ($plainShape + 'alCopilotTeamsC')
        @($script:grid.Shapes['nonGuestEmailEntitledAlCopilotTeams']) | Should -Be ($plainShape + 'alCopilotTeams')
        @($script:grid.Shapes['nonGuestEmailEntitledTeamsChat3']) | Should -Be ($plainShape + 'teamsChat3')
        $entitled = $script:grid.Traits['emailOnlyEntitled']
        @($entitled.Keys | Sort-Object) | Should -Be @('EmailReceive', 'EmailSend', 'EmailTotal', 'HasAnyActivity') -Because 'email alone and nothing else: no Teams, desktop, web, SharePoint or OneDrive signal and, above all, no entitlement switch'
        $entitled.ContainsKey('HasTeamsEntitlement') | Should -BeFalse -Because 'emailOnly sets it to $false, which keeps 090 and 091 off the seat; this trait leaves the Base''s value alone'
        $script:grid.Base.HasTeamsEntitlement | Should -BeTrue -Because 'the Base is entitled to Teams'
        $script:grid.Traits['emailOnly'].HasTeamsEntitlement | Should -BeFalse -Because 'non-vacuity: the older trait is the one that keeps 090 and 091 off the seat'
        [int]$entitled.EmailTotal | Should -BeGreaterThan 0 -Because '090 and 256 want mail on the seat'
        [int]$entitled.EmailTotal | Should -Be ([int]$entitled.EmailSend + [int]$entitled.EmailReceive)
        $entitled.HasAnyActivity | Should -BeTrue
        $realTeams = $script:grid.Traits['teamsChat3']
        @($realTeams.Keys | Sort-Object) | Should -Be @('TeamsChatMsg', 'TeamsTotal')
        $realTeams.TeamsTotal | Should -BeOfType ([int])
        [int]$realTeams.TeamsTotal | Should -Be 3
        [int]$realTeams.TeamsChatMsg | Should -Be 3
        # the interactions the confirmed and the unconfirmed trait stamp: three of the five are hosted in Teams, the host list every Teams host row reads
        foreach ($name in @('alCopilotTeams', 'alCopilotTeamsC')) {
            $script:grid.Traits[$name]._Tenant.AuditLogProfile[$script:grid.Base.UPN].CopilotHosts | Should -BeExactly 'Teams 3; Word 2' -Because "$name hosts three interactions in Teams"
        }
    }
    It 'holds Microsoft 365 E3 beside a Power Apps and a Power Automate licence, the stacks 050''s Power Platform note needs (2026-10-22), on Microsoft''s part numbers (2026-10-25)' {
        $keys = @($script:grid.Stacks | ForEach-Object { @($_) -join '+' })
        $keys | Should -Contain 'SPE_E3+POWERAPPS_PER_USER'
        $keys | Should -Contain 'SPE_E3+POWERAUTOMATE_ATTENDED_RPA' -Because 'Power Automate Premium, the current per-user Power Automate licence'
        $keys | Should -Contain 'SPE_E3+POWERAPPS_PER_USER+FLOW_PER_USER' -Because 'the seat where 070 booked the per user plan as included in Power Apps Premium'
        # POWER_AUTOMATE_PER_USER and POWER_AUTOMATE_PREMIUM are not in Microsoft's product list: a stack on either sweeps a seat no tenant holds.
        @($keys | Where-Object { $_ -match '(^|\+)POWER_AUTOMATE_(PER_USER|PREMIUM)(\+|$)' }) | Should -BeNullOrEmpty
    }
    It 'gives the stale-sign-in sync seat a state a real run can produce: not dormant at its own tenant''s threshold, yet past 050''s 30-day recent line (2026-10-22)' {
        # 050's Tier-1 BACKGROUND_SYNC arm needs a sign-in on record that is neither recent (050's fixed 30 days) nor dormant (DaysSinceSignIn below the
        # run's -InactiveSignInDays, UserContext.psm1; 040 and 050 both stand aside for a dormant account). So the seat needs a run started with a threshold
        # above 30, which the seat's own tenant carries; the shared Tenant keeps its 30.
        $trait = $script:grid.Traits['syncStaleSignIn']
        @($trait.Keys | Where-Object { $_ -notin @('DaysSinceSignIn', '_Tenant') }).Count | Should -Be 0 -Because 'the trait sets the sign-in age and the run''s threshold and nothing else'
        [int]$trait.DaysSinceSignIn | Should -BeGreaterOrEqual 30 -Because '050''s recent-sign-in line is a fixed 30 days'
        $threshold = [int]$trait._Tenant.InactiveSignInDays
        [int]$trait.DaysSinceSignIn | Should -BeLessThan $threshold -Because 'below the run''s own threshold the account is not dormant'
        $threshold | Should -BeGreaterThan 30 -Because 'a threshold of 30 or less would make a sign-in 30 days old dormant, and 040 and 050 would stand aside'
        $threshold | Should -BeLessOrEqual 365 -Because 'the -InactiveSignInDays parameter takes 1 to 365'
        @($trait._Tenant.Keys) | Should -Be @('InactiveSignInDays') -Because 'the seat''s tenant changes the threshold and nothing else'
        $trait.ContainsKey('_TenantData') | Should -BeFalse
        foreach ($k in @('IsDormant', 'LastSignIn', 'HasRecentNonInteractive')) { $trait.ContainsKey($k) | Should -BeFalse -Because "$k stays what the Base says: a sign-in on record, no dormancy flag, no recent non-interactive sign-in" }
        [string]::IsNullOrWhiteSpace([string]$script:grid.Base.LastSignIn) | Should -BeFalse -Because '030 and 050 read a blank last sign-in as never signed in'
        $script:grid.Base.ContainsKey('IsDormant') | Should -BeFalse
        [int]$script:grid.Tenant.InactiveSignInDays | Should -Be 30 -Because 'the shared Tenant is unchanged: only the stale-sign-in seat carries a larger threshold'
        [int]$script:grid.Base.DaysSinceSignIn | Should -BeLessThan 30 -Because 'the Base seat signed in recently, which is what puts the plain sync seat on the Review arm'
    }
    It 'reaches the guest mailbox facts that choose a replacement plan (2026-09-07), each on a plain guest mailbox' {
        # 125-GuestReview's replacement mailbox plan follows the mailbox: a hold, an
        # auto-expanding archive, 45 GB+ or an unmeasured size price Plan 2, a bounded archive
        # keeps Plan 1 off Kiosk, and a B2B-invited guest gets no mailbox leg where its mailbox
        # is idle -- mail activity, forwarding, a hold, an archive or an unmeasured per-user row
        # each keep the leg, which is what the b2b* shapes below cover. Each fact
        # needs a MEMBER-style guest shape -- the shared ones (gSharedMbxHold / gSharedMbxBig)
        # also fire 020 and 025, which is a different seat.
        foreach ($s in @('gMbxHold', 'gMbxBig', 'gMbxArchive', 'gMbxAutoExp', 'gMbxSizeUnmeasured',
                         'gMbxB2b', 'gMbxCaB2b',
                         'gMbxB2bActive', 'gMbxB2bFwd', 'gMbxB2bNoRow', 'gMbxB2bHold',
                         'gMbxB2bArchive', 'gMbxB2bAutoExp', 'gMbxB2bSizeUnmeasured', 'gMbxB2bBig')) {
            $script:grid.Shapes.ContainsKey($s) | Should -BeTrue -Because "the 2026-09-07 grid carries shape $s"
            @($script:grid.Shapes[$s]) | Should -Contain 'guest' -Because "$s is a guest shape"
            @($script:grid.Shapes[$s]) | Should -Not -Contain 'sharedMbx' -Because "$s must not be a shared mailbox"
        }
        # ROUND 2: each of the four KEPT-leg shapes carries the invitation AND exactly one
        # reason the mailbox is not idle, so a sweep can attribute what moved. Without these
        # the grid held no such seat at all and reported a zero-diff for the whole arm.
        foreach ($s in @('gMbxB2bActive', 'gMbxB2bFwd', 'gMbxB2bNoRow', 'gMbxB2bHold')) {
            @($script:grid.Shapes[$s]) | Should -Contain 'b2bInvited' -Because "$s is an invited guest"
        }
        @($script:grid.Shapes.gMbxB2bActive) | Should -Contain 'b2bActive'
        @($script:grid.Shapes.gMbxB2bFwd)    | Should -Contain 'b2bFwd'
        @($script:grid.Shapes.gMbxB2bNoRow)  | Should -Contain 'b2bNoRow'
        @($script:grid.Shapes.gMbxB2bHold)   | Should -Contain 'hold'
        [int]$script:grid.Traits.b2bActive.EmailRead | Should -BeGreaterThan 0 -Because 'measured mail activity is what keeps the leg'
        [string]::IsNullOrWhiteSpace([string]$script:grid.Traits.b2bFwd.ForwardingTarget) | Should -BeFalse
        $script:grid.Traits.b2bFwd.ForwardingIsExternal | Should -BeTrue
        @($script:grid.Traits.b2bNoRow.MissingDataSources) | Should -Contain 'EmailActivity' -Because 'the PER-USER row marker: the tenant token says only that the report downloaded'
        @($script:grid.Traits.b2bNoRow.MissingDataSources) | Should -Not -Contain 'MailboxUsage' -Because 'this trait is about the activity row, not the size'
        $script:grid.Traits.hold.IsLitigationHold | Should -BeTrue
        $script:grid.Traits.b2bActive.ContainsKey('ForwardingTarget') | Should -BeFalse -Because 'one reason per shape, so a sweep diff attributes to one cause'
        $script:grid.Traits.b2bNoRow.ContainsKey('EmailRead') | Should -BeFalse -Because 'the no-row seat must read the counters as ZEROS, which is the whole defect'
        # ROUND 3 (A2): the invitation crossed with each mailbox FACT that chooses a plan, so a
        # sweep can see the archive half of the ruling and the size axis at all. The traits are
        # the SAME ones the internal-guest shapes use, which is what makes the pair comparable.
        @($script:grid.Shapes.gMbxB2bArchive)        | Should -Contain 'archive'
        @($script:grid.Shapes.gMbxB2bAutoExp)        | Should -Contain 'autoExp'
        @($script:grid.Shapes.gMbxB2bSizeUnmeasured) | Should -Contain 'sizeUnmeasured'
        @($script:grid.Shapes.gMbxB2bBig)            | Should -Contain 'bigMbx'
        foreach ($s in @('gMbxB2bArchive', 'gMbxB2bAutoExp', 'gMbxB2bSizeUnmeasured', 'gMbxB2bBig')) {
            @($script:grid.Shapes[$s]) | Should -Contain 'b2bInvited' -Because "$s is an invited guest"
            @($script:grid.Shapes[$s]).Count | Should -Be 4 -Because "$s carries the invitation plus exactly one fact"
        }
        (ConvertTo-StableDecimal $script:grid.Traits.bigMbx.MailboxSizeMB) | Should -BeGreaterThan 46080 -Because 'the oversized trait must clear the 45 GB gate it exists to exercise'
        $script:grid.Traits.sizeUnmeasured.ContainsKey('MailboxSizeMB') | Should -BeTrue
        $null -eq $script:grid.Traits.sizeUnmeasured.MailboxSizeMB | Should -BeTrue -Because 'unmeasured is a NULL size'
        @($script:grid.Traits.sizeUnmeasured.MissingDataSources) | Should -Contain 'MailboxUsage' -Because 'null WITH the token is the RC2 unmeasured state; null without it is measured-absent'
        $script:grid.Traits.autoExp.AutoExpandingArchive | Should -BeTrue
        $script:grid.Traits.archive.ContainsKey('AutoExpandingArchive') | Should -BeFalse -Because 'the bounded-archive trait must not carry the auto-expanding fact'
        $script:grid.Traits.b2bInvited.IsB2BInvitedGuest | Should -BeTrue
    }
}

Describe 'Seat sweep grid size limit -- every loader passes -SkipLimitCheck, so the grid can grow past the data-file size cap (2026-10-24)' {
    # Import-PowerShellDataFile refuses to turn a data file above a size into a table unless the caller passes -SkipLimitCheck (Microsoft documents the default as 500 keys and a
    # maximum of 5000 AST nodes; the switch exists from PowerShell 7.2, which tools/Invoke-SeatSweep.ps1 and tools/SeatSweep.Worker.ps1 declare). The grid sat at that cap
    # (it loaded without the switch, and one more key or shape took it past) until the Power Apps review card of PR 4 of the audit-log lane took it 180 units past: it now loads only
    # with the switch, and a load without it fails with an error that does not name the cause -- "Cannot generate a PowerShell object for a ScriptBlock evaluating dynamic
    # expressions", followed by the whole file. The scan and the copy grown far past the cap stay the evidence that every loader passes the switch, whatever size the grid is.
    # Every call in tools/ and tests/ passes the switch, except the recorded readers of other, small data files. The switch lifts the
    # size cap only: the file is still read as data and never run (Microsoft Learn, Import-PowerShellDataFile; measured 2026-10-24 on pwsh 7.6.4: a data file holding a command or a
    # subexpression is refused with the switch too, and nothing in it ran).
    BeforeAll {
        # The readers of other data files, each by its file and the text of its path argument. Each must still be found, so the list cannot outlive what it names.
        $script:slOtherReaders = @(
            'tools/Invoke-LoaScriptAnalysis.ps1|-LiteralPath $settingsPath'
            'tools/LoaSuite.psm1|-LiteralPath $TimingsFile'
            'tests/LoaSuite.Tests.ps1|-LiteralPath $file'
            'tests/LoaSuite.Tests.ps1|-LiteralPath $script:pass.Timings'
            'tests/SeatSweep.Tests.ps1|-Path $script:slOverCap'
        )
        $script:slCalls = [System.Collections.Generic.List[object]]::new()
        $script:slUnparsed = [System.Collections.Generic.List[string]]::new()
        $scanned = @(Get-ChildItem -LiteralPath (Join-Path $script:repoRoot 'tools'), (Join-Path $script:repoRoot 'tests') -Recurse -File |
            Where-Object { $_.Extension -in @('.ps1', '.psm1') })
        $script:slFileCount = $scanned.Count
        foreach ($file in $scanned) {
            $tokens = $null
            $parseErrors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$parseErrors)
            $rel = $file.FullName.Substring($script:repoRoot.Length).TrimStart('\', '/').Replace('\', '/')
            # a file that does not parse could hide a loader from the scan
            if (@($parseErrors).Count -gt 0) { $script:slUnparsed.Add($rel) }
            $found = $ast.FindAll({
                    param($node)
                    # the plain name and the module-qualified one (Microsoft.PowerShell.Utility\Import-PowerShellDataFile)
                    $node -is [System.Management.Automation.Language.CommandAst] -and ([string]$node.GetCommandName() -split '\\')[-1] -eq 'Import-PowerShellDataFile'
                }, $true)
            foreach ($call in $found) {
                $hasSwitch = $false
                $argParts = [System.Collections.Generic.List[string]]::new()
                foreach ($element in @($call.CommandElements | Select-Object -Skip 1)) {
                    if ($element -is [System.Management.Automation.Language.CommandParameterAst] -and $element.ParameterName -ieq 'SkipLimitCheck') {
                        # -SkipLimitCheck:$false is no switch
                        $hasSwitch = ($null -eq $element.Argument) -or ($element.Argument.Extent.Text -ieq '$true')
                        continue
                    }
                    $argParts.Add($element.Extent.Text)
                }
                $argText = $argParts -join ' '
                $script:slCalls.Add([pscustomobject]@{ Rel = $rel; Line = $call.Extent.StartLineNumber; HasSwitch = $hasSwitch; ArgText = $argText; Key = "$rel|$argText" })
            }
        }
    }
    It 'passes -SkipLimitCheck on every Import-PowerShellDataFile call in tools/ and tests/ but the recorded readers of other data files' {
        $script:slFileCount | Should -BeGreaterThan 50 -Because 'non-vacuity: the scan read the scripts of tools/ and tests/'
        @($script:slUnparsed).Count | Should -Be 0 -Because ('a script that does not parse could hide a loader from the scan: ' + ($script:slUnparsed -join ', '))
        $offenders = @($script:slCalls | Where-Object { -not $_.HasSwitch -and $script:slOtherReaders -notcontains $_.Key } | ForEach-Object { "$($_.Rel):$($_.Line) $($_.ArgText)" })
        @($offenders).Count | Should -Be 0 -Because ('a loader of the grid without -SkipLimitCheck fails once the grid is past the size cap, with an error that does not name the cause; pass the switch (or, for a reader of another data file, record it above): ' + ($offenders -join '; '))
    }
    It 'guards the loaders it is about: the orchestrator and the worker each load the grid once with the switch, and every call that names the grid file passes it' {
        foreach ($tool in @('tools/Invoke-SeatSweep.ps1', 'tools/SeatSweep.Worker.ps1')) {
            @($script:slCalls | Where-Object { $_.Rel -eq $tool }).Count | Should -Be 1 -Because "$tool loads the grid in one place"
            @($script:slCalls | Where-Object { $_.Rel -eq $tool -and $_.HasSwitch }).Count | Should -Be 1 -Because "$tool loads the grid with -SkipLimitCheck"
        }
        $byName = @($script:slCalls | Where-Object { $_.ArgText -like '*SeatSweep.Grid.psd1*' })
        $byName.Count | Should -BeGreaterOrEqual 20 -Because 'non-vacuity: the tests that read the grid file by name'
        @($byName | Where-Object { -not $_.HasSwitch }).Count | Should -Be 0 -Because 'every call that names the grid file passes the switch'
    }
    It 'still finds every recorded reader of another data file, without the switch' {
        foreach ($key in $script:slOtherReaders) {
            @($script:slCalls | Where-Object { $_.Key -eq $key -and -not $_.HasSwitch }).Count | Should -BeGreaterThan 0 -Because "the recorded reader $key must still exist; drop it from the list when it goes"
        }
    }
    It 'loads the default grid' {
        $loaded = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $loaded.Shapes.Count | Should -BeGreaterThan 300 -Because 'non-vacuity: what loaded is the grid'
    }
    It 'refuses a copy grown far past the cap without the switch, loads it with the switch, and sweeps it end to end through the orchestrator and the worker' {
        $text = [System.IO.File]::ReadAllText((Join-Path $script:toolsDir 'SeatSweep.Grid.psd1'))
        $eol = "`n"
        if ($text.Contains("`r`n")) { $eol = "`r`n" }
        $shapesAnchor = "    Shapes = @{$eol"
        ($text.Split(@($shapesAnchor), [System.StringSplitOptions]::None).Count - 1) | Should -Be 1 -Because 'the copy is grown at its Shapes list'
        # 600 shapes of two traits each add about 2,400 units to a grid that is itself past the largest size that loads (since PR 4 of the audit-log lane, by 180): far past it, so the loads below cannot pass by a margin.
        $filler = [System.Text.StringBuilder]::new()
        foreach ($i in 1..600) { [void]$filler.Append(('        zzCapFiller{0:000} = @(''bigMbx'', ''alMsAgentC''){1}' -f $i, $eol)) }
        $script:slOverCap = Join-Path $TestDrive 'grid-over-cap.psd1'
        [System.IO.File]::WriteAllText($script:slOverCap, $text.Replace($shapesAnchor, $shapesAnchor + $filler.ToString()), [System.Text.Encoding]::ASCII)

        $refused = ''
        try { $null = Import-PowerShellDataFile -Path $script:slOverCap } catch { $refused = ($_.Exception.Message -split "\r?\n")[0] }
        $refused | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the copy is past the cap, so a load without the switch fails and the loads below prove the switch'

        $real = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $grown = Import-PowerShellDataFile -Path $script:slOverCap -SkipLimitCheck
        $grown.Shapes.Count | Should -Be ($real.Shapes.Count + 600) -Because 'the switch loads the whole copy'

        $out = Join-Path $TestDrive 'over-cap'
        $result = & (Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1') -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot -GridPath $script:slOverCap `
            -Families 'Enterprise' -PstnData $false -Shapes @('zzCapFiller001', 'nonGuestNoAct') -Stacks @('SPE_E3') `
            -OutputDirectory $out -BaselineLabel 'left' -CandidateLabel 'right' -PassThru 6>&1
        $diff = @($result | Where-Object { $_ -isnot [string] -and $null -ne $_.PSObject.Properties['invariants'] })[0]
        $diff | Should -Not -BeNullOrEmpty -Because 'the orchestrator loaded the copy and returned its comparison'
        $diff.invariants.verdict | Should -Be 'PASS'
        $diff.seatsCompared | Should -Be 2
        foreach ($side in @('baseline', 'candidate')) {
            $run = Get-Content (Join-Path $out "run-$side.json") -Raw | ConvertFrom-Json
            @($run.seats | Where-Object { $_.shape -eq 'zzCapFiller001' }).Count | Should -Be 1 -Because "${side}: the worker built the seat only the grown copy declares"
            $run.scenarioErrors | Should -Be 0 -Because $side
        }
    }
}

Describe 'Seat sweep grid first-party-agent traits and shapes (2026-10-24, the Copilot identity fix)' {
    BeforeAll {
        Import-Module (Join-Path $script:repoRoot 'modules\Helpers.psm1') -Force -DisableNameChecking
        $script:fpGrid = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $script:fpUpn = $script:fpGrid.Base.UPN
        $script:fpCtxProps = @([UserContext].GetProperties() | ForEach-Object { $_.Name })
        function script:ConvertTo-FpCanonical {
            # A grid value as one string, the keys of every table sorted and every scalar tagged with its type.
            param($Value)
            if ($null -eq $Value) { return 'null' }
            if ($Value -is [System.Collections.IDictionary]) { return '{' + ((@($Value.Keys | Sort-Object) | ForEach-Object { "$_" + ':' + (ConvertTo-FpCanonical -Value $Value[$_]) }) -join ',') + '}' }
            if ($Value -is [System.Collections.IList]) { return '[' + ((@($Value) | ForEach-Object { ConvertTo-FpCanonical -Value $_ }) -join ',') + ']' }
            return $Value.GetType().Name + '=' + [string]$Value
        }
    }
    It 'carries the two first-party-agent traits with one key in the entry, MicrosoftAgentInteractions = 6 as a real int, and the confirmed trait is the unconfirmed one plus the confirmation list' {
        # The Copilot identity fix (ledger ID-8): an interaction with a Microsoft first-party agent is a person at work and nothing else. The entry holds the one count the collector
        # writes for an account whose only record is such an interaction. A count that lost its type (a text 6), a second key that makes the seat something else or a confirmation list
        # that drifted would still parse and still sweep, so each key is pinned by name, type and value, and the pair by the one fact that tells it apart.
        $want = [ordered]@{ MicrosoftAgentInteractions = 6 }
        foreach ($name in @('alMsAgent', 'alMsAgentC')) {
            $entry = $script:fpGrid.Traits[$name]._Tenant.AuditLogProfile[$script:fpUpn]
            @($entry.Keys | Sort-Object) | Should -Be @($want.Keys | Sort-Object) -Because "$name carries exactly the keys the plan lists, and no other"
            foreach ($key in $want.Keys) {
                $entry[$key].GetType().FullName | Should -Be $want[$key].GetType().FullName -Because "$name.$key keeps its type: a real int"
                ([string]$entry[$key] -ceq [string]$want[$key]) | Should -BeTrue -Because "$name.$key reads '$($want[$key])'"
            }
        }
        $plain = $script:fpGrid.Traits['alMsAgent']._Tenant.Clone()
        $confirmed = $script:fpGrid.Traits['alMsAgentC']._Tenant.Clone()
        $plain.ContainsKey('AuditLogConfirmedFamilies') | Should -BeFalse -Because 'alMsAgent names no list of its own (the worker gives the seat the swept tree''s list)'
        @($confirmed['AuditLogConfirmedFamilies']) | Should -Be @('powerapps', 'flow', 'copilot') -Because 'alMsAgentC confirms every family'
        $confirmed.Remove('AuditLogConfirmedFamilies')
        (ConvertTo-FpCanonical -Value $confirmed) | Should -BeExactly (ConvertTo-FpCanonical -Value $plain) -Because 'alMsAgentC differs from alMsAgent by the confirmation list alone, so the pair moves a card on that fact alone'
        ConvertTo-FpCanonical -Value $script:fpGrid.Traits['alMsAgent']._TenantData | Should -BeExactly (ConvertTo-FpCanonical -Value $script:fpGrid.Traits['alMsAgentC']._TenantData)
        # The key is new: no older trait carries it, so nothing but these two traits can move when the stamper starts reading it -- and, since the Power Apps review card of PR 4, the control
        # built on alMsAgentC's entry (alZeroMeasuredMsAgent, a measured-zero tenant carrying that entry copied key for key; the Describe on the review controls pins the copy).
        foreach ($name in @($script:fpGrid.Traits.Keys | Where-Object { $_ -cmatch '^al[A-Z]' -and $_ -notin @('alMsAgent', 'alMsAgentC', 'alZeroMeasuredMsAgent') } | Sort-Object)) {
            $script:fpGrid.Traits[$name]._Tenant.AuditLogProfile[$script:fpUpn].ContainsKey('MicrosoftAgentInteractions') | Should -BeFalse -Because "$name predates the fix and must not carry the new key"
        }
    }
    It 'builds the first-party-agent shapes on the seven base seats the audit-log consumers meet the interaction on, each confirmed form beside an unconfirmed twin, each with its no-audit twin in the grid' {
        # nonGuestNoAct is 050's NO_ACTIVITY seat and, on a stack that holds Copilot, the idle Copilot holder of 100 (the stack decides holding): the seven consumer groups of the
        # plan are six base seats. 125's guest without a mailbox, 135's dormant forward, 130's POP3-only mailbox, and the two controls, the F1-fit seat (080, 081 and 265) and the
        # entitled email-only seat (090, 091 and 256); and, added later the same day, the 58.6 GB mailbox, 170's side of 050's gate -- fourteen shapes.
        $want = [ordered]@{
            nonGuestNoActAlMsAgentC = @('alMsAgentC'); nonGuestNoActAlMsAgent = @('alMsAgent')
            gNoMbxAlMsAgentC = @('guest', 'noMbx', 'alMsAgentC'); gNoMbxAlMsAgent = @('guest', 'noMbx', 'alMsAgent')
            exForwardDormantAlMsAgentC = @('exchangeRows', 'b2bFwd', 'dormant', 'fwdZero', 'alMsAgentC'); exForwardDormantAlMsAgent = @('exchangeRows', 'b2bFwd', 'dormant', 'fwdZero', 'alMsAgent')
            exLegacyAlMsAgentC = @('exchangeRows', 'emailOnly', 'legacyPop', 'alMsAgentC'); exLegacyAlMsAgent = @('exchangeRows', 'emailOnly', 'legacyPop', 'alMsAgent')
            nonGuestF1FitAlMsAgentC = @('f1Fit', 'alMsAgentC'); nonGuestF1FitAlMsAgent = @('f1Fit', 'alMsAgent')
            nonGuestEmailEntitledAlMsAgentC = @('exchangeRows', 'emailOnlyEntitled', 'alMsAgentC'); nonGuestEmailEntitledAlMsAgent = @('exchangeRows', 'emailOnlyEntitled', 'alMsAgent')
            nonGuestNoActBigMbxAlMsAgentC = @('bigMbx', 'alMsAgentC'); nonGuestNoActBigMbxAlMsAgent = @('bigMbx', 'alMsAgent')
        }
        $want.Count | Should -Be 14 -Because 'seven base seats, each with a confirmed form and an unconfirmed twin'
        @($script:fpGrid.Shapes.Keys | Where-Object { $_ -cmatch 'AlMsAgent' }).Count | Should -Be 14 -Because 'no first-party-agent shape beyond the fourteen'
        $plainSeats = @{}
        foreach ($shapeName in $script:fpGrid.Shapes.Keys) { $plainSeats[(@($script:fpGrid.Shapes[$shapeName]) -join ',')] = $shapeName }
        foreach ($name in $want.Keys) {
            $script:fpGrid.Shapes.ContainsKey($name) | Should -BeTrue -Because "the grid carries shape $name"
            @($script:fpGrid.Shapes[$name]) | Should -Be @($want[$name]) -Because "$name is its base seat plus the trait its name ends in"
            # the no-audit twin: the same seat without the trait is a shape of its own, the seat this one must book exactly like on a tree from before the fix
            $withoutTrait = (@($want[$name] | Where-Object { $_ -notin @('alMsAgent', 'alMsAgentC') }) -join ',')
            $plainSeats.ContainsKey($withoutTrait) | Should -BeTrue -Because "$name needs its no-audit twin ($withoutTrait) in the grid"
            # the confirmed form is the unconfirmed twin with the trait swapped for its confirmed form
            if ($name.EndsWith('AlMsAgentC', [System.StringComparison]::Ordinal)) {
                $twinName = $name.Substring(0, $name.Length - 1)
                $script:fpGrid.Shapes.ContainsKey($twinName) | Should -BeTrue -Because "$name needs its unconfirmed twin $twinName"
                @($script:fpGrid.Shapes[$name] | ForEach-Object { if ($_ -ceq 'alMsAgentC') { 'alMsAgent' } else { $_ } }) | Should -Be @($script:fpGrid.Shapes[$twinName]) -Because "$name is $twinName with the confirmed trait"
            }
        }
    }
    It 'builds no seat twice: no two shapes that carry an audit-log trait have the same trait list, so an idle Copilot holder (the member with no activity on a stack that holds Copilot) has no shape of its own' {
        $seen = @{}
        foreach ($shapeName in @($script:fpGrid.Shapes.Keys | Sort-Object)) {
            $traitList = @($script:fpGrid.Shapes[$shapeName])
            if (@($traitList | Where-Object { $_ -cmatch '^al[A-Z]' }).Count -eq 0) { continue }
            $seatKey = $traitList -join ','
            $seen.ContainsKey($seatKey) | Should -BeFalse -Because "shape $shapeName carries the same traits as $($seen[$seatKey]): the same seat twice doubles its sweep cost and tells a census nothing"
            $seen[$seatKey] = $shapeName
        }
        $seen.Count | Should -BeGreaterThan 60 -Because 'non-vacuity: the grid carries 91 shapes with an audit-log trait, and a loop over none would pass'
    }
    It 'stamps the sparse entry exactly as the complete entry the collector writes for an account whose only record is a first-party-agent interaction: <Regime>' -ForEach @(
        @{ Regime = 'the coverage statement off, the state of every positive trait'; Coverage = $false }
        @{ Regime = 'an absence the log can measure, coverage stated with every family confirmed and read whole'; Coverage = $true }
    ) {
        # ConvertTo-AuditLogProfileEntry's entry for such an account: every count 0 or blank, the two verified flags false (neither is verified without a Copilot interaction), and the
        # one count. The traits carry only the count (the rest was left out while the grid file was at its size cap), which is the same entry to the stamping -- a count the entry does not hold reads as the zero or
        # the blank of the complete one -- in both regimes: unread while the absence cannot be measured, a measured 0 when it can.
        $complete = @{
            AppLaunches = 0; AppsDistinct = 0; AppLastLaunchUtc = ''; FlowAuthoringEvents = 0
            CopilotInteractions = 0; CopilotPrompts = ''; CopilotPromptsVerified = $false; CopilotDaysVerified = $false; CopilotDaysActive = 0
            CopilotLastInteractionUtc = ''; CopilotHosts = ''; CopilotGroundedInteractions = 0; CopilotPluginsEnabled = 0
            AgentInteractions = 0; AgentAuthoringEvents = 0; CopilotOtherInteractions = 0; MicrosoftAgentInteractions = 6
        }
        foreach ($name in @('alMsAgent', 'alMsAgentC')) {
            $block = $script:fpGrid.Traits[$name]._Tenant
            $sparseTenant = $block.Clone()
            $completeTenant = $block.Clone()
            foreach ($tenantCopy in @($sparseTenant, $completeTenant)) {
                $tenantCopy['AuditLogCoverageConfirmed'] = $Coverage
                # An absence the log can measure also needs the family confirmed (condition 5 of Test-AuditLogAbsenceMeasurable): the unconfirmed trait gets the list for this regime alone.
                if ($Coverage) { $tenantCopy['AuditLogConfirmedFamilies'] = @('powerapps', 'flow', 'copilot') }
            }
            $completeTenant['AuditLogProfile'] = @{ $script:fpUpn = $complete }
            $sparseCtx = [UserContext]::new()
            $completeCtx = [UserContext]::new()
            Set-AuditLogContextFields -Ctx $sparseCtx -Upn $script:fpUpn -Tenant $sparseTenant
            Set-AuditLogContextFields -Ctx $completeCtx -Upn $script:fpUpn -Tenant $completeTenant
            $differ = [System.Collections.Generic.List[string]]::new()
            foreach ($prop in $script:fpCtxProps) {
                $a = $sparseCtx.$prop
                $b = $completeCtx.$prop
                $typeA = if ($null -eq $a) { 'null' } else { $a.GetType().FullName }
                $typeB = if ($null -eq $b) { 'null' } else { $b.GetType().FullName }
                if ($typeA -ne $typeB -or [string]$a -cne [string]$b) { $differ.Add("$prop (sparse [$typeA] '$a', complete [$typeB] '$b')") }
            }
            @($differ).Count | Should -Be 0 -Because ("${name}: the stamping must read the sparse entry as it reads the complete one, and differs on " + ($differ -join '; '))
            # non-vacuity: the regime is the one it names, a measured 0 where the absence can be measured and nothing where it cannot
            if ($Coverage) { $sparseCtx.CopilotInteractions | Should -BeOfType ([int]) -Because "${name}: a measurable absence stamps a real 0 for a count the entry does not hold" }
            else { ($sparseCtx.CopilotInteractions -is [string] -and $sparseCtx.CopilotInteractions -eq '') | Should -BeTrue -Because "${name}: an absence nobody can measure stamps nothing" }
            # a tree that knows the count (the property exists) stamps the entry's 6 as a real int
            if ($script:fpCtxProps -contains 'MicrosoftAgentInteractions') {
                $sparseCtx.MicrosoftAgentInteractions | Should -BeOfType ([int]) -Because "${name}: the stamper reads the key the trait carries"
                $sparseCtx.MicrosoftAgentInteractions | Should -Be 6 -Because "${name}: the stamper copies the positive count"
            }
        }
    }
}

Describe 'Seat sweep grid Power Apps review traits, shapes and stack (2026-10-24, PR 4 of the audit-log lane)' {
    # Scenario 283 points the consultant at a Power Apps Premium licence on an enabled member (not a guest, a shared mailbox or a room; an admin is NOT excluded) whose four Power Platform
    # counts -- canvas-app launches, flow authoring, Copilot Studio agent interactions and authoring -- the confirmed audit log MEASURES at zero, and it books nothing. The grid gives it the
    # seats that tell its trigger from every other state of the clause (the active member beside each), the two controls of decision D4 (a Copilot, resp. first-party-agent, interaction on a
    # seat whose Power Platform counts are measured zeros: a person at work and not Power Apps use, so the card still fires), four controls beside the measured zero (one gate each, the admin
    # one must fire) and the per app plan stack (decision D2). What the worker builds from them is observed in the Describe on the sweep that follows the audit-log stamping one.
    BeforeAll {
        $script:prGrid = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $script:prUpn = $script:prGrid.Base.UPN
        function script:ConvertTo-PrCanonical {
            # A grid value as one string, the keys of every table sorted and every scalar tagged with its type.
            param($Value)
            if ($null -eq $Value) { return 'null' }
            if ($Value -is [System.Collections.IDictionary]) { return '{' + ((@($Value.Keys | Sort-Object) | ForEach-Object { "$_" + ':' + (ConvertTo-PrCanonical -Value $Value[$_]) }) -join ',') + '}' }
            if ($Value -is [System.Collections.IList]) { return '[' + ((@($Value) | ForEach-Object { ConvertTo-PrCanonical -Value $_ }) -join ',') + ']' }
            return $Value.GetType().Name + '=' + [string]$Value
        }
    }
    It 'builds each D4 control as alZeroMeasured''s tenant with alCopilotC''s, resp. alMsAgentC''s, profile entry copied key for key, so the Power Platform counts are measured zeros beside the interaction' {
        # E1 of the plan measured both as MeasuredZero with Test-AuditLogHumanUse True. The entry is the whole difference from the plain measured zero: an empty entry would make the control the
        # seat it controls against, a Power Platform count in it would make the zero a positive, and a tenant block that drifted from alZeroMeasured's (the coverage statement, a confirmation,
        # a family read in part) would make it a zero the clause does not call measured.
        $zero = $script:prGrid.Traits['alZeroMeasured']
        $powerPlatformKeys = @('AppLaunches', 'AppsDistinct', 'AppLastLaunchUtc', 'FlowAuthoringEvents', 'AgentInteractions', 'AgentAuthoringEvents')
        $cases = @(
            @{ T = 'alZeroMeasuredCopilot'; From = 'alCopilotC' }
            @{ T = 'alZeroMeasuredMsAgent'; From = 'alMsAgentC' }
        )
        foreach ($case in $cases) {
            $trait = $script:prGrid.Traits[$case.T]
            @($trait.Keys | Sort-Object) | Should -Be @('_Tenant', '_TenantData') -Because "$($case.T) sets tenant data and nothing on the seat"
            $entry = $trait._Tenant.AuditLogProfile[$script:prUpn]
            $source = $script:prGrid.Traits[$case.From]._Tenant.AuditLogProfile[$script:prUpn]
            @($entry.Keys).Count | Should -BeGreaterThan 0 -Because "$($case.T) carries the interaction: an empty entry is the plain measured zero, the seat this control is not"
            (ConvertTo-PrCanonical -Value $entry) | Should -BeExactly (ConvertTo-PrCanonical -Value $source) -Because "$($case.T)'s entry is $($case.From)'s, key for key, type for type and value for value"
            foreach ($key in $powerPlatformKeys) { $entry.ContainsKey($key) | Should -BeFalse -Because "$($case.T)'s entry holds no Power Platform count ($key), which is what makes those counts measured zeros" }
            $rest = $trait._Tenant.Clone()
            $rest.Remove('AuditLogProfile')
            $zeroRest = $zero._Tenant.Clone()
            $zeroRest.Remove('AuditLogProfile')
            (ConvertTo-PrCanonical -Value $rest) | Should -BeExactly (ConvertTo-PrCanonical -Value $zeroRest) -Because "$($case.T) is alZeroMeasured's tenant but for the profile entry"
            (ConvertTo-PrCanonical -Value $trait._TenantData) | Should -BeExactly (ConvertTo-PrCanonical -Value $zero._TenantData) -Because $case.T
            $trait._Tenant.AuditLogCoverageConfirmed | Should -BeOfType ([bool]) -Because "$($case.T) states the coverage switch as a real boolean"
            $trait._Tenant.AuditLogCoverageConfirmed | Should -BeTrue -Because "$($case.T): the operator's coverage statement is what lets a zero be measured"
            @($trait._Tenant.AuditLogConfirmedFamilies) | Should -Be @('powerapps', 'flow', 'copilot') -Because "$($case.T) confirms every family"
        }
        # non-vacuity: the plain measured zero carries an empty entry, and the two sources carry the interactions the controls copy
        @($zero._Tenant.AuditLogProfile[$script:prUpn].Keys).Count | Should -Be 0
        $script:prGrid.Traits['alCopilotC']._Tenant.AuditLogProfile[$script:prUpn].CopilotInteractions | Should -Be 5
        $script:prGrid.Traits['alMsAgentC']._Tenant.AuditLogProfile[$script:prUpn].MicrosoftAgentInteractions | Should -Be 6
    }
    It 'builds the sixteen review shapes, each its base seat plus the one trait its name ends in: the active member beside twelve audit-log traits, and four controls beside the measured zero' {
        $want = [ordered]@{
            nonGuestActiveAlZeroMeasured        = @('active', 'alZeroMeasured')
            nonGuestActiveAlZeroObserved        = @('active', 'alZeroObserved')
            nonGuestActiveAlZeroUnconfirmed     = @('active', 'alZeroUnconfirmed')
            nonGuestActiveAlZeroPartial         = @('active', 'alZeroPartial')
            nonGuestActiveAlZeroDeadPipeline    = @('active', 'alZeroDeadPipeline')
            nonGuestActiveAlLaunch              = @('active', 'alLaunch')
            nonGuestActiveAlLaunchC             = @('active', 'alLaunchC')
            nonGuestActiveAlFlowC               = @('active', 'alFlowC')
            nonGuestActiveAlAgentChatC          = @('active', 'alAgentChatC')
            nonGuestActiveAlAgentAuthorC        = @('active', 'alAgentAuthorC')
            nonGuestActiveAlZeroMeasuredCopilot = @('active', 'alZeroMeasuredCopilot')
            nonGuestActiveAlZeroMeasuredMsAgent = @('active', 'alZeroMeasuredMsAgent')
            nonGuestSharedMbxAlZeroMeasured     = @('sharedMbx', 'alZeroMeasured')
            disabledPlainAlZeroMeasured         = @('disabled', 'alZeroMeasured')
            nonGuestDormantHoldAlZeroMeasured   = @('dormant', 'hold', 'alZeroMeasured')
            nonGuestActiveAdminAlZeroMeasured   = @('active', 'admin', 'alZeroMeasured')
        }
        $want.Count | Should -Be 16 -Because 'twelve on the active member (the five zero states, the unconfirmed launch, the four confirmed positives, the two D4 controls) and four controls'
        foreach ($name in $want.Keys) {
            $script:prGrid.Shapes.ContainsKey($name) | Should -BeTrue -Because "the grid carries shape $name"
            @($script:prGrid.Shapes[$name]) | Should -Be @($want[$name]) -Because "$name is its base seat plus the trait its name ends in"
        }
        @($want.Keys | Where-Object { $_ -clike 'nonGuestActiveAl*' }).Count | Should -Be 12 -Because 'the twelve states the active member is crossed with'
        @($script:prGrid.Shapes['nonGuestActive']) | Should -Be @('active') -Because 'the plain active member is the base of the twelve, and the no-trait control of the family'
        # the older measured-zero shapes the review is read beside: the guest and the member with no activity (two more gates), and the F1-fit seat (080, 081 and 265 offer it F1: right-sizes, not routes)
        @($script:prGrid.Shapes['gNoMbxAlZeroMeasured']) | Should -Be @('guest', 'noMbx', 'alZeroMeasured')
        @($script:prGrid.Shapes['nonGuestNoActAlZeroMeasured']) | Should -Be @('alZeroMeasured')
        @($script:prGrid.Shapes['nonGuestF1FitAlZeroMeasured']) | Should -Be @('f1Fit', 'alZeroMeasured')
    }
    It 'gives each control the one fact that exercises its gate, keeps the active member clear of every gate, and builds the admin control to FIRE (an admin is not excluded)' {
        $t = $script:prGrid.Traits
        $t['sharedMbx'].IsSharedMailbox | Should -BeTrue -Because 'the shared-mailbox gate'
        $t['disabled'].IsAccountEnabled | Should -BeFalse -Because 'the enabled gate'
        $t['dormant'].IsDormant | Should -BeTrue -Because '040''s DORMANT removal, the dormancy route'
        $t['hold'].IsLitigationHold | Should -BeTrue -Because 'the litigation hold that makes that removal hold-blocked'
        $t['guest'].IsGuest | Should -BeTrue -Because 'the guest gate (the older gNoMbxAlZeroMeasured)'
        $t['admin'].IsAdmin | Should -BeTrue -Because 'the admin control is an admin'
        # the active member sets none of the facts a gate reads, and the Base seat is enabled: every gate of the card is met on it
        foreach ($k in @('IsGuest', 'IsSharedMailbox', 'IsRoomOrEquipment', 'IsAccountEnabled', 'IsDormant', 'IsLitigationHold', 'IsAdmin')) {
            $t['active'].ContainsKey($k) | Should -BeFalse -Because "the active member sets no $k"
        }
        $script:prGrid.Base.IsAccountEnabled | Should -BeTrue -Because 'the Base seat is enabled, so the active member is'
        # the admin control is the active member plus the admin trait and nothing that trips another gate, so it is the one control that must fire
        $admin = @($script:prGrid.Shapes['nonGuestActiveAdminAlZeroMeasured'])
        $admin | Should -Be @('active', 'admin', 'alZeroMeasured')
        foreach ($gate in @('guest', 'noMbx', 'sharedMbx', 'idleMbx', 'room', 'disabled', 'dormant', 'never', 'hold')) { $admin | Should -Not -Contain $gate -Because "the admin control must fire, so it carries no $gate trait" }
        # the other three controls carry exactly the gate trait(s) beside the audit trait, and nothing that would make a second gate stand down for them
        @($script:prGrid.Shapes['nonGuestSharedMbxAlZeroMeasured']) | Should -Be @('sharedMbx', 'alZeroMeasured')
        @($script:prGrid.Shapes['disabledPlainAlZeroMeasured']) | Should -Be @('disabled', 'alZeroMeasured')
        @($script:prGrid.Shapes['nonGuestDormantHoldAlZeroMeasured']) | Should -Be @('dormant', 'hold', 'alZeroMeasured')
    }
    It 'holds Microsoft 365 E3 beside the Power Apps per app plan once -- the control of the card''s licence gate (decision D2) -- and keeps the stacks that hold Power Apps Premium' {
        $keys = @($script:prGrid.Stacks | ForEach-Object { @($_) -join '+' })
        @($keys | Where-Object { $_ -ceq 'SPE_E3+POWERAPPS_PER_APP' }).Count | Should -Be 1 -Because 'the per app plan is held beside the suite once'
        $keys | Should -Contain 'SPE_E3+POWERAPPS_PER_USER' -Because 'the stack the control stands beside, which carries the card'
        $keys | Should -Contain 'POWERAPPS_PER_USER' -Because 'Power Apps Premium alone, the older stack that carries the card too'
        $stack = @($script:prGrid.Stacks | Where-Object { (@($_) -join '+') -ceq 'SPE_E3+POWERAPPS_PER_APP' })[0]
        @($stack) | Should -Be @('SPE_E3', 'POWERAPPS_PER_APP') -Because 'the control holds the suite and the per app plan'
        @($stack) | Should -Not -Contain 'POWERAPPS_PER_USER' -Because 'the control holds the per app plan and NOT Power Apps Premium: a per app plan alone must never reach the card'
    }
}

Describe 'SeatSweep.Grid.psd1 -- every stack names licences the catalogue knows (2026-10-01)' {
    # A misspelt part number in a stack raises no error: the worker prices it at 0, finds no
    # bundle row, and the stack quietly sweeps the unknown-licence path instead of the class it
    # was added for -- a typo in both 2026-10-01 stacks kept every structure pin above green
    # (round-1 adversarial review). So every spelling must be a catalogue part number unless it
    # is on the recorded list below.
    BeforeAll {
        Import-Module (Join-Path $script:repoRoot 'modules\Helpers.psm1') -Force -DisableNameChecking
        $null = Initialize-SkuData -ScriptRoot $script:repoRoot -WarningAction SilentlyContinue
        $script:skGrid = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        # Spellings the catalogue does not carry, each on purpose or on record:
        #   ZZ_TOTALLY_UNKNOWN_SUITE -- the deliberate unknown suite, alone and beside a known one;
        #   the two EEA no-Teams spellings -- ported verbatim from the PR #255 prototype. Neither
        #   is a catalogue part number, so those stacks sweep the unknown-licence path rather than
        #   the no-Teams suite their neighbours describe (recorded 2026-10-01; a follow-up decides
        #   their spelling).
        #   (M365_TEAMS_PREMIUM, Microsoft's current Teams Premium part number, stood here from
        #   2026-10-08 until 2026-10-11, when it got its catalogue name together with its price row,
        #   as the owner decided: an entry comes off this list when the licence is named or priced
        #   (Test-SkuKnown reads either), which the stale-entry assertion below enforces.)
        $script:skAllowedUnknown = @('ZZ_TOTALLY_UNKNOWN_SUITE', 'Microsoft_365_E3_EEA_(no_Teams)', 'Microsoft_365_E5_EEA_(no_Teams)')
    }
    It 'every part number in every stack is a catalogue part number, or on the recorded list' {
        $names = @($script:skGrid.Stacks | ForEach-Object { $_ } | Sort-Object -Unique)
        $names.Count | Should -BeGreaterThan 40 -Because 'non-vacuity: the grid names dozens of licences'
        $unknown = @($names | Where-Object { -not (Test-SkuKnown $_) })
        @($unknown | Where-Object { $_ -notin $script:skAllowedUnknown }) | Should -BeNullOrEmpty -Because 'a stack naming a licence the catalogue does not know sweeps nothing of what it was added for'
        # The list holds only spellings that are still unknown: a stale entry would let a later
        # typo of that spelling pass.
        foreach ($a in $script:skAllowedUnknown) { $a | Should -BeIn $unknown -Because "$a is on the list, so it must still be in the grid and unknown" }
    }
    It 'the 2026-10-01 stacks are in the grid by name' {
        $keys = @($script:skGrid.Stacks | ForEach-Object { @($_) -join '+' })
        foreach ($k in @('SPB+MICROSOFT_365_COPILOT_FOR_BUSINESS', 'SPB+D365_MARKETING_USER', 'EMSPREMIUM+POWERAPPS_INDIVIDUAL_USER', 'AAD_PREMIUM+D365_MARKETING_USER')) {
            $keys | Should -Contain $k
        }
    }
    It 'the 2026-10-08 Teams Premium stacks are in the grid by name, and the part number they hold is in the Teams Premium set the audit reads' {
        $keys = @($script:skGrid.Stacks | ForEach-Object { @($_) -join '+' })
        foreach ($k in @('SPE_E3+M365_TEAMS_PREMIUM', 'SPB+MICROSOFT_365_COPILOT_FOR_BUSINESS+M365_TEAMS_PREMIUM')) {
            $keys | Should -Contain $k
        }
        # Non-vacuity: a stack holding a spelling outside the set sweeps nothing of what it was
        # added for (090's add-on note, 100's overlap), so a revert of the Helpers set fails here.
        $set = @((Initialize-SkuData -ScriptRoot $script:repoRoot -WarningAction SilentlyContinue).TeamsPremiumSkus)
        $set | Should -Contain 'M365_TEAMS_PREMIUM'
    }
    It 'the 2026-10-08 unpriced-licence stacks are in the grid by name, and each licence they add is named in the catalogue with no price, bundle or capability row' {
        $keys = @($script:skGrid.Stacks | ForEach-Object { @($_) -join '+' })
        foreach ($k in @('DYN365_BUSCENTRAL_PREMIUM', 'Microsoft_365_E3', 'TEAMS_COMMERCIAL_TRIAL',
                         'SPE_E3+DYN365_BUSCENTRAL_PREMIUM', 'SPE_E3+EMS+DYN365_BUSCENTRAL_PREMIUM')) {
            $keys | Should -Contain $k
        }
        # These stacks exist to give the audit a licence it NAMES but cannot price or look into (the
        # unknown-licence flag the worker now sets). The day the catalogue gains a price, a bundle
        # row or a capability profile for one of them, its stack sweeps nothing of that class and this
        # fails, so a stack naming another such licence replaces it -- the stale-entry rule of the
        # recorded-unknown list above. Named, so they pass that list's rule without an entry.
        $sd = Initialize-SkuData -ScriptRoot $script:repoRoot -WarningAction SilentlyContinue
        foreach ($sku in @('DYN365_BUSCENTRAL_PREMIUM', 'Microsoft_365_E3', 'TEAMS_COMMERCIAL_TRIAL')) {
            $sd.FriendlyNames.ContainsKey($sku) | Should -BeTrue -Because "$sku is named, which is what keeps it off the recorded-unknown list"
            $sd.MonthlyPrices.ContainsKey($sku) | Should -BeFalse -Because "$sku must stay unpriced for its stack to sweep the unpriced class"
            $sd.SuiteIncludes.ContainsKey($sku) | Should -BeFalse -Because "$sku must stay without a bundle row"
            $sd.PlanCapabilities.ContainsKey($sku) | Should -BeFalse -Because "$sku must stay without a capability profile"
            $sd.PlanCapabilityAliases.ContainsKey($sku) | Should -BeFalse -Because "$sku must stay without a capability alias"
            $script:skAllowedUnknown | Should -Not -Contain $sku
        }
        'TEAMS_COMMERCIAL_TRIAL' | Should -Match 'TRIAL' -Because 'the third licence is the trial-named one'
    }
    It 'the 2026-10-09 stacks are in the grid by name; the unpriced licences they add stay named and unpriced (the 2026-10-11 education Fabric (Free) licence with them), Business Apps (free) is free by its row, the controls beside them stay priced' {
        $keys = @($script:skGrid.Stacks | ForEach-Object { @($_) -join '+' })
        foreach ($k in @('WIN10_VDA_E3+TEAMS_COMMERCIAL_TRIAL', 'OFFICESUBSCRIPTION+TEAMS_COMMERCIAL_TRIAL', 'SMB_APPS', 'MS_TEAMS_IW',
                         'EXCHANGEDESKLESS+DYN365_BUSCENTRAL_PREMIUM', 'SPE_E3+EMS+TEAMS_COMMERCIAL_TRIAL',
                         'POWER_BI_STANDARD_FACULTY')) {
            $keys | Should -Contain $k
        }
        $sd = Initialize-SkuData -ScriptRoot $script:repoRoot -WarningAction SilentlyContinue
        # Named, no price row, no bundle row, no capability profile or alias: the shape of a licence
        # the catalogue holds no data for. Microsoft Teams Trial is there for its PRODUCT NAME (the
        # catalogue's display name says Trial) while the part number carries no such marker, so a
        # rename of the display name or a price or bundle row added later stales the stack. Business
        # Apps (free) was the second such licence until 2026-10-11, when the owner gave it an explicit
        # 0.00 row: it is free by its row now (below), and its stack sweeps the free-only licence.
        $sd.FriendlyNames['SMB_APPS'] | Should -Match '(?i)free' -Because 'Business Apps (free) is in the grid because its display name says free'
        $sd.MonthlyPrices.ContainsKey('SMB_APPS') | Should -BeTrue -Because 'the owner gave it an explicit 0.00 row on 2026-10-11'
        (ConvertTo-StableDecimal $sd.MonthlyPrices['SMB_APPS']) | Should -Be 0
        $sd.FreeSkuSet.Contains('SMB_APPS') | Should -BeTrue -Because 'the explicit row is what puts it in the free set'
        $sd.SuiteIncludes.ContainsKey('SMB_APPS') | Should -BeFalse -Because 'SMB_APPS must stay without a bundle row'
        $sd.PlanCapabilities.ContainsKey('SMB_APPS') | Should -BeFalse -Because 'SMB_APPS must stay without a capability profile'
        $sd.PlanCapabilityAliases.ContainsKey('SMB_APPS') | Should -BeFalse -Because 'SMB_APPS must stay without a capability alias'
        $script:skAllowedUnknown | Should -Not -Contain 'SMB_APPS'
        # MS_TEAMS_IW is the seat for the word Trial and POWER_BI_STANDARD_FACULTY (an education licence, a grid seat for the
        # name rule alone) the seat for the word Free; each stays a licence only the NAME rule reads as free.
        foreach ($case in @(@{ Sku = 'MS_TEAMS_IW'; Word = 'Trial' }, @{ Sku = 'POWER_BI_STANDARD_FACULTY'; Word = 'Free' })) {
            $sku = $case.Sku
            $sd.FriendlyNames.ContainsKey($sku) | Should -BeTrue -Because "$sku is named, which keeps it off the recorded-unknown list"
            $sd.FriendlyNames[$sku] | Should -Match "(?i)$($case.Word)" -Because "$sku is in the grid because its display name says $($case.Word)"
            $sku | Should -Not -Match '(?i)(_TRIAL|vTRIAL|_VIRAL|_FREE)$' -Because "$sku is the part number a name-reading rule and a part-number rule would read differently"
            $sd.MonthlyPrices.ContainsKey($sku) | Should -BeFalse -Because "$sku must stay unpriced"
            $sd.SuiteIncludes.ContainsKey($sku) | Should -BeFalse -Because "$sku must stay without a bundle row"
            $sd.PlanCapabilities.ContainsKey($sku) | Should -BeFalse -Because "$sku must stay without a capability profile"
            $sd.PlanCapabilityAliases.ContainsKey($sku) | Should -BeFalse -Because "$sku must stay without a capability alias"
            $script:skAllowedUnknown | Should -Not -Contain $sku
        }
        # The priced controls: a guest holding one beside the trial is the census class the owner's
        # ruling of 2026-10-09 (an unpriced trial counts as free) moves, Tier 2 to Tier 1 at the
        # priced licence's cost, and the Kiosk mailbox is the licence the catalogue knows beside one
        # it does not.
        foreach ($sku in @('WIN10_VDA_E3', 'OFFICESUBSCRIPTION', 'EXCHANGEDESKLESS')) {
            $sd.FriendlyNames.ContainsKey($sku) | Should -BeTrue -Because "$sku is named"
            $sd.MonthlyPrices.ContainsKey($sku) | Should -BeTrue -Because "$sku is the priced control of its stack"
            (ConvertTo-StableDecimal $sd.MonthlyPrices[$sku]) | Should -BeGreaterThan 0
            $script:skAllowedUnknown | Should -Not -Contain $sku
        }
        $sd.MonthlyPrices.ContainsKey('TEAMS_COMMERCIAL_TRIAL') | Should -BeFalse -Because 'the trial beside the priced licence must stay unpriced'
        # The 2026-10-09 ruling stack (070's duplicate beside the trial): the pair is a real duplicate, and
        # the trial must stay a licence the catalogue holds no data for that is nevertheless recognised
        # free -- the one state in which the unknown-licence flag must NOT be set.
        $sd.SuiteIncludes['SPE_E3'] | Should -Contain 'AAD_PREMIUM' -Because 'non-vacuity: Microsoft 365 E3 carries the plans of Enterprise Mobility + Security, so the pair is a duplicate'
        $sd.MonthlyPrices.ContainsKey('EMS') | Should -BeTrue
        Test-SkuUnderstood -Sku 'TEAMS_COMMERCIAL_TRIAL' -SkuData $sd | Should -BeFalse -Because 'the trial must stay a licence the catalogue holds no data for'
        Test-SkuRecognisedFree -Sku 'TEAMS_COMMERCIAL_TRIAL' -SkuData $sd | Should -BeTrue -Because 'and recognised free, which is what keeps it off the unknown list'
    }
    It 'the 2026-10-24 Power Apps stacks are in the grid by name, and both Power Apps licences are named and priced in the catalogue, so the per app control sweeps a licence the audit understands' {
        # Decision D2 of the Power Apps review card: the per app plan is the control of the Power Apps Premium stack. A control on a licence the catalogue does not know would sweep the
        # unknown-licence path instead of the class it was added for (the typo rationale of this Describe), and an unpriced one could not tell a card that prices from one that does not.
        $keys = @($script:skGrid.Stacks | ForEach-Object { @($_) -join '+' })
        $keys | Should -Contain 'SPE_E3+POWERAPPS_PER_APP'
        $keys | Should -Contain 'SPE_E3+POWERAPPS_PER_USER'
        $sd = Initialize-SkuData -ScriptRoot $script:repoRoot -WarningAction SilentlyContinue
        foreach ($sku in @('POWERAPPS_PER_APP', 'POWERAPPS_PER_USER')) {
            Test-SkuKnown $sku | Should -BeTrue -Because "$sku is a catalogue part number"
            $sd.FriendlyNames.ContainsKey($sku) | Should -BeTrue -Because "$sku is named"
            $sd.MonthlyPrices.ContainsKey($sku) | Should -BeTrue -Because "$sku is priced"
            (ConvertTo-StableDecimal $sd.MonthlyPrices[$sku]) | Should -BeGreaterThan 0 -Because "$sku is a paid licence"
            $script:skAllowedUnknown | Should -Not -Contain $sku
        }
        $sd.FriendlyNames['POWERAPPS_PER_APP'] | Should -Not -BeExactly $sd.FriendlyNames['POWERAPPS_PER_USER'] -Because 'two different plans, so the control is a different licence from the one the card reads'
    }
    It 'the 2026-11-01 held-Kiosk stacks are in the grid by name, and the trait disF3Kiosk switches the Kiosk plan off on the four F3 spellings, each of which the ServicePlans table lists with that plan' {
        # Scenario 205's held arm (remove the whole Plan 1 beside a licence that already provides an Exchange Kiosk mailbox) needs a seat per provider spelling, the control that has no mailbox
        # (Microsoft 365 F1), the Apps composition of 278's Path 1 (decision D-K6) and the two-provider seat; the Kiosk-off sentence of its card needs the plan switched off on the F3 that holds
        # it. The worker refuses a plan its ServicePlans table does not list on a licence, so DESKLESSPACK's entry must carry the Kiosk plan beside SPE_F1's. Since 2026-11-02 the
        # two EEA no-Teams F3 spellings are in the trait too: Learn's service-plan reference lists EXCHANGE_S_DESKLESS on their rows under the plan id of their with-Teams twins.
        $keys = @($script:skGrid.Stacks | ForEach-Object { @($_) -join '+' })
        $heldKioskStacks = @('SPE_F1+EXCHANGESTANDARD', 'DESKLESSPACK+EXCHANGESTANDARD', 'Microsoft_365_F3_EEA_(no_Teams)+EXCHANGESTANDARD', 'Office_365_F3_EEA_(no_Teams)+EXCHANGESTANDARD',
            'EXCHANGEDESKLESS+EXCHANGESTANDARD', 'M365_F1+EXCHANGESTANDARD', 'EXCHANGEDESKLESS+EXCHANGESTANDARD+O365_BUSINESS', 'SPE_F1+EXCHANGEDESKLESS+EXCHANGESTANDARD')
        $heldKioskStacks.Count | Should -Be 8
        foreach ($k in $heldKioskStacks) { $keys | Should -Contain $k }
        $off = $script:skGrid.Traits['disF3Kiosk']._DisabledPlans
        $f3Spellings = @('DESKLESSPACK', 'Microsoft_365_F3_EEA_(no_Teams)', 'Office_365_F3_EEA_(no_Teams)', 'SPE_F1')
        @($off.Keys | Sort-Object) | Should -Be $f3Spellings -Because 'the trait names the four F3 spellings that carry the Kiosk plan on this grid, and nothing else'
        foreach ($lic in $f3Spellings) {
            @($off[$lic]) | Should -Be @('EXCHANGE_S_DESKLESS') -Because "$lic switches the Kiosk plan off and no other"
            @($script:skGrid.ServicePlans[$lic]) | Should -Contain 'EXCHANGE_S_DESKLESS' -Because "the worker refuses a plan its table does not list on $lic"
        }
        foreach ($pair in @(@('exMeasuredWebDisF3Kiosk', 'exMeasuredWeb'), @('exMeasuredArchiveWeb0DisF3Kiosk', 'exMeasuredArchiveWeb0'))) {
            @($script:skGrid.Shapes[$pair[0]]) | Should -Be (@($script:skGrid.Shapes[$pair[1]]) + 'disF3Kiosk') -Because "$($pair[0]) is its twin $($pair[1]) plus the trait and nothing else"
        }
    }
    It 'the 2026-11-21 Teams Rooms stacks are in the grid by name, once each, and every licence they hold is named, the Rooms, Visio and Microsoft 365 E5 licences priced and the Calling Minutes suite not' {
        # Scenario 070 read a Teams Rooms licence as fully covered by a Microsoft 365 E5 suite and put it forward as a duplicate while 160 put the suite forward on the same room, and the grid held no
        # Rooms licence beside an E5 suite, so no sweep could see that class. Teams Rooms Pro beside Microsoft 365 E5 is the priced pair; Teams Rooms Standard with Visio beside Microsoft 365 E5 with
        # Calling Minutes is the original seat, whose suite has no price row: the unpriced provider the rule must not depend on. No trait and no shape was added for either.
        $keys = @($script:skGrid.Stacks | ForEach-Object { @($_) -join '+' })
        $teamsRoomsStacks = @('Microsoft_Teams_Rooms_Pro+SPE_E5', 'MEETING_ROOM+VISIOCLIENT+SPE_E5_CALLINGMINUTES')
        $teamsRoomsStacks.Count | Should -Be 2
        foreach ($k in $teamsRoomsStacks) {
            @($keys | Where-Object { $_ -ceq $k }).Count | Should -Be 1 -Because "$k is in the grid exactly once"
        }
        $sd = Initialize-SkuData -ScriptRoot $script:repoRoot -WarningAction SilentlyContinue
        foreach ($sku in @('Microsoft_Teams_Rooms_Pro', 'MEETING_ROOM', 'VISIOCLIENT', 'SPE_E5', 'SPE_E5_CALLINGMINUTES')) {
            Test-SkuKnown $sku | Should -BeTrue -Because "$sku is a catalogue part number"
            $sd.FriendlyNames.ContainsKey($sku) | Should -BeTrue -Because "$sku is named"
            $script:skAllowedUnknown | Should -Not -Contain $sku
        }
        foreach ($sku in @('Microsoft_Teams_Rooms_Pro', 'MEETING_ROOM', 'VISIOCLIENT', 'SPE_E5')) {
            (ConvertTo-StableDecimal $sd.MonthlyPrices[$sku]) | Should -BeGreaterThan 0 -Because "$sku is a paid licence"
        }
        $sd.MonthlyPrices.ContainsKey('SPE_E5_CALLINGMINUTES') | Should -BeFalse -Because 'the second stack is the unpriced-provider seat; the day the suite is priced it stops being one, and a stack with another unpriced suite replaces it'
    }
}

Describe 'SeatSweep.Grid.psd1 -- a switched-off service plan is stated on a licence that carries it, beside a twin without it (2026-10-01)' {
    # The _DisabledPlans traits name a Microsoft service plan switched off on a held licence; the
    # worker resolves them through the swept tree's SkuInventory code. A plan named on a licence
    # the ServicePlans table does not list there is a grid Graph could never produce, and a shape
    # without its twin leaves a sweep nothing to compare the switched-off plan against.
    BeforeAll {
        $script:dpGrid = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $script:dpTraits = @($script:dpGrid.Traits.Keys | Where-Object { $script:dpGrid.Traits[$_].ContainsKey('_DisabledPlans') } | Sort-Object)
        $script:dpHeld = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($st in $script:dpGrid.Stacks) { foreach ($s in @($st)) { [void]$script:dpHeld.Add($s) } }
    }
    It 'declares the four archive-plan traits, the two Plan 1 ones, the four per-licence ones, the three both-off ones, the archive add-on base one, the six plans two licences carry, the two Power BI Pro ones, the Power Virtual Agents one, the Power Apps Premium flow one, the F3 Kiosk one, the standalone SharePoint one and the E5 Phone System one, and no other trait switches a plan off' {
        $script:dpTraits | Should -Be @('disAddonArchive', 'disArchiveAddOnBase', 'disArchiveBoth', 'disBpArchive', 'disBpDefender', 'disBpEntraP1', 'disBpExchange', 'disE3Defender', 'disE3EntraP1', 'disE3Exchange', 'disE3SharePoint', 'disE5Exchange', 'disE5Phone', 'disE5PowerBi', 'disE5Teams', 'disEmsEntraP1', 'disF3Kiosk', 'disF5Archive', 'disP1Both', 'disP2Both', 'disPaFlow', 'disPowerBiBoth', 'disPvaO365', 'disServerArchive', 'disSpoDlpSurvivor', 'disStandaloneP1', 'disStandaloneP2')
    }
    It 'switches the Power Virtual Agents for Office 365 plan off on each of the sixteen licences the F1 cards move a seat from, and the ServicePlans table lists it on each, so the worker''s validator accepts it (2026-10-24; the EEA F3 spellings 2026-11-02; Microsoft 365 E3 no Teams 2026-11-23)' {
        # Copilot Studio for Teams is the service plan Power Virtual Agents for Office 365: the F3 editions carry the F1 plan, Office 365 E1 and Business Basic
        # the P1 plan, Office 365 E3 (and its no-Teams edition) and Microsoft 365 E3 the P2 plan, Microsoft 365 E5 and Business Premium (and its two no-Teams
        # editions) the P3 plan (Learn's service-plan reference, read 2026-10-23/24 for the PR 3 plan and again 2026-10-24: ten of the eleven rows list it; the
        # published row of Business Basic's O365_BUSINESS_ESSENTIALS spelling does not, and the plan's word stands for that one); Microsoft 365 F1 carries none.
        # The worker throws for a plan switched off on a licence whose table entry does not list it, and before this trait DESKLESSPACK, O365_BUSINESS_ESSENTIALS
        # and Office_365_E3_(no_Teams) had no entry at all and the other eight listed other plans only -- so the table gained the plan on all eleven. The eleven
        # are every licence the F1 cards of 080, 081 and 265 move a seat from on this grid (the census of 2026-10-24 measured 125 stacks on 11 sources; the
        # last Describe of this file re-derives the coverage from a sweep, so a stack added later with a twelfth source fails it). 2026-11-02: the two EEA no-Teams F3 spellings,
        # which the 2026-11-01 held-Kiosk stacks brought in as 265's sources, make thirteen; Learn's rows for both list POWER_VIRTUAL_AGENTS_O365_F1 (ba2fdb48-...), as their twins' do.
        # 2026-11-23: Microsoft 365 E3 (no Teams), which the double-claim stacks brought in as a source of 080's F1 card, makes fourteen; Microsoft's table lists
        # POWER_VIRTUAL_AGENTS_O365_P2 (041fe683-...) on it, as on Microsoft 365 E3. Microsoft 365 E5 (no Teams), which a telephone stack of audit
        # finding 32 brought in, makes fifteen, with the plan of Microsoft 365 E5. 2027-01-02: Business Basic EEA (no Teams), which register item 56's
        # stack brought in as a source of 081's F1 card, makes sixteen; Learn's row lists POWER_VIRTUAL_AGENTS_O365_P1 (0683001c-...) on it.
        $off = $script:dpGrid.Traits['disPvaO365']._DisabledPlans
        $want = [ordered]@{
            SPE_F1 = 'POWER_VIRTUAL_AGENTS_O365_F1'; DESKLESSPACK = 'POWER_VIRTUAL_AGENTS_O365_F1'
            'Microsoft_365_F3_EEA_(no_Teams)' = 'POWER_VIRTUAL_AGENTS_O365_F1'; 'Office_365_F3_EEA_(no_Teams)' = 'POWER_VIRTUAL_AGENTS_O365_F1'
            STANDARDPACK = 'POWER_VIRTUAL_AGENTS_O365_P1'; O365_BUSINESS_ESSENTIALS = 'POWER_VIRTUAL_AGENTS_O365_P1'
            'Microsoft_365_Business_Basic_EEA_(no_Teams)' = 'POWER_VIRTUAL_AGENTS_O365_P1'
            SPE_E3 = 'POWER_VIRTUAL_AGENTS_O365_P2'; ENTERPRISEPACK = 'POWER_VIRTUAL_AGENTS_O365_P2'; 'Office_365_E3_(no_Teams)' = 'POWER_VIRTUAL_AGENTS_O365_P2'
            'Microsoft_365_E3_(no_Teams)' = 'POWER_VIRTUAL_AGENTS_O365_P2'
            'Microsoft_365_E5_(no_Teams)' = 'POWER_VIRTUAL_AGENTS_O365_P3'
            SPE_E5 = 'POWER_VIRTUAL_AGENTS_O365_P3'; SPB = 'POWER_VIRTUAL_AGENTS_O365_P3'
            'Microsoft_365_Business_Premium_(no_Teams)' = 'POWER_VIRTUAL_AGENTS_O365_P3'; 'Office_365_w/o_Teams_Bundle_Business_Premium' = 'POWER_VIRTUAL_AGENTS_O365_P3'
        }
        @($off.Keys | Sort-Object) | Should -Be @($want.Keys | Sort-Object) -Because 'the sixteen licences the F1 cards of 080, 081 and 265 move a seat from on this grid, and no other'
        foreach ($lic in $want.Keys) {
            @($off[$lic]) | Should -Be @($want[$lic]) -Because "$lic switches its own Power Virtual Agents plan off, one plan"
            @($script:dpGrid.ServicePlans[$lic]) | Should -Contain $want[$lic] -Because "$lic lists the plan the trait switches off (the worker refuses an unlisted one)"
            $script:dpHeld.Contains($lic) | Should -BeTrue -Because "a stack holds $lic"
        }
        @($script:dpGrid.Traits['disPvaO365'].Keys) | Should -Be @('_DisabledPlans') -Because 'the trait switches a plan off and sets nothing else, so the control differs from its twin by that alone'
    }
    It 'names every switched-off plan on a licence some stack holds and the ServicePlans table lists it on' {
        foreach ($t in $script:dpTraits) {
            $bag = $script:dpGrid.Traits[$t]._DisabledPlans
            $bag | Should -BeOfType [hashtable]
            @($bag.Keys).Count | Should -BeGreaterThan 0
            foreach ($lic in $bag.Keys) {
                $script:dpHeld.Contains($lic) | Should -BeTrue -Because "$t switches a plan off on $lic, and no stack holds it"
                @($bag[$lic]).Count | Should -BeGreaterThan 0
                foreach ($pn in @($bag[$lic])) { @($script:dpGrid.ServicePlans[$lic]) | Should -Contain $pn -Because "$t switches $pn off on $lic" }
            }
        }
    }
    It 'lists Microsoft''s archive plan names on the licences that carry them' {
        # Microsoft Learn, "Product names and service plan identifiers for licensing" (read
        # 2026-10-01): Exchange Online Archiving is EXCHANGE_S_ARCHIVE_ADDON inside Business
        # Premium and in the Exchange Online add-on, EXCHANGE_S_ARCHIVE in the Exchange Server one;
        # read again 2026-10-03, also in the three frontline compliance add-ons; 2026-10-14, the Purview
        # Suite FLW is F5 Compliance renamed and carries the same plan (its part number is on no Learn page).
        foreach ($lic in @('EXCHANGEARCHIVE_ADDON', 'SPE_F5_COMP', 'SPE_F5_SECCOMP', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'PURVIEW_SUITE_FLW')) {
            @($script:dpGrid.ServicePlans[$lic]) | Should -Be @('EXCHANGE_S_ARCHIVE_ADDON') -Because $lic
        }
        # Business Premium's two no-Teams editions carry the archive too and, since 2026-10-24, the Power Virtual Agents plan disPvaO365 switches off (Learn's
        # row of each lists POWER_VIRTUAL_AGENTS_O365_P3; pinned beside the trait in the It above).
        foreach ($lic in @('Microsoft_365_Business_Premium_(no_Teams)', 'Office_365_w/o_Teams_Bundle_Business_Premium')) {
            @($script:dpGrid.ServicePlans[$lic]) | Should -Be @('EXCHANGE_S_ARCHIVE_ADDON', 'POWER_VIRTUAL_AGENTS_O365_P3') -Because $lic
        }
        @($script:dpGrid.ServicePlans['SPB']) | Should -Be @('EXCHANGE_S_ARCHIVE_ADDON', 'EXCHANGE_S_STANDARD', 'AAD_PREMIUM', 'ATP_ENTERPRISE', 'POWER_VIRTUAL_AGENTS_O365_P3') -Because 'Business Premium also carries Exchange Online (Plan 1), which disBpExchange switches off, the Entra ID P1 and Defender plans disBpEntraP1 and disBpDefender do, and (since 2026-10-24) the Power Virtual Agents plan disPvaO365 does'
        @($script:dpGrid.ServicePlans['EXCHANGEARCHIVE']) | Should -Be @('EXCHANGE_S_ARCHIVE')
        @($script:dpGrid.ServicePlans['EXCHANGESTANDARD']) | Should -Be @('EXCHANGE_S_STANDARD') -Because 'Exchange Online (Plan 1) is EXCHANGE_S_STANDARD'
        # 2026-10-03, the archive add-on's bases (Learn, read 2026-10-03): Office 365 E1 carries
        # EXCHANGE_S_STANDARD, Exchange Online Kiosk and Microsoft 365 F3 EXCHANGE_S_DESKLESS. Since 2026-10-24
        # Office 365 E1 and Microsoft 365 F3 also list the Power Virtual Agents plan disPvaO365 switches off
        # (pinned in the It above).
        @($script:dpGrid.ServicePlans['STANDARDPACK']) | Should -Be @('EXCHANGE_S_STANDARD', 'POWER_VIRTUAL_AGENTS_O365_P1')
        @($script:dpGrid.ServicePlans['EXCHANGEDESKLESS']) | Should -Be @('EXCHANGE_S_DESKLESS')
        @($script:dpGrid.ServicePlans['SPE_F1']) | Should -Be @('EXCHANGE_S_DESKLESS', 'POWER_VIRTUAL_AGENTS_O365_F1')
        # 2026-11-02 (Learn, read that day): the two EEA no-Teams F3 spellings carry the same two plans, under the same plan ids, as Microsoft 365 F3 and Office 365 F3.
        foreach ($lic in @('Microsoft_365_F3_EEA_(no_Teams)', 'Office_365_F3_EEA_(no_Teams)')) {
            @($script:dpGrid.ServicePlans[$lic]) | Should -Be @('EXCHANGE_S_DESKLESS', 'POWER_VIRTUAL_AGENTS_O365_F1') -Because $lic
        }
    }
    It 'disF5Archive switches the archive plan off on each frontline compliance add-on and, since 2026-10-14, on the Purview Suite FLW (F5 Compliance renamed)' {
        $off = $script:dpGrid.Traits['disF5Archive']._DisabledPlans
        @($off.Keys | Sort-Object) | Should -Be @('M365_SECURITY_COMPLIANCE_FOR_FLW', 'PURVIEW_SUITE_FLW', 'SPE_F5_COMP', 'SPE_F5_SECCOMP')
        foreach ($k in $off.Keys) { @($off[$k]) | Should -Be @('EXCHANGE_S_ARCHIVE_ADDON') -Because $k }
    }
    It 'lists Microsoft''s Plan 2 mailbox and SharePoint plan names on the suites and the standalone that carry them (2026-10-02)' {
        # Microsoft Learn, "Product names and service plan identifiers for licensing": Exchange Online
        # (Plan 2) is EXCHANGE_S_ENTERPRISE in Office 365 E3, Microsoft 365 E3/E5 and the standalone,
        # and SharePoint (Plan 2) is SHAREPOINTENTERPRISE in Office 365 E3.
        @($script:dpGrid.ServicePlans['ENTERPRISEPACK']) | Should -Be @('EXCHANGE_S_ENTERPRISE', 'SHAREPOINTENTERPRISE', 'ATP_ENTERPRISE', 'POWER_VIRTUAL_AGENTS_O365_P2') -Because 'the last plan is the one disPvaO365 switches off on Office 365 E3 (2026-10-24)'
        @($script:dpGrid.ServicePlans['SPE_E3']) | Should -Be @('EXCHANGE_S_ENTERPRISE', 'AAD_PREMIUM', 'ATP_ENTERPRISE', 'POWER_VIRTUAL_AGENTS_O365_P2') -Because 'the last plan is the one disPvaO365 switches off on Microsoft 365 E3 (2026-10-24)'
        @($script:dpGrid.ServicePlans['SPE_E5']) | Should -Be @('EXCHANGE_S_ENTERPRISE', 'TEAMS1', 'MCOEV', 'BI_AZURE_P2', 'POWER_VIRTUAL_AGENTS_O365_P3') -Because 'MCOEV is the one disE5Phone switches off (audit finding 32), and the last plan is the one disPvaO365 switches off on Microsoft 365 E5 (2026-10-24)'
        @($script:dpGrid.ServicePlans['Office_365_E3_(no_Teams)']) | Should -Be @('POWER_VIRTUAL_AGENTS_O365_P2') -Because 'the no-Teams edition of Office 365 E3 lists the one plan disPvaO365 switches off on it (2026-10-24); the other plans its row carries are no trait''s'
        @($script:dpGrid.ServicePlans['EXCHANGEENTERPRISE']) | Should -Be @('EXCHANGE_S_ENTERPRISE')
    }
    It 'lists Microsoft''s Power BI Pro plan name on Microsoft 365 E5 and on the two Power BI licences beside it, and holds the stacks (2026-10-06)' {
        # Microsoft Learn, "Product names and service plan identifiers for licensing" (read
        # 2026-10-06): Power BI Pro is BI_AZURE_P2 in Microsoft 365 E5, the Power BI Pro licence and
        # Power BI Premium Per User. The two have no catalogue row, so their plan lists are what
        # tell the flat set that they still provide Power BI Pro live.
        @($script:dpGrid.ServicePlans['SPE_E5']) | Should -Contain 'BI_AZURE_P2'
        @($script:dpGrid.ServicePlans['POWER_BI_PRO']) | Should -Be @('BI_AZURE_P2')
        @($script:dpGrid.ServicePlans['PBI_PREMIUM_PER_USER']) | Should -Be @('BI_AZURE_P2')
        $keys = @($script:dpGrid.Stacks | ForEach-Object { @($_) -join '+' })
        foreach ($k in @('SPE_E5+POWER_BI_PRO', 'SPE_E5+PBI_PREMIUM_PER_USER')) { $keys | Should -Contain $k }
        # The departmental editions carry the same plan (the page of 2026-08-19).
        foreach ($departmental in @('POWER_BI_PRO_DEPT', 'PBI_PREMIUM_PER_USER_DEPT')) { @($script:dpGrid.ServicePlans[$departmental]) | Should -Be @('BI_AZURE_P2') }
    }
    It 'lists the Entra ID P1, Defender for Office 365 and Teams plan names a second licence of a stack also carries (2026-10-03)' {
        # Microsoft Learn, "Product names and service plan identifiers for licensing" (page of
        # 2026-09-29): AAD_PREMIUM in Microsoft 365 E3, EMS and Business Premium; ATP_ENTERPRISE in
        # Office 365 E3, Microsoft 365 E3 and Business Premium; TEAMS1 in Microsoft 365 E5.
        @($script:dpGrid.ServicePlans['EMS']) | Should -Be @('AAD_PREMIUM')
        $keys = @($script:dpGrid.Stacks | ForEach-Object { @($_) -join '+' })
        foreach ($k in @('SPB+EMS', 'SPB+ENTERPRISEPACK', 'SPE_E3+EMS', 'SPE_E5+ENTERPRISEPACK', 'ENTERPRISEPACK+ATP_ENTERPRISE')) { $keys | Should -Contain $k }
        # 260 nets Entra ID P1 only under Conditional Access that is not scoped to the user -- the
        # ca trait's scoped policy makes it stand down before it reads the plan.
        $script:dpGrid.Traits['caTenantWide'].MatchedScopedCaPolicy | Should -BeFalse
        $script:dpGrid.Traits['caTenantWide'].CaPolicies | Should -Not -BeNullOrEmpty
        $script:dpGrid.Traits['ca'].MatchedScopedCaPolicy | Should -BeTrue -Because 'CONTROL: the scoped trait the 260 shapes must not use'
    }
    It 'holds Business Premium beside the archive add-on and beside a standalone Plan 1, where both licences provide the one plan' {
        $keys = @($script:dpGrid.Stacks | ForEach-Object { @($_) -join '+' })
        $keys | Should -Contain 'SPB+EXCHANGEARCHIVE_ADDON'
        $keys | Should -Contain 'SPB+EXCHANGESTANDARD'
    }
    It 'holds each frontline compliance add-on on Microsoft 365 F3 alone and beside the archiving add-on (2026-10-03)' {
        # The add-ons carry Exchange Online Archiving, so beside the archiving add-on one of the
        # two archives is a duplicate -- the stacks 070's card and the disF5Archive mirror need.
        $keys = @($script:dpGrid.Stacks | ForEach-Object { @($_) -join '+' })
        foreach ($addOn in @('SPE_F5_COMP', 'SPE_F5_SECCOMP', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'PURVIEW_SUITE_FLW')) {
            $keys | Should -Contain "SPE_F1+$addOn"
            $keys | Should -Contain "SPE_F1+$addOn+EXCHANGEARCHIVE_ADDON"
        }
        foreach ($k in @('M365_F1+SPE_F5_COMP', 'SPE_F1+SPE_F5_COMP+PURVIEW_SUITE_FLW', 'SPE_F1+EXCHANGESTANDARD+SPE_F5_COMP')) {
            $keys | Should -Contain $k
        }
    }
    It 'reaches 160''s booking arms beside a kept frontline compliance add-on: a blocked room with an auto-expanding archive, and a Teams Rooms licence beside F3 and F5 Compliance (2026-10-03)' {
        # The blocked-room shape is #337's roomAutoExpDisabled (the same three traits; this branch's
        # own copy of it was dropped when the two met, so the grid sweeps those seats once).
        @($script:dpGrid.Shapes['roomAutoExpDisabled']) | Should -Be @('room', 'autoExp', 'disabled')
        $keys = @($script:dpGrid.Stacks | ForEach-Object { @($_) -join '+' })
        $keys | Should -Contain 'Microsoft_Teams_Rooms_Pro+SPE_F1+SPE_F5_COMP'
        $keys | Should -Contain 'SPE_F1+SPE_F5_COMP' -Because 'the room shape meets the add-on on its own F3 too'
    }
    It 'holds Office 365 E3 beside a standalone of each plan it carries through another, beside Plan 2, and under Microsoft 365 E5 (2026-10-02)' {
        $keys = @($script:dpGrid.Stacks | ForEach-Object { @($_) -join '+' })
        foreach ($k in @('ENTERPRISEPACK+EXCHANGESTANDARD', 'ENTERPRISEPACK+EXCHANGEENTERPRISE', 'ENTERPRISEPACK+SHAREPOINTSTANDARD', 'SPE_E5+ENTERPRISEPACK')) {
            $keys | Should -Contain $k
        }
    }
    It 'gives every shape with a switched-off plan a twin that differs from it by that trait alone' {
        $byTraits = @{}
        foreach ($s in $script:dpGrid.Shapes.Keys) { $byTraits[(@($script:dpGrid.Shapes[$s]) -join ',')] = $s }
        $withPlanOff = @($script:dpGrid.Shapes.Keys | Where-Object { @(@($script:dpGrid.Shapes[$_]) | Where-Object { $_ -in $script:dpTraits }).Count -gt 0 })
        # 66 since 2026-10-03: 63 on master (the per-licence traits added 31), plus
        # roomAutoExpDisabledDisAddonArchive, the switched-off twin of the room with an auto-expanding
        # archive and sign-in blocked, and the two rooms with the archive add-on's base plan switched
        # off. 70 since 2026-10-06: the four Power BI Pro shapes (an active member, the same with
        # the plan off on both licences, and the two Power BI activity-log seats). 71 since 2026-10-24:
        # nonGuestF1FitAlAgentAuthorPvaOffC, the F1-fit seat beside a confirmed agent authoring event with
        # the source licence's Power Virtual Agents plan switched off (twin: nonGuestF1FitAlAgentAuthorC). 72 since 2026-10-25:
        # nonGuestActiveDisPaFlow, Power Apps Premium's in-app Power Automate plan off (twin: nonGuestActive). 74 since 2026-11-01:
        # exMeasuredWebDisF3Kiosk and exMeasuredArchiveWeb0DisF3Kiosk, the Kiosk plan of an F3 off (twins: exMeasuredWeb, exMeasuredArchiveWeb0).
        # 75 since audit finding 37: exMeasuredWebDlpCoveredDisSpo, the standalone SharePoint plan off beside an enforced Exchange DLP
        # policy (twin: exMeasuredWebDlpCovered). 76 since card 265: nonGuestF1FitNoMbxDisKiosk, an F3 with its mailbox plan off and no mailbox
        # (twin: nonGuestF1FitNoMbx). 79 since audit finding 34: nonGuestActivePbiViewerPpuDisE5PowerBi and
        # nonGuestActivePbiViewerSharedDisE5PowerBi, Microsoft 365 E5's Power BI Pro plan off beside a view-only log off qualifying capacity
        # (twins: nonGuestActivePbiViewerPpu, nonGuestActivePbiViewerShared). 80 since audit finding 10: exWebImapPlan2Off, a standalone Exchange Online Plan 2 off beside dated IMAP use
        # (twin: exWebImap).
        $withPlanOff.Count | Should -Be 80
        foreach ($s in $withPlanOff) {
            @(@($script:dpGrid.Shapes[$s]) | Where-Object { $_ -in $script:dpTraits }).Count | Should -Be 1 -Because "$s switches one plan off"
            $twin = @(@($script:dpGrid.Shapes[$s]) | Where-Object { $_ -notin $script:dpTraits }) -join ','
            $byTraits.ContainsKey($twin) | Should -BeTrue -Because "$s needs its twin ($twin)"
        }
    }
}

Describe 'SeatSweep.Grid.psd1 -- tenant data for the scenarios that read it per user (2026-10-03)' {
    # 150 reads Cloud PC usage and 175-178 the Power BI activity log from the TENANT, keyed by the
    # user, and the grid built one tenant per family and PstnData state: no seat could reach them.
    # These traits carry that data through the worker's _Tenant / _TenantData op, each in its
    # collector's shape and keyed by the Base UPN, with the context fields the audit stamps from
    # the same data set to agree with it.
    BeforeAll {
        $script:tdGrid = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $script:tdUpn = $script:tdGrid.Base.UPN
    }
    It 'declares the five Cloud PC and Power BI tenant-data traits, the thirty audit-log ones and the stale-sign-in sync one (2026-10-22; the eight Copilot-intensity audit-log traits, the two first-party-agent ones and the two Power Apps review controls 2026-10-24; the five Exchange DLP ones of audit finding 37; the service name and four policy control traits; the three Azure Virtual Desktop readings), and no other' {
        # The audit-log traits (al*) put the AuditLog* keys on the seat's tenant for the worker's Set-AuditLogContextFields; their own structure is
        # pinned in the default-grid Describe above, so this list only says which traits carry tenant data at all. syncStaleSignIn carries the seat's
        # own -InactiveSignInDays (its pin is in the same Describe). disPvaO365 carries no tenant data (a plan switched off is the seat's own).
        $auditLogTraits = @('alLaunch', 'alFlow', 'alAgentAuthor', 'alAgentChat', 'alCopilot', 'alLaunchPartial',
                            'alLaunchC', 'alFlowC', 'alAgentAuthorC', 'alAgentChatC', 'alCopilotC', 'alLaunchPartialC', 'alMixedC',
                            'alZeroUnconfirmed', 'alZeroObserved', 'alZeroMeasured', 'alZeroPartial', 'alZeroDeadPipeline',
                            'alCopilotPrompt', 'alCopilotPromptC', 'alCopilotTeams', 'alCopilotTeamsC', 'alCopilotWord', 'alCopilotWordC',
                            'alCopilotPromptPartialC', 'alCopilotUndatedC', 'alMsAgent', 'alMsAgentC', 'alZeroMeasuredCopilot', 'alZeroMeasuredMsAgent')
        @($script:tdGrid.Traits.Keys | Where-Object { $script:tdGrid.Traits[$_].ContainsKey('_Tenant') -or $script:tdGrid.Traits[$_].ContainsKey('_TenantData') } | Sort-Object) |
            Should -Be @(@('avdInUse', 'avdNoUse', 'avdUnread', 'cpcIdle', 'cpcLowUse', 'dlpClear', 'dlpCovered', 'dlpUnread', 'dlpDenied', 'dlpExcluded', 'dlpSimulation', 'exoUnverified', 'pbiLogAuthor', 'pbiLogViewer', 'pbiLogViewerPpu', 'pbiLogViewerShared', 'pbiNoEvents', 'svcName', 'syncStaleSignIn', 'scopeDefaults', 'scopeBundle', 'listFailure', 'pimGap') + $auditLogTraits | Sort-Object)
    }
    It 'gives each Cloud PC trait usage data in the collector''s shape, keyed by the Base UPN, and context fields that agree with it' {
        foreach ($case in @(@{ Trait = 'cpcIdle'; Hours = 0.0 }, @{ Trait = 'cpcLowUse'; Hours = 5.0 })) {
            $bag = $script:tdGrid.Traits[$case.Trait]
            $bag._Tenant.CloudPcUsageLoaded | Should -BeTrue
            $hours = $bag._Tenant.LkpCloudPcUsageHours[$script:tdUpn]
            $hours | Should -BeOfType [double] -Because 'SkuInventory.psm1 reads TotalUsageInHour as a [double]'
            $hours | Should -Be $case.Hours
            $bag.CpcUsageHours | Should -Be $hours -Because 'Build-UserContext copies the lookup onto the context'
            $days = $bag._Tenant.LkpCloudPcDaysSinceSignIn[$script:tdUpn]
            $days | Should -BeGreaterOrEqual 14 -Because "150's money block skips a Cloud PC connected in the last 14 days"
            $bag.CpcDaysSinceSignIn | Should -Be $days
        }
        $script:tdGrid.Traits.cpcLowUse._Tenant.LkpCloudPcUsageHours[$script:tdUpn] | Should -BeLessThan 10 -Because "150's low-usage line is 10 hours"
    }
    It 'gives both Power BI traits the same complete log and inventory, differing by the seat''s own profile row alone' {
        $none = $script:tdGrid.Traits.pbiNoEvents
        $viewer = $script:tdGrid.Traits.pbiLogViewer
        foreach ($bag in @($none, $viewer)) {
            @($bag._TenantData) | Should -Be @('PbiActivityData')
            $bag._Tenant.PbiActivityLoaded | Should -BeTrue
            $bag._Tenant.PbiActivityComplete | Should -BeTrue -Because 'a truncated log books nothing in 176-178'
            $bag._Tenant.PbiWorkspaceMapComplete | Should -BeTrue
        }
        foreach ($k in @('PbiActivityWindowDays', 'PbiActivityDaysRead', 'PbiWorkspaceMap', 'PbiDatasetMap', 'HasQualifyingPbiCapacity')) {
            ($none._Tenant[$k] | ConvertTo-Json -Depth 6 -Compress) | Should -Be ($viewer._Tenant[$k] | ConvertTo-Json -Depth 6 -Compress) -Because $k
        }
        $none._Tenant.PbiActivityProfile.ContainsKey($script:tdUpn) | Should -BeFalse -Because 'no events: the seat has no row in the log'
        $none.PbiRole | Should -Be 'None' -Because 'the orchestrator stamps the measured zero on a complete log without a row'
        $none.PbiEventCount | Should -Be 0
        $row = $viewer._Tenant.PbiActivityProfile[$script:tdUpn]
        $row.Role | Should -Be 'Viewer'
        [int]$row.EventCount | Should -BeGreaterThan 0
        $viewer.PbiRole | Should -Be $row.Role
        $viewer.PbiEventCount | Should -Be $row.EventCount
    }
    It 'places every workspace and model the viewer touched in the inventory, on shared, active F64 capacity' {
        $t = $script:tdGrid.Traits.pbiLogViewer._Tenant
        $row = $t.PbiActivityProfile[$script:tdUpn]
        @($row.ViewerWorkspaceIds) | Should -Be @($row.ViewedWorkspaceIds) -Because 'the collector fills both names from one set'
        @($row.AllWorkspaceIds).Count | Should -BeGreaterThan 0
        foreach ($ws in @($row.AllWorkspaceIds)) {
            $t.PbiWorkspaceMap.ContainsKey($ws) | Should -BeTrue
            $e = $t.PbiWorkspaceMap[$ws]
            $e.IsShared | Should -BeTrue; $e.AllowsFreeViewers | Should -BeTrue; $e.IsPpu | Should -BeFalse
            $e.IsTrial | Should -BeFalse; $e.IsUnresolvedCapacity | Should -BeFalse; $e.CapacityState | Should -Be 'Active'
        }
        @($row.ViewedDatasetIds).Count | Should -BeGreaterThan 0
        foreach ($ds in @($row.ViewedDatasetIds)) { $t.PbiDatasetMap[$ds] | Should -BeIn @($row.ViewedWorkspaceIds) }
        $t.HasQualifyingPbiCapacity | Should -BeTrue
    }
    It 'audit finding 34: the Premium Per User viewer and its ordinary control differ by the workspace entry alone, off qualifying capacity, and are the reducer''s own row' {
        $ppu = $script:tdGrid.Traits.pbiLogViewerPpu
        $shared = $script:tdGrid.Traits.pbiLogViewerShared
        # Everything but the workspace map is the same value on both.
        foreach ($k in @($ppu.Keys | Where-Object { $_ -ne '_Tenant' })) { ($shared[$k] | ConvertTo-Json -Compress) | Should -Be ($ppu[$k] | ConvertTo-Json -Compress) -Because $k }
        @($shared._Tenant.Keys | Sort-Object) | Should -Be @($ppu._Tenant.Keys | Sort-Object)
        foreach ($k in @($ppu._Tenant.Keys | Where-Object { $_ -ne 'PbiWorkspaceMap' })) {
            ($shared._Tenant[$k] | ConvertTo-Json -Depth 6 -Compress) | Should -Be ($ppu._Tenant[$k] | ConvertTo-Json -Depth 6 -Compress) -Because $k
        }
        $ppu._Tenant.HasQualifyingPbiCapacity | Should -BeFalse -Because 'a Premium Per User capacity is not one a free viewer may read from'
        $ppu._Tenant.PbiActivityComplete | Should -BeTrue
        $row = $ppu._Tenant.PbiActivityProfile[$script:tdUpn]
        $ws = @($row.ViewerWorkspaceIds)[0]
        $pe = $ppu._Tenant.PbiWorkspaceMap[$ws]; $se = $shared._Tenant.PbiWorkspaceMap[$ws]
        $pe.IsPpu | Should -BeTrue; $pe.Sku | Should -Be 'PPU'; $pe.AllowsFreeViewers | Should -BeFalse; $pe.IsShared | Should -BeTrue; $pe.IsUnresolvedCapacity | Should -BeFalse
        $se.IsPpu | Should -BeFalse; $se.Sku | Should -Be ''; $se.AllowsFreeViewers | Should -BeFalse; $se.IsShared | Should -BeTrue; $se.IsUnresolvedCapacity | Should -BeFalse
        $pe.Name | Should -Be $se.Name
        $ppu.PbiRole | Should -Be $row.Role; $ppu.PbiEventCount | Should -Be $row.EventCount
        $row.LastActivityUtc | Should -BeNullOrEmpty
        # The collector's own reduction of the same events, key for key: a hand-shaped row that drifted from the
        # reducer (the confirmed set above all, which 177's Premium Per User remedy reads) fails here.
        Import-Module (Join-Path $script:repoRoot 'modules\PbiActivityCollection.psm1') -Force -DisableNameChecking
        $rows = @(1..[int]$row.EventCount | ForEach-Object { [PSCustomObject]@{ UserId = $script:tdUpn; Activity = @($row.ViewerOps)[0]; WorkspaceId = $ws; DatasetId = @($row.ViewedDatasetIds)[0]; ConsumptionMethod = @($row.ConsumptionMethods)[0] } })
        $built = (ConvertTo-PbiUserProfile -Rows $rows)[$script:tdUpn]
        @($row.Keys | Sort-Object) | Should -Be @($built.Keys | Sort-Object)
        foreach ($k in @($built.Keys)) { (@($row[$k]) -join ',') | Should -BeExactly (@($built[$k]) -join ',') -Because $k }
        @($row.ConfirmedWorkspaceIds) | Should -Be @($ws)
        foreach ($t in @($ppu._Tenant, $shared._Tenant)) {
            $f = Get-PbiSharedConsumptionFacts -UserProfile $t.PbiActivityProfile[$script:tdUpn] -WorkspaceMap $t.PbiWorkspaceMap
            $f.SharedWorkspaceCount | Should -Be 1
            $f.UnconfirmedPpuWorkspaceCount | Should -Be 0
        }
        (Get-PbiSharedConsumptionFacts -UserProfile $row -WorkspaceMap $ppu._Tenant.PbiWorkspaceMap).HasPpuConsumption | Should -BeTrue
        (Get-PbiSharedConsumptionFacts -UserProfile $row -WorkspaceMap $shared._Tenant.PbiWorkspaceMap).HasPpuConsumption | Should -BeFalse
        # The four shapes, each a twin of the active member, and the stacks the changed figures are booked on.
        @($script:tdGrid.Shapes.nonGuestActivePbiViewerPpu) | Should -Be (@($script:tdGrid.Shapes.nonGuestActive) + 'pbiLogViewerPpu')
        @($script:tdGrid.Shapes.nonGuestActivePbiViewerShared) | Should -Be (@($script:tdGrid.Shapes.nonGuestActive) + 'pbiLogViewerShared')
        @($script:tdGrid.Shapes.nonGuestActivePbiViewerPpuDisE5PowerBi) | Should -Be (@($script:tdGrid.Shapes.nonGuestActivePbiViewerPpu) + 'disE5PowerBi')
        @($script:tdGrid.Shapes.nonGuestActivePbiViewerSharedDisE5PowerBi) | Should -Be (@($script:tdGrid.Shapes.nonGuestActivePbiViewerShared) + 'disE5PowerBi')
        $keys = @($script:tdGrid.Stacks | ForEach-Object { @($_) -join '+' })
        foreach ($k in @('SPE_E3', 'SPE_E5')) { $keys | Should -Contain $k -Because 'the suite alone: no Power BI licence on the first, the bundled plan on the second' }
    }
    It 'carries no last-activity date, so no card text moves with the calendar' {
        $script:tdGrid.Traits.pbiLogViewer._Tenant.PbiActivityProfile[$script:tdUpn].LastActivityUtc | Should -BeNullOrEmpty
        $script:tdGrid.Traits.pbiLogAuthor._Tenant.PbiActivityProfile[$script:tdUpn].LastActivityUtc | Should -BeNullOrEmpty
        foreach ($t in @('pbiNoEvents', 'pbiLogViewer', 'pbiLogAuthor')) { $script:tdGrid.Traits[$t].ContainsKey('PbiLastActivityUtc') | Should -BeFalse }
    }
    It 'gives the author trait the viewer''s complete log and inventory, with the seat''s own row author-only and in the collector''s classification' {
        $viewer = $script:tdGrid.Traits.pbiLogViewer
        $author = $script:tdGrid.Traits.pbiLogAuthor
        @($author._TenantData) | Should -Be @('PbiActivityData')
        foreach ($k in @('PbiActivityLoaded', 'PbiActivityComplete', 'PbiActivityWindowDays', 'PbiActivityDaysRead', 'PbiWorkspaceMap', 'PbiDatasetMap', 'PbiWorkspaceMapComplete', 'HasQualifyingPbiCapacity')) {
            ($author._Tenant[$k] | ConvertTo-Json -Depth 6 -Compress) | Should -Be ($viewer._Tenant[$k] | ConvertTo-Json -Depth 6 -Compress) -Because $k
        }
        $row = $author._Tenant.PbiActivityProfile[$script:tdUpn]
        $row.Role | Should -Be 'Author'
        $author.PbiRole | Should -Be $row.Role
        $author.PbiEventCount | Should -Be $row.EventCount
        [int]$row.AuthorEventCount | Should -Be ([int]$row.EventCount) -Because 'an author-only row: every event is an authoring one'
        [int]$row.ViewerEventCount | Should -Be 0
        @($row.ViewerOps).Count | Should -Be 0
        @($row.ViewerWorkspaceIds).Count | Should -Be 0 -Because 'the workspace the author wrote in is an author workspace, never a viewed one'
        @($row.AuthorWorkspaceIds).Count | Should -BeGreaterThan 0
        @($row.AllWorkspaceIds) | Should -Be @($row.AuthorWorkspaceIds)
        foreach ($ws in @($row.AuthorWorkspaceIds)) { $author._Tenant.PbiWorkspaceMap.ContainsKey($ws) | Should -BeTrue }
        # The collector's own classification of the same events: a hand-shaped row keeps passing after the
        # collector's shape moves, a row built by ConvertTo-PbiUserProfile does not.
        Import-Module (Join-Path $script:repoRoot 'modules\PbiActivityCollection.psm1') -Force -DisableNameChecking
        # (The getter returns the vocabulary behind a leading comma; assigned, it stays one string[].)
        $authorVocabulary = Get-PbiAuthorOperations
        $authorVocabulary.Count | Should -BeGreaterThan 5 -Because 'non-vacuity: the vocabulary has to be read'
        foreach ($op in @($row.AuthorOps)) { $op | Should -BeIn $authorVocabulary -Because 'the trait names an operation the collector classes as authoring' }
        $ws1 = @($row.AuthorWorkspaceIds)[0]
        $rows = @(1..[int]$row.EventCount | ForEach-Object { [PSCustomObject]@{ UserId = $script:tdUpn; Activity = @($row.AuthorOps)[0]; WorkspaceId = $ws1; CreationTime = '2026-08-20T10:00:00Z' } })
        $built = (ConvertTo-PbiUserProfile -Rows $rows)[$script:tdUpn]
        $built.Role | Should -Be $row.Role
        [int]$built.EventCount | Should -Be ([int]$row.EventCount)
        [int]$built.AuthorEventCount | Should -Be ([int]$row.AuthorEventCount)
        @($built.AuthorWorkspaceIds) | Should -Be @($row.AuthorWorkspaceIds)
        @($built.ViewedWorkspaceIds).Count | Should -Be 0
    }
    It 'puts each trait on a twin of nonGuestActive and holds the licences its data is about' {
        foreach ($pair in @(@('nonGuestActiveCpcIdle', 'cpcIdle'), @('nonGuestActiveCpcLowUse', 'cpcLowUse'), @('nonGuestActivePbiNoEvents', 'pbiNoEvents'), @('nonGuestActivePbiViewer', 'pbiLogViewer'), @('nonGuestActivePbiAuthor', 'pbiLogAuthor'))) {
            @($script:tdGrid.Shapes[$pair[0]]) | Should -Be (@($script:tdGrid.Shapes.nonGuestActive) + $pair[1])
        }
        $keys = @($script:tdGrid.Stacks | ForEach-Object { @($_) -join '+' })
        foreach ($k in @('SPE_E3+CPC_E_2C_8GB_128GB', 'SPE_E3+POWER_BI_PRO', 'SPE_E3+PBI_PREMIUM_PER_USER', 'SPE_E3+POWER_BI_PRO+PBI_PREMIUM_PER_USER')) { $keys | Should -Contain $k }
    }
    It 'puts a licensed guest beside each Power BI log: gActive plus the trait, and the mailbox-less guest with the view-only log' {
        # 2026-10-09: no grid seat was a guest with an activity log, so no sweep saw 176 book beside a booked
        # guest review. Each shape differs from its guest twin by that one trait.
        foreach ($pair in @(@('gActivePbiViewer', 'pbiLogViewer'), @('gActivePbiNoEvents', 'pbiNoEvents'), @('gActivePbiAuthor', 'pbiLogAuthor'))) {
            @($script:tdGrid.Shapes[$pair[0]]) | Should -Be (@($script:tdGrid.Shapes.gActive) + $pair[1])
        }
        @($script:tdGrid.Shapes.gNoMbxPbiViewer) | Should -Be (@($script:tdGrid.Shapes.gNoMbx) + 'pbiLogViewer')
        @($script:tdGrid.Traits.guest.IsGuest, $script:tdGrid.Traits.guest.IsGuestWithLicense) | Should -Be @($true, $true)
    }
}

Describe 'SeatSweep.Compare.psm1 -- the worker copy is the pre-helper code: the name rule alone, every switched-off token entering the set' {
    # The copy resolves a tree from before Get-LoaPlanNameToStringIdMap / Get-LoaUserDisabledPlanSet,
    # so it must keep that tree's behaviour exactly: no explicit archive entry, and every mapped
    # token of a switched-off plan in the set whoever else provides it. The tree's helpers differ
    # by those two rules only (tests/SkuInventory.Tests.ps1 pins them); a copy "fixed" to follow
    # them would make a sweep against an older baseline hide the very change it measures.
    BeforeAll {
        Import-Module (Join-Path $script:repoRoot 'modules\Helpers.psm1') -Force -DisableNameChecking
        $script:wcSku = Import-Module (Join-Path $script:repoRoot 'modules\SkuInventory.psm1') -Force -DisableNameChecking -PassThru
        $script:wcSuites = (Initialize-SkuData -ScriptRoot $script:repoRoot).SuiteIncludes
        # Every catalogue token, its _S_ spelling, the Exchange plans' Microsoft names, and every
        # plan the grid lists.
        $names = [System.Collections.Generic.List[string]]::new()
        foreach ($vals in $script:wcSuites.Values) {
            foreach ($v in $vals) { $names.Add($v); $i = $v.IndexOf('_'); if ($i -gt 0) { $names.Add($v.Substring(0, $i) + '_S_' + $v.Substring($i + 1)) } }
        }
        foreach ($n in @('EXCHANGE_S_STANDARD', 'EXCHANGE_S_ENTERPRISE', 'EXCHANGE_S_DESKLESS', 'EXCHANGE_S_FOUNDATION')) { $names.Add($n) }
        $wcGrid = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        foreach ($lic in $wcGrid.ServicePlans.Keys) { foreach ($pn in @($wcGrid.ServicePlans[$lic])) { $names.Add($pn) } }
        $script:wcNames = $names.ToArray()
        $script:wcTreeMap = & $script:wcSku { param($Names, $Suites) Get-LoaPlanNameToStringIdMap -ServicePlanNames $Names -SuiteIncludes $Suites } $script:wcNames $script:wcSuites
        $script:wcCopyMap = Get-SweepLegacyPlanNameToStringIdMap -ServicePlanNames $script:wcNames -SuiteIncludes $script:wcSuites
        function script:New-WcPlans { param([string[]]$Names) @(foreach ($n in $Names) { [PSCustomObject]@{ ServicePlanId = "id-$n"; ServicePlanName = $n } }) }
        $script:wcPlans = @{
            'SPB'                   = (New-WcPlans @('EXCHANGE_S_STANDARD', 'EXCHANGE_S_ARCHIVE_ADDON'))
            'EXCHANGEARCHIVE_ADDON' = (New-WcPlans @('EXCHANGE_S_ARCHIVE_ADDON'))
            'EXCHANGEARCHIVE'       = (New-WcPlans @('EXCHANGE_S_ARCHIVE'))
            'EXCHANGEENTERPRISE'    = (New-WcPlans @('EXCHANGE_S_ENTERPRISE'))
        }
        $script:wcParts = @{}
        foreach ($k in $script:wcPlans.Keys) { $script:wcParts[$k] = $k }
        function script:Get-WcSets {
            param($Assigned)
            $tree = & $script:wcSku { param($A, $P, $M, $I, $S) Get-LoaUserDisabledPlanSet -AssignedLicenses $A -SkuIdToServicePlans $P -PlanNameToStringId $M -SkuIdToPartNumber $I -SuiteIncludes $S } $Assigned $script:wcPlans $script:wcTreeMap $script:wcParts $script:wcSuites
            $copy = Get-SweepLegacyDisabledPlanSet -AssignedLicenses $Assigned -SkuIdToServicePlans $script:wcPlans -PlanNameToStringId $script:wcCopyMap
            # -is, not Should -BeOfType: a pipeline would enumerate the set into its strings.
            ($tree -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue
            ($copy -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue
            return @{ Tree = ((@($tree) | Sort-Object) -join ';'); Copy = ((@($copy) | Sort-Object) -join ';') }
        }
    }
    It 'maps what the name rule maps, the same way, and has no entry for the plans the tree maps explicitly' {
        $script:wcCopyMap['EXCHANGE_S_ARCHIVE'] | Should -Be 'EXCHANGE_ARCHIVE' -Because 'the name rule must map (non-vacuity)'
        $script:wcCopyMap['EXCHANGE_S_STANDARD'] | Should -Be 'EXCHANGESTANDARD'
        foreach ($k in $script:wcCopyMap.Keys) { $script:wcTreeMap[$k] | Should -Be $script:wcCopyMap[$k] -Because $k }
        foreach ($p in @('EXCHANGE_S_ARCHIVE_ADDON', 'BI_AZURE_P2')) {
            $script:wcCopyMap.ContainsKey($p) | Should -BeFalse -Because "the explicit entry for $p is the tree's, not the old code's"
        }
        # The archive's entry and, since 2026-10-06, Power BI Pro's (the grid lists BI_AZURE_P2).
        @($script:wcTreeMap.Keys | Where-Object { -not $script:wcCopyMap.ContainsKey($_) } | Sort-Object) | Should -Be @('BI_AZURE_P2', 'EXCHANGE_S_ARCHIVE_ADDON') -Because 'the explicit entries are the only map differences'
    }
    It 'adds every switched-off plan''s token whoever else provides it -- where the tree withholds one, the old set keeps it' {
        $cases = @(
            @{ Name = 'Exchange Server archive off, nothing else held'; Copy = 'EXCHANGE_ARCHIVE;EXCHANGE_S_ARCHIVE'; Tree = 'EXCHANGE_ARCHIVE;EXCHANGE_S_ARCHIVE'
               Assigned = @(@{ skuId = 'EXCHANGEARCHIVE'; disabledPlans = @('id-EXCHANGE_S_ARCHIVE') }) }
            @{ Name = 'Exchange Server archive off beside Plan 2'; Copy = 'EXCHANGE_ARCHIVE;EXCHANGE_S_ARCHIVE'; Tree = 'EXCHANGE_S_ARCHIVE'
               Assigned = @(@{ skuId = 'EXCHANGEENTERPRISE'; disabledPlans = @() }, @{ skuId = 'EXCHANGEARCHIVE'; disabledPlans = @('id-EXCHANGE_S_ARCHIVE') }) }
            @{ Name = 'Business Premium archive off, alone'; Copy = 'EXCHANGE_S_ARCHIVE_ADDON'; Tree = 'EXCHANGE_ARCHIVE;EXCHANGE_S_ARCHIVE_ADDON'
               Assigned = @(@{ skuId = 'SPB'; disabledPlans = @('id-EXCHANGE_S_ARCHIVE_ADDON') }) }
            @{ Name = 'the add-on off beside a live Business Premium'; Copy = 'EXCHANGE_S_ARCHIVE_ADDON'; Tree = 'EXCHANGE_S_ARCHIVE_ADDON'
               Assigned = @(@{ skuId = 'SPB'; disabledPlans = @() }, @{ skuId = 'EXCHANGEARCHIVE_ADDON'; disabledPlans = @('id-EXCHANGE_S_ARCHIVE_ADDON') }) }
            @{ Name = 'an unknown licence beside a fully enabled one'; Copy = ''; Tree = ''
               Assigned = @(@{ skuId = 'NOT_IN_THE_TENANT'; disabledPlans = @('id-EXCHANGE_S_ARCHIVE') }, @{ skuId = 'SPB'; disabledPlans = @() }) }
        )
        foreach ($c in $cases) {
            $sets = Get-WcSets -Assigned $c.Assigned
            $sets.Copy | Should -BeExactly $c.Copy -Because "the old code, $($c.Name)"
            $sets.Tree | Should -BeExactly $c.Tree -Because "the tree's helper, $($c.Name)"
        }
    }
}
Describe 'Invoke-SeatSweep.ps1 -- a switched-off plan is resolved by the swept tree''s own SkuInventory code' {
    # The seat's UserDisabledPlansMap entry and its EffectiveSkuSet filter come from the tree's
    # plan-name map and its per-user set, so a change to either is visible to a sweep. Business
    # Premium's archive plan reaches the archive token through the map's explicit entry; the same
    # plan switched off beside a licence that still provides the archive -- and the Exchange
    # Server archive's plan beside Exchange Online (Plan 2) -- leaves the token out, so nothing
    # moves there; a tree from before the helpers adds it and moves 210's card.
    BeforeAll {
        $script:dpSweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $script:dpExpectedUnknownResolver = Get-ExpectedUnknownSkuResolver
        $script:dpOut = Join-Path $TestDrive 'disabled-plans'
        $script:dpDiff = & $script:dpSweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot -Families 'Enterprise' -PstnData $false `
            -Shapes @('nonGuestActive', 'nonGuestActiveDisServerArchive', 'nonGuestActiveDisBpArchive', 'nonGuestActiveDisAddonArchive', 'disabledHold', 'disabledHoldDisBpArchive', 'nonGuestArchiveWarningNative', 'nonGuestArchiveWarningNativeDisBpArchive') `
            -Stacks @('EXCHANGEENTERPRISE+EXCHANGEARCHIVE', 'SPB', 'SPB+EXCHANGEARCHIVE_ADDON') `
            -OutputDirectory $script:dpOut -BaselineLabel 'left' -CandidateLabel 'right' -PassThru
        $script:dpRun = Get-Content (Join-Path $script:dpOut 'run-candidate.json') -Raw | ConvertFrom-Json
        function script:Get-DpSeat { param($Run, [string]$Shape, [string]$Stack) @($Run.seats | Where-Object { $_.seat -eq "Enterprise/pstn=False/$Shape/$Stack" })[0] }
        function script:Get-DpRecs { param($Seat) return ($Seat.recs | ConvertTo-Json -Depth 4 -Compress) }

        # A tree from before the helpers: the same code with both renamed away.
        $script:dpOld = Join-Path $TestDrive 'pre-helper-tree'
        New-Item -ItemType Directory -Path $script:dpOld -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'modules') -Destination (Join-Path $script:dpOld 'modules') -Recurse
        Copy-Item -Path (Join-Path $script:repoRoot 'scenarios') -Destination (Join-Path $script:dpOld 'scenarios') -Recurse
        New-Item -ItemType Directory -Path (Join-Path $script:dpOld 'data') -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuData.json') -Destination (Join-Path $script:dpOld 'data')
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuPricing.csv') -Destination (Join-Path $script:dpOld 'data')
        # 2026-10-03: nor has it Get-LoaEffectiveSkuSet -- the worker then filters EffectiveSkuSet with
        # its inline flat copy, as that tree's Build-UserContext did.
        $hlpPath = Join-Path $script:dpOld 'modules\Helpers.psm1'
        $hlpSrc = [System.IO.File]::ReadAllText($hlpPath)
        $hlpSrc.Contains('function Get-LoaEffectiveSkuSet {') | Should -BeTrue -Because 'the copy renames Get-LoaEffectiveSkuSet'
        [System.IO.File]::WriteAllText($hlpPath, $hlpSrc.Replace('function Get-LoaEffectiveSkuSet {', 'function Get-LoaEffectiveSkuSet-Renamed {'), [System.Text.UTF8Encoding]::new($false))
        $skuPath = Join-Path $script:dpOld 'modules\SkuInventory.psm1'
        $src = [System.IO.File]::ReadAllText($skuPath)
        foreach ($fn in @('Get-LoaPlanNameToStringIdMap', 'Get-LoaUserDisabledPlanSet', 'Get-LoaUserLicenseOffTokenMap')) {
            $src.Contains("function $fn {") | Should -BeTrue -Because "the copy renames $fn"
            $src = $src.Replace("function $fn {", "function $fn-Renamed {")
        }
        [System.IO.File]::WriteAllText($skuPath, $src, [System.Text.UTF8Encoding]::new($false))
        $script:dpOldOut = Join-Path $TestDrive 'disabled-plans-pre-helper'
        $script:dpOldDiff = & $script:dpSweep -BaselinePath $script:dpOld -CandidatePath $script:repoRoot -Families 'Enterprise' -PstnData $false `
            -Shapes @('nonGuestActive', 'nonGuestActiveDisServerArchive') -Stacks @('EXCHANGEENTERPRISE+EXCHANGEARCHIVE') `
            -OutputDirectory $script:dpOldOut -BaselineLabel 'pre-helper' -CandidateLabel 'current' -PassThru 6>&1
    }
    It 'records which code resolved the seats and how many had a plan switched off' {
        $script:dpDiff.invariants.verdict | Should -Be 'PASS'
        $script:dpDiff.seatsCompared | Should -Be 24
        $script:dpRun.grid.disabledPlanResolver | Should -Be 'tree'
        $script:dpRun.grid.disabledPlanSeats | Should -Be 8
        # The per-licence map 070 reads comes from the tree's own helper, one entry per seat with a
        # plan off (2026-10-02).
        $script:dpRun.grid.licenseOffMapResolver | Should -Be 'tree'
        $script:dpRun.grid.licenseOffMapSeats | Should -Be 8
        # And EffectiveSkuSet from the tree's own Get-LoaEffectiveSkuSet (2026-10-03).
        $script:dpRun.grid.effectiveSetResolver | Should -Be 'tree'
        # And the unknown-licence flag from the tree's own test (2026-10-08).
        $script:dpRun.grid.unknownSkuResolver | Should -Be $script:dpExpectedUnknownResolver
        $script:dpExpectedUnknownResolver | Should -BeIn @('tree', 'understood', 'known') -Because 'the current tree must carry one of the unknown-licence helpers, or the worker would feed no seat the flag'
        $script:dpExpectedUnknownResolver | Should -Be 'tree' -Because 'the current tree exports Get-LoaUnknownSkus, the helper Build-UserContext itself calls'
    }
    It 'resolves Business Premium''s archive plan to the archive token through the tree''s explicit entry' {
        (Get-DpSeat $script:dpRun 'nonGuestActiveDisBpArchive' 'SPB').disabledPlans | Should -BeExactly 'EXCHANGE_ARCHIVE;EXCHANGE_S_ARCHIVE_ADDON'
    }
    It 'leaves the token out while another held licence still provides the archive, so no card moves' {
        foreach ($pair in @(
            @{ Shape = 'nonGuestActiveDisServerArchive'; Stack = 'EXCHANGEENTERPRISE+EXCHANGEARCHIVE'; Off = 'EXCHANGE_S_ARCHIVE' },
            @{ Shape = 'nonGuestActiveDisAddonArchive';  Stack = 'SPB+EXCHANGEARCHIVE_ADDON';          Off = 'EXCHANGE_S_ARCHIVE_ADDON' },
            @{ Shape = 'nonGuestActiveDisBpArchive';     Stack = 'SPB+EXCHANGEARCHIVE_ADDON';          Off = 'EXCHANGE_S_ARCHIVE_ADDON' }
        )) {
            $off = Get-DpSeat $script:dpRun $pair.Shape $pair.Stack
            $twin = Get-DpSeat $script:dpRun 'nonGuestActive' $pair.Stack
            $off.disabledPlans | Should -BeExactly $pair.Off -Because "$($pair.Shape) on $($pair.Stack)"
            # 070 reads the per-licence map instead (2026-10-02): with Business Premium's own archive
            # off, the live add-on is the archive -- still its duplicate, with the same money, but
            # at Review, Business Premium's archive plan to be switched back on first. Every other
            # card is the twin's.
            $offRecs = @($off.recs | Where-Object { $_.tag -ne 'DUPLICATE' })
            $twinRecs = @($twin.recs | Where-Object { $_.tag -ne 'DUPLICATE' })
            ($offRecs | ConvertTo-Json -Depth 4 -Compress) | Should -BeExactly ($twinRecs | ConvertTo-Json -Depth 4 -Compress) -Because "$($pair.Shape) on $($pair.Stack) still has a live archive"
            $offDup = @($off.recs | Where-Object { $_.tag -eq 'DUPLICATE' })
            $twinDup = @($twin.recs | Where-Object { $_.tag -eq 'DUPLICATE' })
            $offDup.Count | Should -Be $twinDup.Count -Because "$($pair.Shape) on $($pair.Stack)"
            for ($i = 0; $i -lt $offDup.Count; $i++) {
                (ConvertTo-StableDecimal $offDup[$i].savings) | Should -Be ((ConvertTo-StableDecimal $twinDup[$i].savings)) -Because "$($pair.Shape) on $($pair.Stack): the same money"
                $expectConf = if ($pair.Shape -eq 'nonGuestActiveDisBpArchive') { 'Review' } else { $twinDup[$i].confidence }
                $offDup[$i].confidence | Should -Be $expectConf -Because "$($pair.Shape) on $($pair.Stack)"
            }
        }
        @((Get-DpSeat $script:dpRun 'nonGuestActive' 'SPB+EXCHANGEARCHIVE_ADDON').recs | Where-Object { $_.tag -eq 'DUPLICATE' }).Count | Should -Be 1 -Because 'CONTROL: with every plan on, the add-on is Business Premium''s duplicate'
        $redundant = @((Get-DpSeat $script:dpRun 'nonGuestActiveDisServerArchive' 'EXCHANGEENTERPRISE+EXCHANGEARCHIVE').recs | Where-Object { $_.tag -eq 'REDUNDANT_ARCHIVE' })
        $redundant.Count | Should -Be 1
        (ConvertTo-StableDecimal $redundant[0].savings) | Should -BeGreaterThan 0 -Because 'the switched-off Exchange Server archive add-on is still redundant beside Plan 2 (non-vacuity of the equality above)'
    }
    It 'reaches the scenarios: Business Premium''s switched-off archive takes the inactive-mailbox card to Review' {
        $twin = @((Get-DpSeat $script:dpRun 'disabledHold' 'SPB').recs | Where-Object { $_.tag -eq 'INACTIVE_HOLD' })
        $off = @((Get-DpSeat $script:dpRun 'disabledHoldDisBpArchive' 'SPB').recs | Where-Object { $_.tag -eq 'INACTIVE_HOLD' })
        $twin.Count | Should -Be 1; $off.Count | Should -Be 1
        $twin[0].confidence | Should -Be 'High'
        $off[0].confidence | Should -Be 'Review'
        $off[0].textHash | Should -Not -Be $twin[0].textHash
    }
    It 'reaches the scenarios through the user''s disabled-plans entry too: the 50 GB archive warning appears only with the archive switched off' {
        # The retained-archive reader 170 uses reads the raw UserDisabledPlansMap entry, not
        # EffectiveSkuSet: with the archive on, a 45 GB archive is measured against the 100 GB
        # initial allocation and stays silent.
        $twin = @((Get-DpSeat $script:dpRun 'nonGuestArchiveWarningNative' 'SPB').recs | Where-Object { $_.tag -eq 'ARCHIVE_STORAGE' })
        $off = @((Get-DpSeat $script:dpRun 'nonGuestArchiveWarningNativeDisBpArchive' 'SPB').recs | Where-Object { $_.tag -eq 'ARCHIVE_STORAGE' })
        $twin.Count | Should -Be 0
        $off.Count | Should -Be 1
    }
    It 'leaves a seat that holds no licence the trait names exactly as its twin' {
        $twin = Get-DpSeat $script:dpRun 'nonGuestActive' 'SPB'
        $off = Get-DpSeat $script:dpRun 'nonGuestActiveDisServerArchive' 'SPB'
        $off.disabledPlans | Should -BeExactly ''
        (Get-DpRecs $off) | Should -BeExactly (Get-DpRecs $twin)
    }
    It 'resolves a tree from before the helpers with the worker copy -- the old flat set -- says so, and reports the attribution as the change' {
        $base = Get-Content (Join-Path $script:dpOldOut 'run-baseline.json') -Raw | ConvertFrom-Json
        $cand = Get-Content (Join-Path $script:dpOldOut 'run-candidate.json') -Raw | ConvertFrom-Json
        $base.grid.disabledPlanResolver | Should -Be 'worker-copy'
        $cand.grid.disabledPlanResolver | Should -Be 'tree'
        # Nor has that tree the per-licence helper: the worker builds no map, as its audit would not.
        $base.grid.licenseOffMapResolver | Should -Be 'none'
        $base.grid.licenseOffMapSeats | Should -Be 0
        $cand.grid.licenseOffMapResolver | Should -Be 'tree'
        $cand.grid.licenseOffMapSeats | Should -Be 1
        $base.grid.effectiveSetResolver | Should -Be 'worker-copy'
        $cand.grid.effectiveSetResolver | Should -Be 'tree'
        # The fixture is a copy of the current modules with the plan helpers renamed away, so its
        # Helpers exports the same unknown-licence test as the current tree: both sides record it.
        $base.grid.unknownSkuResolver | Should -Be $script:dpExpectedUnknownResolver
        $cand.grid.unknownSkuResolver | Should -Be $script:dpExpectedUnknownResolver
        (Get-DpSeat $base 'nonGuestActiveDisServerArchive' 'EXCHANGEENTERPRISE+EXCHANGEARCHIVE').disabledPlans | Should -BeExactly 'EXCHANGE_ARCHIVE;EXCHANGE_S_ARCHIVE'
        (Get-DpSeat $cand 'nonGuestActiveDisServerArchive' 'EXCHANGEENTERPRISE+EXCHANGEARCHIVE').disabledPlans | Should -BeExactly 'EXCHANGE_S_ARCHIVE'
        $diff = @($script:dpOldDiff | Where-Object { $_ -isnot [string] -and $null -ne $_.PSObject.Properties['invariants'] })[0]
        $diff.seatsCompared | Should -Be 2
        $diff.seatsDiffering | Should -Be 1
        @($diff.rows.higher).Count | Should -Be 1 -Because 'the redundant Exchange Server archive add-on is booked again beside Plan 2'
        @($diff.rows.lower).Count | Should -Be 0
        $md = Get-Content (Join-Path $script:dpOldOut 'seat-sweep.md') -Raw
        $md | Should -Match "NOTE: the baseline tree predates SkuInventory\.psm1's disabled-plan helpers -- its 1 seat\(s\) with a plan switched off"
        $md | Should -Not -Match 'NOTE: the candidate tree predates'
        $hostText = @($script:dpOldDiff | Where-Object { $_ -is [string] -or $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { [string]$_ }) -join "`n"
        $hostText | Should -Match "NOTE: the baseline tree predates SkuInventory\.psm1's disabled-plan helpers"
    }
    It 'filters EffectiveSkuSet the way UserContext does: Business Premium''s Exchange plan switched off silences 170''s Plan 1 mailbox warning' {
        # A grid copy with a near-quota shape carrying the grid's disBpExchange trait, which
        # switches EXCHANGE_S_STANDARD off on Business Premium. The tree maps it to
        # EXCHANGESTANDARD, the token 170 reads from EffectiveSkuSet (not from the raw map) to
        # decide the mailbox is Plan-1-tier -- so only the EffectiveSkuSet filter moves this card.
        $src = Get-GridCopyText
        $edits = @(
            , @("        exMeasuredNearQuota               = @('exchangeRows', 'webOnly', 'nearQuotaMbx')", "        exMeasuredNearQuota               = @('exchangeRows', 'webOnly', 'nearQuotaMbx')`r`n        zzNearQuotaOffSpbExchange         = @('exchangeRows', 'webOnly', 'nearQuotaMbx', 'disBpExchange')")
        )
        foreach ($e in $edits) {
            $src.Contains($e[0]) | Should -BeTrue -Because "the grid copy is patched at: $($e[0].Trim())"
            $src = $src.Replace($e[0], $e[1])
        }
        $gridCopy = Join-Path $TestDrive 'grid-spb-exchange-off.psd1'
        [System.IO.File]::WriteAllText($gridCopy, $src, [System.Text.Encoding]::ASCII)
        $out = Join-Path $TestDrive 'spb-exchange-off'
        $null = & $script:dpSweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot -GridPath $gridCopy -Families 'Business' -PstnData $false `
            -Shapes @('exMeasuredNearQuota', 'zzNearQuotaOffSpbExchange') -Stacks @('SPB') -OutputDirectory $out
        $run = Get-Content (Join-Path $out 'run-candidate.json') -Raw | ConvertFrom-Json
        $twin = @($run.seats | Where-Object { $_.shape -eq 'exMeasuredNearQuota' })[0]
        $off = @($run.seats | Where-Object { $_.shape -eq 'zzNearQuotaOffSpbExchange' })[0]
        $off.disabledPlans | Should -BeExactly 'EXCHANGESTANDARD;EXCHANGE_S_STANDARD' -Because 'ordinal order, as the worker records it'
        @($twin.recs | Where-Object { $_.tag -eq 'MAILBOX_STORAGE' }).Count | Should -Be 1 -Because 'the control: 95,000 MB is above 90% of the 100 GB Business mailbox'
        @($off.recs | Where-Object { $_.tag -eq 'MAILBOX_STORAGE' }).Count | Should -Be 0 -Because 'EXCHANGESTANDARD left EffectiveSkuSet with the plan'
    }
    It 'reads which licence has Plan 1 switched off: the live standalone goes only once the suite''s plan is back on, a switched-off one is put forward (2026-10-02)' {
        # Business Premium's own Exchange plan off beside a live standalone enters the flat set
        # exactly like the standalone's off beside Business Premium (only the archive token is
        # attributed there); 070 reads the per-licence map, which tells the two apart.
        $out = Join-Path $TestDrive 'plan1-both-ways'
        $null = & $script:dpSweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot -Families 'Business' -PstnData $false `
            -Shapes @('nonGuestActive', 'nonGuestActiveDisBpExchange', 'nonGuestActiveDisStandaloneP1') -Stacks @('SPB+EXCHANGESTANDARD') -OutputDirectory $out
        $run = Get-Content (Join-Path $out 'run-candidate.json') -Raw | ConvertFrom-Json
        $seat = { param($Shape) @($run.seats | Where-Object { $_.shape -eq $Shape })[0] }
        @((& $seat 'nonGuestActive').recs | Where-Object { $_.tag -eq 'DUPLICATE' }).Count | Should -Be 1 -Because 'CONTROL: with every plan on, the standalone Plan 1 is the duplicate'
        foreach ($shape in @('nonGuestActiveDisBpExchange', 'nonGuestActiveDisStandaloneP1')) {
            (& $seat $shape).disabledPlans | Should -BeExactly 'EXCHANGESTANDARD;EXCHANGE_S_STANDARD' -Because "$shape -- the flat set reads the two alike"
        }
        $live = @((& $seat 'nonGuestActiveDisBpExchange').recs | Where-Object { $_.tag -eq 'DUPLICATE' })
        $live.Count | Should -Be 1
        $live[0].confidence | Should -Be 'Review' -Because 'the live standalone is the mailbox''s only live plan until Business Premium''s is back on'
        (ConvertTo-StableDecimal $live[0].savings) | Should -Be ((ConvertTo-StableDecimal @((& $seat 'nonGuestActive').recs | Where-Object { $_.tag -eq 'DUPLICATE' })[0].savings))
        $dead = @((& $seat 'nonGuestActiveDisStandaloneP1').recs | Where-Object { $_.tag -eq 'DUPLICATE' })
        $dead.Count | Should -Be 1 -Because 'the switched-off standalone provides nothing Business Premium does not provide live'
        $dead[0].confidence | Should -Be 'High'
    }
    It 'builds the per-licence map through the tree: Office 365 E3''s Exchange plan off takes the Plan 1 coverage its row carries through it (2026-10-02)' {
        # Office 365 E3 has one Exchange plan, EXCHANGE_S_ENTERPRISE; its row's EXCHANGESTANDARD rides
        # on it. The flat set gets EXCHANGEENTERPRISE alone -- so only the tree's per-licence helper
        # can keep 070 from naming the live standalone Plan 1 a duplicate of a suite whose mailbox
        # plan is off -- at High; the card goes to Review, E3's plan to be switched back on first.
        $out = Join-Path $TestDrive 'e3-exchange-off'
        $null = & $script:dpSweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot -Families 'Enterprise' -PstnData $false `
            -Shapes @('nonGuestActive', 'nonGuestActiveDisE3Exchange') -Stacks @('ENTERPRISEPACK+EXCHANGESTANDARD') -OutputDirectory $out
        $run = Get-Content (Join-Path $out 'run-candidate.json') -Raw | ConvertFrom-Json
        $seat = { param($Shape) @($run.seats | Where-Object { $_.shape -eq $Shape })[0] }
        $run.grid.licenseOffMapSeats | Should -Be 1
        (& $seat 'nonGuestActiveDisE3Exchange').disabledPlans | Should -BeExactly 'EXCHANGEENTERPRISE;EXCHANGE_S_ENTERPRISE' -Because 'the flat set carries the Plan 2 token alone (ordinal order, as the worker records it)'
        $on = @((& $seat 'nonGuestActive').recs | Where-Object { $_.tag -eq 'DUPLICATE' })
        $on.Count | Should -Be 1 -Because 'CONTROL: with every plan on, the standalone Plan 1 is the duplicate'
        $on[0].confidence | Should -Be 'High'
        $off = @((& $seat 'nonGuestActiveDisE3Exchange').recs | Where-Object { $_.tag -eq 'DUPLICATE' })
        $off.Count | Should -Be 1
        $off[0].confidence | Should -Be 'Review' -Because 'the live standalone is the mailbox''s only live Exchange plan until E3''s is back on'
        (ConvertTo-StableDecimal $off[0].savings) | Should -Be ((ConvertTo-StableDecimal $on[0].savings))
        $off[0].textHash | Should -Not -Be $on[0].textHash
    }
    It 'carries the per-licence reading through the worker in every new direction, the seat where both licences have the plan off included (review, PR #326)' {
        $out = Join-Path $TestDrive 'per-licence-directions'
        $null = & $script:dpSweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot -Families 'Enterprise' -PstnData $false `
            -Shapes @('nonGuestActive', 'nonGuestActiveDisE5Exchange', 'nonGuestActiveDisE3SharePoint', 'nonGuestActiveDisStandaloneP2', 'nonGuestActiveDisP1Both', 'nonGuestActiveDisBpExchange', 'nonGuestActiveDisArchiveBoth', 'nonGuestActiveDisE3Exchange', 'nonGuestActiveDisP2Both') `
            -Stacks @('SPE_E5+ENTERPRISEPACK', 'ENTERPRISEPACK+SHAREPOINTSTANDARD', 'SPB+EXCHANGEENTERPRISE', 'ENTERPRISEPACK+EXCHANGEENTERPRISE', 'SPB+EXCHANGESTANDARD', 'ENTERPRISEPACK+WIN10_PRO_ENT_SUB+EXCHANGEARCHIVE_ADDON') -OutputDirectory $out
        $run = Get-Content (Join-Path $out 'run-candidate.json') -Raw | ConvertFrom-Json
        $seatOf = { param($Shape, $Stack) @($run.seats | Where-Object { $_.shape -eq $Shape -and $_.stack -eq $Stack })[0] }
        $dup = { param($Shape, $Stack) @((& $seatOf $Shape $Stack).recs | Where-Object { $_.tag -eq 'DUPLICATE' }) }
        foreach ($case in @(
            @{ Shape = 'nonGuestActiveDisE5Exchange';   Stack = 'SPE_E5+ENTERPRISEPACK';             Confidence = 'Review'; Why = 'Microsoft 365 E5 holds Exchange switched off; Office 365 E3 is the live one' }
            @{ Shape = 'nonGuestActiveDisE3SharePoint'; Stack = 'ENTERPRISEPACK+SHAREPOINTSTANDARD'; Confidence = 'Review'; Why = 'Office 365 E3 holds SharePoint switched off; the standalone is the live one' }
            @{ Shape = 'nonGuestActiveDisStandaloneP2'; Stack = 'SPB+EXCHANGEENTERPRISE';            Confidence = 'Review'; Why = 'every plan of Plan 2''s bundle row is off -- the hedged all-off arm' }
            @{ Shape = 'nonGuestActiveDisStandaloneP2'; Stack = 'ENTERPRISEPACK+EXCHANGEENTERPRISE'; Confidence = 'High';   Why = 'a switched-off standalone beside a suite that provides it live' }
            @{ Shape = 'nonGuestActiveDisP1Both';       Stack = 'SPB+EXCHANGESTANDARD';              Confidence = 'Review'; Why = 'both licences have Plan 1 switched off: the standalone is put forward hedged, nothing to switch on first (owner decision 2026-10-03)' }
            @{ Shape = 'nonGuestActiveDisArchiveBoth';  Stack = 'ENTERPRISEPACK+WIN10_PRO_ENT_SUB+EXCHANGEARCHIVE_ADDON'; Confidence = 'Review'; Why = 'both licences have the archive switched off: the add-on is put forward hedged (owner decision 2026-10-03)' }
            @{ Shape = 'nonGuestActiveDisP2Both';       Stack = 'SPB+EXCHANGEENTERPRISE';            Confidence = 'Review'; Why = 'both mailboxes switched off: Plan 2 is put forward hedged beside Business Premium (owner decision 2026-10-03)' }
        )) {
            $control = & $dup 'nonGuestActive' $case.Stack
            $control.Count | Should -Be 1 -Because "CONTROL: with every plan on, $($case.Stack) puts its duplicate forward"
            $control[0].confidence | Should -Be 'High' -Because "CONTROL on $($case.Stack)"
            $card = & $dup $case.Shape $case.Stack
            $card.Count | Should -Be 1 -Because "$($case.Shape) on $($case.Stack)"
            $card[0].confidence | Should -Be $case.Confidence -Because $case.Why
            (ConvertTo-StableDecimal $card[0].savings) | Should -Be ((ConvertTo-StableDecimal $control[0].savings)) -Because "$($case.Shape) on $($case.Stack): the same money"
        }
        (& $seatOf 'nonGuestActiveDisP1Both' 'SPB+EXCHANGESTANDARD').disabledPlans | Should -BeExactly 'EXCHANGESTANDARD;EXCHANGE_S_STANDARD'
        # Same confidence and money as Business Premium's Exchange plan off alone (the switch-on path),
        # but not the same card: both off reads "likely redundant", nothing to switch on first.
        foreach ($pair in @(@('nonGuestActiveDisP1Both', 'nonGuestActiveDisBpExchange', 'SPB+EXCHANGESTANDARD'),
                            @('nonGuestActiveDisArchiveBoth', 'nonGuestActiveDisE3Exchange', 'ENTERPRISEPACK+WIN10_PRO_ENT_SUB+EXCHANGEARCHIVE_ADDON'),
                            @('nonGuestActiveDisP2Both', 'nonGuestActiveDisBpExchange', 'SPB+EXCHANGEENTERPRISE'))) {
            $held = & $dup $pair[1] $pair[2]
            $held.Count | Should -Be 1 -Because "$($pair[1]) on $($pair[2])"
            (& $dup $pair[0] $pair[2])[0].textHash | Should -Not -Be $held[0].textHash -Because "$($pair[0]) on $($pair[2])"
        }
    }
    It 'refuses a grid that switches off a plan its ServicePlans table does not list on that licence' {
        $src = [System.IO.File]::ReadAllText((Join-Path $script:toolsDir 'SeatSweep.Grid.psd1'))
        $anchor = "        'EXCHANGEARCHIVE'                              = @('EXCHANGE_S_ARCHIVE')"
        $src.Contains($anchor) | Should -BeTrue -Because 'the grid copy is patched at the ServicePlans row'
        $badGrid = Join-Path $TestDrive 'grid-unlisted-plan.psd1'
        [System.IO.File]::WriteAllText($badGrid, $src.Replace($anchor, "        'EXCHANGEARCHIVE'                              = @('EXCHANGE_S_FOUNDATION')"), [System.Text.Encoding]::ASCII)
        $err = $null
        try {
            & $script:dpSweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot -GridPath $badGrid -Families 'Enterprise' -PstnData $false `
                -Shapes @('nonGuestActiveDisServerArchive') -Stacks @('EXCHANGEENTERPRISE+EXCHANGEARCHIVE') -OutputDirectory (Join-Path $TestDrive 'unlisted-out') | Out-Null
        } catch { $err = $_ }
        $err | Should -Not -BeNullOrEmpty
        # The worker renders its errors as plain text: with colour codes in the log, a wrapped
        # line's continuation no longer starts with the "|" gutter and the fold below misses it.
        "$err".Contains([char]27) | Should -BeFalse -Because 'the worker writes its error log without colour codes'
        # The worker's error log wraps the message at the console width ("     | licence" on
        # the next line); fold those continuation lines back before matching the sentence.
        ("$err" -replace '\r?\n\s*\|\s?', ' ') | Should -Match "'EXCHANGE_S_ARCHIVE' is switched off on 'EXCHANGEARCHIVE', but ServicePlans does not list it on that licence"
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the worker sets HasUnknownSku from the swept tree''s own test (2026-10-08)' {
    # Build-UserContext sets UnknownSkus / HasUnknownSku from the held SKUs. The worker left it at the
    # class default, so no seat reached the arms that read it. The test is the swept tree's own:
    # Test-SkuUnderstood where it exports it, Test-SkuKnown where it does not, nothing (the class
    # default) where it has neither -- recorded as grid.unknownSkuResolver. Since the owner's
    # ruling of 2026-10-09 (an unpriced trial counts as free) the newest helper is Get-LoaUnknownSkus
    # ('tree': not understood AND not recognised free), then Test-SkuUnderstood ('understood'), then
    # Test-SkuKnown ('known'), then nothing ('none').
    #
    # What reads the flag is 070, which puts a duplicate beside an unknown licence forward as
    # DUPLICATE_REVIEW (and the 'Has Unknown SKU' column): that is the observable proof the worker
    # feeds it. 010 does NOT read it for its paid-or-free decision (since the unpriced-licence root
    # fix): it holds a licence with no price above zero that is not recognised free
    # (Test-SkuRecognisedFree) to be paid, so its cards are the same on every tree, flag or no flag.
    #
    # Four trees, all copies of the current modules: 'none' with the three helpers unexported from
    # Helpers (it still exports Test-SkuRecognisedFree and Get-UnpricedLicenseClause, which 010 calls,
    # and calls Test-SkuKnown inside the module), 'known' with Get-LoaUnknownSkus and Test-SkuUnderstood
    # unexported (a plain copy before those helpers exist), 'understood' with only Get-LoaUnknownSkus
    # unexported (the tree as it stood before the ruling), and the current tree. The grid copy adds two
    # stacks holding the deliberate unknown suite, which is unnamed AND unpriced, so every test calls it
    # unknown.
    BeforeAll {
        $script:uskSweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $script:uskExpectedResolver = Get-ExpectedUnknownSkuResolver
        function script:New-UskTree {
            # A copy of the current tree's modules, scenarios and catalogue files whose Helpers no
            # longer exports the named functions. -Require names the ones whose exported-function entry must
            # have been there to remove (Test-SkuUnderstood is absent from a tree that predates it).
            param([string]$Name, [string[]]$DropExports, [string[]]$Require = @())
            $root = Join-Path $TestDrive $Name
            New-Item -ItemType Directory -Path $root -Force | Out-Null
            foreach ($sub in @('modules', 'scenarios')) { Copy-Item -Path (Join-Path $script:repoRoot $sub) -Destination (Join-Path $root $sub) -Recurse }
            New-Item -ItemType Directory -Path (Join-Path $root 'data') -Force | Out-Null
            foreach ($file in @('M365SkuData.json', 'M365SkuPricing.csv')) { Copy-Item -Path (Join-Path $script:repoRoot "data\$file") -Destination (Join-Path $root 'data') }
            $helpersPath = Join-Path $root 'modules\Helpers.psm1'
            $text = [System.IO.File]::ReadAllText($helpersPath)
            foreach ($fn in $DropExports) {
                $exportLine = "(?m)^[ \t]*'$([regex]::Escape($fn))',?[ \t]*\r?\n"
                if ($fn -in $Require) { [regex]::IsMatch($text, $exportLine) | Should -BeTrue -Because "Helpers exports $fn on its own line, which the copy removes" }
                $text = [regex]::Replace($text, $exportLine, '')
            }
            [System.IO.File]::WriteAllText($helpersPath, $text, [System.Text.UTF8Encoding]::new($false))
            return $root
        }
        $script:uskNone = New-UskTree -Name 'unknown-sku-none' -DropExports @('Test-SkuKnown', 'Test-SkuUnderstood', 'Get-LoaUnknownSkus') -Require @('Test-SkuKnown', 'Get-LoaUnknownSkus')
        $script:uskKnown = New-UskTree -Name 'unknown-sku-known' -DropExports @('Test-SkuUnderstood', 'Get-LoaUnknownSkus') -Require @('Get-LoaUnknownSkus')
        $script:uskUnderstood = New-UskTree -Name 'unknown-sku-understood' -DropExports @('Get-LoaUnknownSkus') -Require @('Get-LoaUnknownSkus')

        $gridText = Get-GridCopyText
        $anchor = '    Stacks = @('
        $gridText.Contains($anchor) | Should -BeTrue -Because 'the grid copy is patched at the Stacks list'
        # 2026-10-12: a third stack, the duplicate pair beside Dynamics 365 Business Central Team Members, which the owner priced that day
        # (it is no longer in the grid: the grid's four old Team Members stacks hold Business Central Premium instead).
        $patched = $gridText.Replace($anchor, $anchor + "`r`n        @('ZZ_TOTALLY_UNKNOWN_SUITE'),`r`n        @('SPE_E3', 'EMS', 'ZZ_TOTALLY_UNKNOWN_SUITE'),`r`n        @('SPE_E3', 'EMS', 'DYN365_BUSCENTRAL_TEAM_MEMBER'),")
        $script:uskGrid = Join-Path $TestDrive 'grid-unknown-sku.psd1'
        [System.IO.File]::WriteAllText($script:uskGrid, $patched, [System.Text.Encoding]::ASCII)

        # The copy's two stacks and three of the grid's unpriced-licence ones: a named but unpriced
        # licence, its duplicate beside the suite, and the trial-named licence 010 reads as free. The
        # sweep's own verdict is not asserted: the trees differ in Helpers by construction.
        $script:uskStacks = @('ZZ_TOTALLY_UNKNOWN_SUITE', 'SPE_E3+EMS+ZZ_TOTALLY_UNKNOWN_SUITE', 'DYN365_BUSCENTRAL_PREMIUM', 'SPE_E3+EMS+DYN365_BUSCENTRAL_PREMIUM', 'TEAMS_COMMERCIAL_TRIAL', 'SPE_E3+EMS+TEAMS_COMMERCIAL_TRIAL',
            'SPE_E3+EMS+DYN365_ENTERPRISE_SALES', 'SPE_E3+EMS+DYN365_BUSCENTRAL_TEAM_MEMBER')
        $script:uskOut = Join-Path $TestDrive 'unknown-sku-none-vs-current'
        $null = & $script:uskSweep -BaselinePath $script:uskNone -CandidatePath $script:repoRoot -GridPath $script:uskGrid -Families 'Enterprise' -PstnData $false `
            -Shapes @('disabledPlain', 'disabledShared', 'nonGuestActive') -Stacks $script:uskStacks -OutputDirectory $script:uskOut -BaselineLabel 'none' -CandidateLabel 'current' 6>&1
        $script:uskBase = Get-Content (Join-Path $script:uskOut 'run-baseline.json') -Raw | ConvertFrom-Json
        $script:uskCand = Get-Content (Join-Path $script:uskOut 'run-candidate.json') -Raw | ConvertFrom-Json
        $script:uskKnownOut = Join-Path $TestDrive 'unknown-sku-known'
        $null = & $script:uskSweep -BaselinePath $script:uskNone -CandidatePath $script:uskKnown -GridPath $script:uskGrid -Families 'Enterprise' -PstnData $false `
            -Shapes @('disabledPlain', 'disabledShared', 'nonGuestActive') -Stacks $script:uskStacks -OutputDirectory $script:uskKnownOut -BaselineLabel 'none' -CandidateLabel 'known' 6>&1
        $script:uskKnownRun = Get-Content (Join-Path $script:uskKnownOut 'run-candidate.json') -Raw | ConvertFrom-Json
        $script:uskUnderstoodOut = Join-Path $TestDrive 'unknown-sku-understood'
        $null = & $script:uskSweep -BaselinePath $script:uskNone -CandidatePath $script:uskUnderstood -GridPath $script:uskGrid -Families 'Enterprise' -PstnData $false `
            -Shapes @('disabledPlain', 'disabledShared', 'nonGuestActive') -Stacks $script:uskStacks -OutputDirectory $script:uskUnderstoodOut -BaselineLabel 'none' -CandidateLabel 'understood' 6>&1
        $script:uskUndRun = Get-Content (Join-Path $script:uskUnderstoodOut 'run-candidate.json') -Raw | ConvertFrom-Json
        function script:Get-UskSeat { param($Run, [string]$Shape, [string]$Stack) @($Run.seats | Where-Object { $_.seat -eq "Enterprise/pstn=False/$Shape/$Stack" })[0] }
    }
    It 'records which helper fed the flag: none, known, understood, and whichever the current tree carries' {
        $script:uskBase.grid.unknownSkuResolver | Should -Be 'none'
        $script:uskKnownRun.grid.unknownSkuResolver | Should -Be 'known'
        $script:uskUndRun.grid.unknownSkuResolver | Should -Be 'understood'
        $script:uskCand.grid.unknownSkuResolver | Should -Be $script:uskExpectedResolver
        $script:uskExpectedResolver | Should -Be 'tree' -Because 'the current tree exports Get-LoaUnknownSkus, which the worker must prefer over Test-SkuUnderstood'
    }
    It '010 does not read the flag: on every tree the unknown suite gets the paid cards, the shared mailbox one at Savings 0 and the plain one with the same text' {
        # 010 holds a licence with no price above zero that is not recognised free to be paid, so the
        # worker's flag changes nothing here. A thrown Evaluate is swallowed by the engine and would
        # silently drop the card (a tree whose surgery hid a helper 010 calls would read as a pass
        # of nothing), so each run must show no scenario error AND the card itself.
        $runs = [ordered]@{ none = $script:uskBase; known = $script:uskKnownRun; understood = $script:uskUndRun; current = $script:uskCand }
        $plainHash = @{}
        $trialHash = @{}
        foreach ($name in $runs.Keys) {
            $run = $runs[$name]
            [int]$run.scenarioErrors | Should -Be 0 -Because "no scenario threw on the $name tree"
            $shared = Get-UskSeat $run 'disabledShared' 'ZZ_TOTALLY_UNKNOWN_SUITE'
            (ConvertTo-StableDecimal $shared.annual) | Should -Be 0 -Because 'non-vacuity: the price, not the cost, has to decide this seat'
            @($shared.recs).Count | Should -Be 1 -Because "the $name tree"
            @($shared.recs)[0].tag | Should -BeExactly 'DISABLED_SHARED_MAILBOX' -Because "the $name tree"
            @($shared.recs)[0].tier | Should -Be 1
            (ConvertTo-StableDecimal @($shared.recs)[0].savings) | Should -Be 0 -Because 'an unpriced-only account still books 0'
            # Audit finding 24: both plain seats hold a 1,500 MB mailbox and no license that is shown to give a
            # mailbox, so 155 adds its EUR 0 advisory beside 010's card (owner decision 5: whatever the account
            # state). The shared mailbox is exempt and its OneDrive is empty, so it keeps one card.
            $plain = Get-UskSeat $run 'disabledPlain' 'ZZ_TOTALLY_UNKNOWN_SUITE'
            @($plain.recs).Count | Should -Be 2 -Because "the $name tree"
            @(@($plain.recs) | Where-Object { $_.tag -ceq 'WORKLOAD_DATA_RISK' }).Count | Should -Be 1 -Because "the $name tree"
            $plainCard = @(@($plain.recs) | Where-Object { $_.tag -cne 'WORKLOAD_DATA_RISK' })
            $plainCard.Count | Should -Be 1 -Because "the $name tree"
            $plainCard[0].tag | Should -BeExactly 'DISABLED_ACCOUNT' -Because "the $name tree"
            (ConvertTo-StableDecimal $plainCard[0].savings) | Should -Be 0
            $plainHash[$name] = $plainCard[0].textHash
            $trial = Get-UskSeat $run 'disabledPlain' 'TEAMS_COMMERCIAL_TRIAL'
            @($trial.recs).Count | Should -Be 2 -Because "the $name tree"
            @(@($trial.recs) | Where-Object { $_.tag -ceq 'WORKLOAD_DATA_RISK' }).Count | Should -Be 1 -Because "the $name tree"
            $trialCard = @(@($trial.recs) | Where-Object { $_.tag -cne 'WORKLOAD_DATA_RISK' })
            $trialCard.Count | Should -Be 1 -Because "the $name tree"
            $trialCard[0].tag | Should -BeExactly 'DISABLED_ACCOUNT'
            $trialHash[$name] = $trialCard[0].textHash
        }
        $plainHash['known'] | Should -BeExactly $plainHash['none'] -Because 'the flag is the only difference between these trees, and 010 does not read it'
        $plainHash['understood'] | Should -BeExactly $plainHash['none']
        $plainHash['current'] | Should -BeExactly $plainHash['none']
        $trialHash['known'] | Should -BeExactly $trialHash['none']
        $trialHash['understood'] | Should -BeExactly $trialHash['none']
        $trialHash['current'] | Should -BeExactly $trialHash['none']
        $plainHash['none'] | Should -Not -Be $trialHash['none'] -Because 'CONTROL: the paid card is not the free-licence card 010 still gives a trial-named licence'
    }
    It 'feeds 070: a duplicate beside an unknown licence is put forward at Review, with the same money, on every tree that has a test' {
        $stack = 'SPE_E3+EMS+ZZ_TOTALLY_UNKNOWN_SUITE'
        $control = @((Get-UskSeat $script:uskBase 'nonGuestActive' $stack).recs | Where-Object { $_.tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') })
        $control.Count | Should -Be 1
        $control[0].tag | Should -BeExactly 'DUPLICATE' -Because 'CONTROL: with the flag at its class default the same pair is a plain duplicate'
        $control[0].confidence | Should -Be 'High'
        $control[0].flaggedSkus | Should -BeExactly 'EMS' -Because 'Microsoft 365 E3 carries Enterprise Mobility + Security: this is a real duplicate pair'
        foreach ($run in @($script:uskKnownRun, $script:uskUndRun, $script:uskCand)) {
            $fed = @((Get-UskSeat $run 'nonGuestActive' $stack).recs | Where-Object { $_.tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') })
            $fed.Count | Should -Be 1
            $fed[0].tag | Should -BeExactly 'DUPLICATE_REVIEW' -Because "the worker set the flag on the $($run.label) tree"
            $fed[0].confidence | Should -Be 'Review'
            (ConvertTo-StableDecimal $fed[0].savings) | Should -Be ((ConvertTo-StableDecimal $control[0].savings))
        }
    }
    It 'reads a named but unpriced licence as unknown only through the helpers that read data: the known tree keeps the plain duplicate' {
        # Test-SkuKnown (named OR priced) calls the Premium licence known; Test-SkuUnderstood (a
        # price, suite or capability row) and Get-LoaUnknownSkus (which wraps it) do not. So the same
        # seat is DUPLICATE on the known tree and DUPLICATE_REVIEW on a tree that exports either --
        # which also kills a worker that prefers Test-SkuKnown when it has the others.
        $stack = 'SPE_E3+EMS+DYN365_BUSCENTRAL_PREMIUM'
        $dupOf = { param($Run) @((Get-UskSeat $Run 'nonGuestActive' $stack).recs | Where-Object { $_.tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }) }
        $viaNone = @(& $dupOf $script:uskBase)
        $viaKnown = @(& $dupOf $script:uskKnownRun)
        $viaUnderstood = @(& $dupOf $script:uskUndRun)
        $viaCurrent = @(& $dupOf $script:uskCand)
        foreach ($set in @($viaNone, $viaKnown, $viaUnderstood, $viaCurrent)) { $set.Count | Should -Be 1 }
        $viaNone[0].tag | Should -BeExactly 'DUPLICATE'
        $viaKnown[0].tag | Should -BeExactly 'DUPLICATE' -Because 'named, so known'
        $viaUnderstood[0].tag | Should -BeExactly 'DUPLICATE_REVIEW' -Because 'a named-only paid licence is not understood'
        $expectTag = 'DUPLICATE'
        if ($script:uskExpectedResolver -in @('tree', 'understood')) { $expectTag = 'DUPLICATE_REVIEW' }
        $viaCurrent[0].tag | Should -BeExactly $expectTag -Because "the current tree's resolver is $($script:uskExpectedResolver)"
    }
    It 'a TRIAL is not an unknown licence: beside the duplicate pair it stays a plain DUPLICATE at High on the current tree, while a tree that feeds Test-SkuUnderstood alone hedges it' {
        # Owner ruling 2026-10-09: an unpriced trial counts as free. TEAMS_COMMERCIAL_TRIAL is not in
        # UnknownSkus on the current tree (Get-LoaUnknownSkus), so it does not set the flag that makes
        # 070 hedge; DYN365_BUSCENTRAL_PREMIUM, a paid licence the catalogue holds no data for, does
        # (the previous It). The 'understood' tree is the tree as it stood before the ruling: it reads
        # the trial as unknown and hedges -- which is what kills a worker that prefers Test-SkuUnderstood
        # when Get-LoaUnknownSkus exists. The 'known' and 'none' trees keep the plain duplicate (the
        # trial is named, so known).
        $trialStack = 'SPE_E3+EMS+TEAMS_COMMERCIAL_TRIAL'
        $dupOf = { param($Run, $Stack) @((Get-UskSeat $Run 'nonGuestActive' $Stack).recs | Where-Object { $_.tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }) }
        $control = @(& $dupOf $script:uskBase 'SPE_E3+EMS+ZZ_TOTALLY_UNKNOWN_SUITE')
        $control.Count | Should -Be 1 -Because 'non-vacuity: the same pair beside the unnamed suite on the none tree is the plain duplicate to compare money with'
        foreach ($case in @(@{ Run = $script:uskBase; Label = 'none'; Tag = 'DUPLICATE' }, @{ Run = $script:uskKnownRun; Label = 'known'; Tag = 'DUPLICATE' },
                            @{ Run = $script:uskUndRun; Label = 'understood'; Tag = 'DUPLICATE_REVIEW' }, @{ Run = $script:uskCand; Label = 'current'; Tag = 'DUPLICATE' })) {
            $dup = @(& $dupOf $case.Run $trialStack)
            $dup.Count | Should -Be 1 -Because "the $($case.Label) tree"
            $dup[0].tag | Should -BeExactly $case.Tag -Because "the $($case.Label) tree"
            $dup[0].flaggedSkus | Should -BeExactly 'EMS'
            (ConvertTo-StableDecimal $dup[0].savings) | Should -Be ((ConvertTo-StableDecimal $control[0].savings)) -Because "the hedge moves no money ($($case.Label) tree)"
        }
        (@(& $dupOf $script:uskCand $trialStack))[0].confidence | Should -Be 'High' -Because 'unhedged'
        (@(& $dupOf $script:uskUndRun $trialStack))[0].confidence | Should -Be 'Review'
        # CONTROL on the current tree: the paid Premium licence beside the same pair does hedge it
        (@(& $dupOf $script:uskCand 'SPE_E3+EMS+DYN365_BUSCENTRAL_PREMIUM'))[0].tag | Should -BeExactly 'DUPLICATE_REVIEW'
    }
    It 'gives the grid''s own unpriced-licence stack a real duplicate pair for 070 to put forward' {
        # Microsoft 365 E3 + Enterprise Mobility + Security + the Premium licence: whatever the
        # flag says of the Premium licence, 070 names Enterprise Mobility + Security redundant.
        $seat = Get-UskSeat $script:uskCand 'nonGuestActive' 'SPE_E3+EMS+DYN365_BUSCENTRAL_PREMIUM'
        $dup = @($seat.recs | Where-Object { $_.tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') })
        $dup.Count | Should -Be 1
        $dup[0].flaggedSkus | Should -BeExactly 'EMS'
        (ConvertTo-StableDecimal $dup[0].savings) | Should -BeGreaterThan 0
    }
    It 'a duplicate beside a PRICED Dynamics licence is a plain DUPLICATE at High with the same money; the unpriced Premium licence beside the same pair keeps the hedge (2026-10-12, tenant spend)' {
        # A Dynamics 365 app licence the owner has priced is a licence the catalogue UNDERSTANDS (Test-SkuUnderstood reads the price row), so
        # it leaves UnknownSkus and 070 stops hedging the pair. Nothing else moves: the duplicate EMS books the same money either way, and the
        # seat's cost (the assessable one) is the same, because the Dynamics price goes to the unassessed cost and never to AnnualCost.
        $hedged = 'SPE_E3+EMS+DYN365_BUSCENTRAL_PREMIUM'
        $dupOf = { param($Run, $Stack) @((Get-UskSeat $Run 'nonGuestActive' $Stack).recs | Where-Object { $_.tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }) }
        $control = @(& $dupOf $script:uskCand $hedged)
        $control.Count | Should -Be 1 -Because 'non-vacuity: the pair beside a paid licence the catalogue holds no data for'
        $control[0].tag | Should -BeExactly 'DUPLICATE_REVIEW' -Because 'CONTROL: an unpriced paid licence with no data still hedges the pair'
        $controlSeat = Get-UskSeat $script:uskCand 'nonGuestActive' $hedged
        foreach ($priced in @('SPE_E3+EMS+DYN365_ENTERPRISE_SALES', 'SPE_E3+EMS+DYN365_BUSCENTRAL_TEAM_MEMBER')) {
            $dup = @(& $dupOf $script:uskCand $priced)
            $dup.Count | Should -Be 1 -Because $priced
            $dup[0].tag | Should -BeExactly 'DUPLICATE' -Because "$priced holds a priced, understood Dynamics licence"
            $dup[0].confidence | Should -Be 'High'
            $dup[0].flaggedSkus | Should -BeExactly 'EMS'
            (ConvertTo-StableDecimal $dup[0].savings) | Should -Be ((ConvertTo-StableDecimal $control[0].savings)) -Because 'the hedge moves no money'
            (ConvertTo-StableDecimal (Get-UskSeat $script:uskCand 'nonGuestActive' $priced).annual) | Should -Be ((ConvertTo-StableDecimal $controlSeat.annual)) -Because 'the Dynamics price is not in the seat''s cost'
        }
    }
}

Describe 'SeatSweep.Grid.psd1 -- the 2026-10-12 tenant-spend stacks, and the licences that left the unpriced class' {
    BeforeAll {
        # Self-contained: Test-SkuKnown and the two predicates read Helpers' module-scope catalogue, so this Describe loads and initialises it itself.
        Import-Module (Join-Path $script:repoRoot 'modules\Helpers.psm1') -Force -DisableNameChecking
        $script:tsGrid = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $script:tsSku = Initialize-SkuData -ScriptRoot $script:repoRoot -WarningAction SilentlyContinue
        $script:tsKeys = @($script:tsGrid.Stacks | ForEach-Object { @($_) -join '+' })
    }
    It 'holds the seven tenant-spend stacks and the older Customer Insights base stack, each naming only catalogue part numbers' {
        # The last two (EMS and a Teams Rooms Pro room licence, each beside the priced Dynamics licence) gate the guest review's released
        # unknown-licence hedge; EMS alone is the twin the grid holds for the first of them. Neither suite stack above can reach that gate.
        foreach ($k in @('SPE_E3+DYN365_ENTERPRISE_SALES', 'SPE_E3+EMS+DYN365_ENTERPRISE_SALES', 'SPE_E3+SHAREPOINTSTORAGE',
                         'DYN365_ENTERPRISE_SALES', 'ENTERPRISEPACK+DYN365_ENTERPRISE_SALES', 'SPE_E3+DYN365_CUSTOMER_INSIGHTS_BASE',
                         'EMS+DYN365_ENTERPRISE_SALES', 'Microsoft_Teams_Rooms_Pro+DYN365_ENTERPRISE_SALES', 'EMS')) {
            $script:tsKeys | Should -Contain $k
        }
        foreach ($sku in @('DYN365_ENTERPRISE_SALES', 'SHAREPOINTSTORAGE', 'DYN365_CUSTOMER_INSIGHTS_BASE', 'EMS', 'SPE_E3', 'ENTERPRISEPACK', 'Microsoft_Teams_Rooms_Pro')) {
            Test-SkuKnown $sku | Should -BeTrue -Because "$sku must be a catalogue part number for its stack to sweep what it was added for"
        }
    }
    It 'each stack sweeps the class it was added for: a PRICED Dynamics app licence, a PRICED tenant-level part number, and a duplicate beside a priced Dynamics licence' {
        # The stacks stop sweeping their class the day the catalogue changes under them, so the facts they rest on are pinned.
        (ConvertTo-StableDecimal $script:tsSku.MonthlyPrices['DYN365_ENTERPRISE_SALES']) | Should -Be 91.00
        Test-SkuIsUnassessedApp -Sku 'DYN365_ENTERPRISE_SALES' -SkuData $script:tsSku | Should -BeTrue
        Test-SkuIsTenantLevel -Sku 'DYN365_ENTERPRISE_SALES' -SkuData $script:tsSku | Should -BeFalse
        Test-SkuUnderstood -Sku 'DYN365_ENTERPRISE_SALES' -SkuData $script:tsSku | Should -BeTrue -Because 'a priced Dynamics licence is understood, which is what releases 070''s hedge'
        (ConvertTo-StableDecimal $script:tsSku.MonthlyPrices['SHAREPOINTSTORAGE']) | Should -Be 0.18d
        Test-SkuIsTenantLevel -Sku 'SHAREPOINTSTORAGE' -SkuData $script:tsSku | Should -BeTrue
        (ConvertTo-StableDecimal $script:tsSku.MonthlyPrices['DYN365_CUSTOMER_INSIGHTS_BASE']) | Should -Be 1473.00
        Test-SkuIsTenantLevel -Sku 'DYN365_CUSTOMER_INSIGHTS_BASE' -SkuData $script:tsSku | Should -BeTrue
        Test-SkuIsUnassessedApp -Sku 'DYN365_CUSTOMER_INSIGHTS_BASE' -SkuData $script:tsSku | Should -BeFalse -Because 'the tenant-level test wins over the Dynamics pattern'
    }
    It 'Dynamics 365 Business Central Team Members is priced now, so the four stacks that held it as the named-but-unpriced licence hold Business Central Premium instead' {
        (ConvertTo-StableDecimal $script:tsSku.MonthlyPrices['DYN365_BUSCENTRAL_TEAM_MEMBER']) | Should -Be 6.90d
        $script:tsKeys | Should -Not -Contain 'DYN365_BUSCENTRAL_TEAM_MEMBER' -Because 'it left the unknown-licence class when it was priced'
        foreach ($k in @('DYN365_BUSCENTRAL_PREMIUM', 'SPE_E3+DYN365_BUSCENTRAL_PREMIUM', 'SPE_E3+EMS+DYN365_BUSCENTRAL_PREMIUM', 'EXCHANGEDESKLESS+DYN365_BUSCENTRAL_PREMIUM')) {
            $script:tsKeys | Should -Contain $k
        }
        # The replacement keeps the class the old licence was in: named, no price row, no bundle row, no capability profile.
        $script:tsSku.FriendlyNames.ContainsKey('DYN365_BUSCENTRAL_PREMIUM') | Should -BeTrue
        $script:tsSku.MonthlyPrices.ContainsKey('DYN365_BUSCENTRAL_PREMIUM') | Should -BeFalse
        $script:tsSku.SuiteIncludes.ContainsKey('DYN365_BUSCENTRAL_PREMIUM') | Should -BeFalse
        $script:tsSku.PlanCapabilities.ContainsKey('DYN365_BUSCENTRAL_PREMIUM') | Should -BeFalse
        Test-SkuUnderstood -Sku 'DYN365_BUSCENTRAL_PREMIUM' -SkuData $script:tsSku | Should -BeFalse
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the worker keeps a tenant-level price and a Dynamics 365 app price out of the seat''s cost where the swept tree has the cost split (2026-10-12)' {
    # The worker applies the swept tree's OWN Test-SkuIsTenantLevel / Test-SkuIsUnassessedApp, so a tree from before them sums
    # every price as that tree's Build-UserContext did. The baseline here is a copy of the current modules whose Helpers no
    # longer exports the two predicates ('none'); the current tree is 'tree'. Same catalogue on both sides, so the only thing
    # that differs is the split: on the baseline copy the tenant price lands in the seat's cost (18,152.04 for Microsoft 365 E3
    # beside the Customer Insights base licence -- the figure the #356 review measured), on the current tree it does not.
    # The copy stands for a tree from BEFORE the predicates, so its OutputWriter also gets the import guard that tree had: the
    # current guard names Test-SkuIsTenantLevel and, finding it missing, force-reloads Helpers inside OutputWriter -- which takes
    # Helpers out of the worker's own session (the next call, Initialize-SkuData, then does not exist). A real older tree is
    # self-consistent; only this synthetic copy is not.
    BeforeAll {
        $script:csSweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $root = Join-Path $TestDrive 'cost-split-none'
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        foreach ($sub in @('modules', 'scenarios')) { Copy-Item -Path (Join-Path $script:repoRoot $sub) -Destination (Join-Path $root $sub) -Recurse }
        New-Item -ItemType Directory -Path (Join-Path $root 'data') -Force | Out-Null
        foreach ($file in @('M365SkuData.json', 'M365SkuPricing.csv')) { Copy-Item -Path (Join-Path $script:repoRoot "data\$file") -Destination (Join-Path $root 'data') }
        $helpersPath = Join-Path $root 'modules\Helpers.psm1'
        $text = [System.IO.File]::ReadAllText($helpersPath)
        foreach ($fn in @('Test-SkuIsTenantLevel', 'Test-SkuIsUnassessedApp')) {
            $exportLine = "(?m)^[ \t]*'$([regex]::Escape($fn))',?[ \t]*\r?\n"
            [regex]::IsMatch($text, $exportLine) | Should -BeTrue -Because "Helpers exports $fn on its own line, which the copy removes"
            $text = [regex]::Replace($text, $exportLine, '')
        }
        [System.IO.File]::WriteAllText($helpersPath, $text, [System.Text.UTF8Encoding]::new($false))
        $writerPath = Join-Path $root 'modules\OutputWriter.psm1'
        $writerText = [System.IO.File]::ReadAllText($writerPath)
        $guardClause = ' -or -not (Get-Command Test-SkuIsTenantLevel -ErrorAction SilentlyContinue)'
        $writerText.Contains($guardClause) | Should -BeTrue -Because 'OutputWriter''s import guard names Test-SkuIsTenantLevel, which the copy takes back out'
        [System.IO.File]::WriteAllText($writerPath, $writerText.Replace($guardClause, ''), [System.Text.UTF8Encoding]::new($false))
        $script:csStacks = @('SPE_E3', 'SPE_E3+DYN365_ENTERPRISE_SALES', 'SPE_E3+SHAREPOINTSTORAGE', 'SPE_E3+DYN365_CUSTOMER_INSIGHTS_BASE', 'SPE_E3+DYN365_BUSCENTRAL_PREMIUM')
        $script:csOut = Join-Path $TestDrive 'cost-split-none-vs-current'
        $null = & $script:csSweep -BaselinePath $root -CandidatePath $script:repoRoot -Families 'Enterprise' -PstnData $false `
            -Shapes @('disabledPlain', 'nonGuestActive') -Stacks $script:csStacks -OutputDirectory $script:csOut -BaselineLabel 'none' -CandidateLabel 'current' 6>&1
        $script:csBase = Get-Content (Join-Path $script:csOut 'run-baseline.json') -Raw | ConvertFrom-Json
        $script:csCand = Get-Content (Join-Path $script:csOut 'run-candidate.json') -Raw | ConvertFrom-Json
        function script:Get-CsSeat { param($Run, [string]$Shape, [string]$Stack) @($Run.seats | Where-Object { $_.seat -eq "Enterprise/pstn=False/$Shape/$Stack" })[0] }
    }
    It 'records each held licence''s annual price on the seat (skuAnnual), every licence the stack holds, Dynamics and tenant-level ones included' {
        foreach ($stack in $script:csStacks) {
            $seat = Get-CsSeat -Run $script:csCand -Shape 'nonGuestActive' -Stack $stack
            $seat | Should -Not -BeNullOrEmpty -Because $stack
            $names = @($seat.skuAnnual.PSObject.Properties.Name)
            ($names -join '+') | Should -BeExactly $stack -Because 'one entry per held part number, in stack order'
        }
        $e3 = Get-CsSeat -Run $script:csCand -Shape 'nonGuestActive' -Stack 'SPE_E3'
        (ConvertTo-StableDecimal $e3.skuAnnual.SPE_E3) | Should -Be (ConvertTo-StableDecimal $e3.annual) -Because 'a one-licence seat costs that licence'
        $ins = Get-CsSeat -Run $script:csCand -Shape 'nonGuestActive' -Stack 'SPE_E3+DYN365_CUSTOMER_INSIGHTS_BASE'
        (ConvertTo-StableDecimal $ins.skuAnnual.DYN365_CUSTOMER_INSIGHTS_BASE) | Should -BeGreaterThan 0 -Because 'the ledger needs the price of a licence the seat cost leaves out'
    }

    It 'records which tree applied the split: the copy without the predicates none, the current tree tree' {
        $script:csBase.grid.costSplitResolver | Should -Be 'none'
        $script:csCand.grid.costSplitResolver | Should -Be 'tree'
        $script:csCand.grid.seats | Should -Be 10 -Because 'non-vacuity: two shapes over five stacks, every seat swept'
    }
    It 'on the current tree every seat costs the Microsoft 365 E3 figure: the Dynamics app price, the extra-storage price and the tenant plan price stay out of AnnualCost' {
        $e3 = (ConvertTo-StableDecimal (Get-CsSeat $script:csCand 'nonGuestActive' 'SPE_E3').annual)
        $e3 | Should -Be 476.04d -Because 'non-vacuity: the figure every stack must stay at'
        foreach ($stack in $script:csStacks) {
            (ConvertTo-StableDecimal (Get-CsSeat $script:csCand 'nonGuestActive' $stack).annual) | Should -Be $e3 -Because "stack $stack"
        }
    }
    It 'CONTROL: on the copy without the split the same prices land in the seat''s cost, the tenant plan''s as the 18,152.04 the #356 review measured' {
        $base = { param($Stack) (ConvertTo-StableDecimal (Get-CsSeat $script:csBase 'nonGuestActive' $Stack).annual) }
        (& $base 'SPE_E3') | Should -Be 476.04d
        (& $base 'SPE_E3+DYN365_ENTERPRISE_SALES') | Should -Be 1568.04d -Because '476.04 + 91.00 x 12'
        (& $base 'SPE_E3+SHAREPOINTSTORAGE') | Should -Be 478.2d -Because '476.04 + 0.18 x 12'
        (& $base 'SPE_E3+DYN365_CUSTOMER_INSIGHTS_BASE') | Should -Be 18152.04d -Because '476.04 + 1,473.00 x 12'
        (& $base 'SPE_E3+DYN365_BUSCENTRAL_PREMIUM') | Should -Be 476.04d -Because 'unpriced, so it adds nothing on either tree'
    }
    It 'the whole-account card books the E3 figure on the current tree and the inflated figure on the copy: 010 on a disabled account holding the tenant plan' {
        $cardOf = { param($Run) @((Get-CsSeat $Run 'disabledPlain' 'SPE_E3+DYN365_CUSTOMER_INSIGHTS_BASE').recs | Where-Object { $_.tag -eq 'DISABLED_ACCOUNT' }) }
        $cand = @(& $cardOf $script:csCand)
        $base = @(& $cardOf $script:csBase)
        $cand.Count | Should -Be 1
        $base.Count | Should -Be 1
        (ConvertTo-StableDecimal $cand[0].savings) | Should -Be 476.04d
        (ConvertTo-StableDecimal $base[0].savings) | Should -Be 18152.04d -Because 'what the card booked when the tenant plan was in the per-user cost'
    }
}

Describe 'Invoke-SeatSweep.ps1 -- on the current tree a Dynamics 365 licence or a tenant-level part number beside a suite moves no cost and no booked figure, except through the routes that claim the licence (the class rule of 2026-10-12)' {
    # The worker applies the cost split AND the scenarios exactly as the audit does, so a seat that holds such a licence must read, in every
    # figure the sweep records, like the same seat without it. The first sweep of the cost split found two scenarios that summed the price of
    # the licences a seat holds on their own (160's reclaim, 050's retained add-on cost): 12 seats booked more and 8 booked less than on
    # master. Swept same-tree-twice here, so the only thing that differs between two stacks is the licence.
    # THE EXCEPTION (the second owner decision of 2026-10-12): a whole-account removal that rests on sign-in evidence alone -- on these shapes 010's
    # disabled account, 030's never-signed-in account and 040's dormant account -- CLAIMS a Dynamics 365 app licence. On those shapes, beside such a
    # licence, the row and the claiming rec book exactly the licence's yearly price more, the claim stamp names the licence beside the stack, and
    # NOTHING ELSE moves; a tenant-level part number or the Customer Insights plan (tenant-level) is never claimed and moves nothing anywhere.
    BeforeAll {
        $script:twSweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $script:twShapes = @('nonGuestNoAct', 'exForwardInboundDlpClear', 'roomPlain', 'roomHold', 'gMbx', 'nonGuestDormant', 'nonGuestNever', 'disabledPlain',
                             'nonGuestSharedMbxBig', 'exLegacyHold')
        $script:twPairs = @(
            @{ With = 'SPE_E3+SHAREPOINTSTORAGE';                    Without = 'SPE_E3' }
            @{ With = 'SPE_E3+DYN365_ENTERPRISE_SALES';              Without = 'SPE_E3' }
            @{ With = 'ENTERPRISEPACK+DYN365_ENTERPRISE_SALES';      Without = 'ENTERPRISEPACK' }
            @{ With = 'SPE_E3+EMS+DYN365_ENTERPRISE_SALES';          Without = 'SPE_E3+EMS' }
            @{ With = 'SPE_E3+DYN365_CUSTOMER_INSIGHTS_BASE';        Without = 'SPE_E3' }
        )
        $stacks = @($script:twPairs | ForEach-Object { $_.With; $_.Without }) + @('DYN365_ENTERPRISE_SALES', 'SPE_E3+POWER_BI_PRO') | Select-Object -Unique
        $script:twOut = Join-Path $TestDrive 'twin-same-tree'
        $null = & $script:twSweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot -Families 'Enterprise' -PstnData $false `
            -Shapes $script:twShapes -Stacks $stacks -OutputDirectory $script:twOut -BaselineLabel 'left' -CandidateLabel 'right' 6>&1
        $script:twRun = Get-Content (Join-Path $script:twOut 'run-candidate.json') -Raw | ConvertFrom-Json
        function script:Get-TwSeat { param([string]$Shape, [string]$Stack) @($script:twRun.seats | Where-Object { $_.seat -eq "Enterprise/pstn=False/$Shape/$Stack" })[0] }
        # The shapes whose card CLAIMS a Dynamics 365 app licence, and the tag of that card.
        $script:twClaims = @{ nonGuestDormant = 'DORMANT'; nonGuestNever = 'NEVER_SIGNED_IN'; disabledPlain = 'DISABLED_ACCOUNT' }
        # Every money field of a seat, as strings: the row (cost, savings, compliance) and each rec's tag, tier, savings, confidence, priority,
        # claim stamp, hatch and compliance cost. Text is not money, and the clause is text. Money goes through [decimal] so a figure the JSON
        # holds as a double and one added to it read the same. -Claim adds a claim to the seat as the claiming card would: the row and that
        # card's figure gain Amount and its stamp gains Sku.
        function script:Get-TwMoney {
            param($Seat, $Claim = $null)
            $m = { param($v) ((ConvertTo-StableDecimal $v)).ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture) }
            $rowSav = (ConvertTo-StableDecimal $Seat.rowSav)
            if ($null -ne $Claim) { $rowSav += (ConvertTo-StableDecimal $Claim.Amount) }
            $recs = @($Seat.recs | ForEach-Object {
                $savings = (ConvertTo-StableDecimal $_.savings)
                $stamp = @($_.flaggedSkus -split ',' | Where-Object { $_ })
                if ($null -ne $Claim -and $_.tag -ceq $Claim.Tag) { $savings += (ConvertTo-StableDecimal $Claim.Amount); $stamp += $Claim.Sku }
                '{0}|{1}|{2}|{3}|{4}|{5}|{6}|{7}' -f $_.tag, $_.tier, (& $m $savings), $_.confidence, $_.priority, (($stamp | Sort-Object) -join ','), $_.hatch, (& $m $_.complianceCost)
            })
            return @("annual=$(& $m $Seat.annual)", "rowSav=$(& $m $rowSav)") + $recs
        }
    }
    It 'sweeps every pair on every shape (non-vacuity)' {
        $script:twRun.seats.Count | Should -Be ($script:twShapes.Count * 10) -Because "ten stacks: five pairs sharing three bases, the Dynamics licence alone and the Power BI Pro control"
        foreach ($pair in $script:twPairs) {
            foreach ($shape in $script:twShapes) {
                (Get-TwSeat $shape $pair.With) | Should -Not -BeNullOrEmpty -Because "$shape / $($pair.With)"
                (Get-TwSeat $shape $pair.Without) | Should -Not -BeNullOrEmpty -Because "$shape / $($pair.Without)"
            }
        }
    }
    It 'each stack beside its licence costs the same, books the same row and carries the same money on every rec as the stack without it -- except the claiming card, which books exactly the licence''s yearly price more' {
        $checked = 0
        $claimed = 0
        foreach ($pair in $script:twPairs) {
            foreach ($shape in $script:twShapes) {
                $withSeat = Get-TwSeat $shape $pair.With
                $withoutSeat = Get-TwSeat $shape $pair.Without
                $dynamics = (ConvertTo-StableDecimal $withSeat.unassessedClaimed)
                $claim = $null
                if ($script:twClaims.ContainsKey($shape) -and $pair.With -like '*DYN365_ENTERPRISE_SALES*') {
                    $dynamics | Should -Be 1092.00 -Because "non-vacuity: ${shape} : $($pair.With) records the claim"
                    $claim = @{ Tag = $script:twClaims[$shape]; Amount = 1092.00; Sku = 'DYN365_ENTERPRISE_SALES' }
                    $claimed++
                } else {
                    $dynamics | Should -Be 0 -Because "${shape}: $($pair.With) claims nothing here"
                }
                $with = Get-TwMoney $withSeat
                $without = Get-TwMoney $withoutSeat -Claim $claim
                ($with -join ' ;; ') | Should -BeExactly ($without -join ' ;; ') -Because "${shape}: $($pair.With) against $($pair.Without)$(if ($claim) { ' plus the claim' })"
                $checked++
            }
        }
        $checked | Should -Be 50
        $claimed | Should -Be 9 -Because 'three claiming shapes x the three pairs that hold a Dynamics app licence'
    }
    It 'the pairs book real money, so the equality is not between two zeros (050''s right-size, 135''s reclaim, 010''s removal)' {
        (ConvertTo-StableDecimal (Get-TwSeat 'nonGuestNoAct' 'SPE_E3').rowSav) | Should -Be 371.64d
        (ConvertTo-StableDecimal (Get-TwSeat 'nonGuestNoAct' 'SPE_E3+DYN365_ENTERPRISE_SALES').rowSav) | Should -Be 371.64d -Because '050 subtracted the 91.00 from a cost it was never in and booked 0 here (then 135 booked the whole licence)'
        (ConvertTo-StableDecimal (Get-TwSeat 'disabledPlain' 'SPE_E3').rowSav) | Should -Be 476.04d
        (ConvertTo-StableDecimal (Get-TwSeat 'disabledPlain' 'SPE_E3+DYN365_ENTERPRISE_SALES').rowSav) | Should -Be 1568.04d -Because '010 books the suite AND claims the licence of a disabled account: 476.04 + 91.00 x 12'
        (ConvertTo-StableDecimal (Get-TwSeat 'disabledPlain' 'SPE_E3+SHAREPOINTSTORAGE').rowSav) | Should -Be 476.04d -Because 'a tenant-level part number is never claimed'
        (ConvertTo-StableDecimal (Get-TwSeat 'disabledPlain' 'SPE_E3+DYN365_CUSTOMER_INSIGHTS_BASE').rowSav) | Should -Be 476.04d -Because 'the Customer Insights plan belongs to the tenant: counted in the spend, never claimed'
        @((Get-TwSeat 'exForwardInboundDlpClear' 'SPE_E3+DYN365_ENTERPRISE_SALES').recs | Where-Object { $_.tag -eq 'FORWARDING_MAILBOX' -and (ConvertTo-StableDecimal $_.savings) -gt 0 }).Count | Should -BeGreaterThan 0
    }
    It 'a Dynamics 365 licence ALONE costs nothing; it books nothing on a shape whose cards rest on activity, and books its own price where the account is dead on every channel' {
        foreach ($shape in $script:twShapes) {
            $seat = Get-TwSeat $shape 'DYN365_ENTERPRISE_SALES'
            (ConvertTo-StableDecimal $seat.annual) | Should -Be 0 -Because $shape
            if ($script:twClaims.ContainsKey($shape)) {
                (ConvertTo-StableDecimal $seat.rowSav) | Should -Be 1092.00 -Because "$shape : the account shows no sign-in, so its card claims the licence it holds"
                (ConvertTo-StableDecimal $seat.unassessedClaimed) | Should -Be 1092.00
            } else {
                (ConvertTo-StableDecimal $seat.rowSav) | Should -Be 0 -Because "$shape : the audit does not assess it, so no card that rests on activity books it"
                (ConvertTo-StableDecimal $seat.unassessedClaimed) | Should -Be 0
            }
        }
    }
    It 'CONTROL: an ordinary add-on beside the suite DOES change the cost on the same shapes, so the comparison can fail' {
        foreach ($shape in $script:twShapes) {
            (ConvertTo-StableDecimal (Get-TwSeat $shape 'SPE_E3+POWER_BI_PRO').annual) | Should -Not -Be ((ConvertTo-StableDecimal (Get-TwSeat $shape 'SPE_E3').annual)) -Because $shape
        }
    }
}

Describe 'Invoke-SeatSweep.ps1 -- a trait key the swept class does not declare is skipped and recorded, never fatal' {
    # The grid is written for the CURRENT [UserContext]; a baseline tree can predate a field
    # (the b2bInvited trait's IsB2BInvitedGuest against v0.9.220). The worker leaves such a
    # property at its class default and records the key under grid.unsupportedTraitKeys, the
    # orchestrator and the markdown name it. Exercised with a grid copy whose one extra trait
    # names a property NO class declares, swept same-tree-twice: both sides record it, the
    # sweep still runs to a PASS, and the key is printed in the report.
    BeforeAll {
        $script:sweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $src = Get-GridCopyText
        $anchor = "        gNoMbxCaMdo2       = @('guest', 'noMbx', 'ca', 'mdo', 'od5g')"
        $src.Contains($anchor) | Should -BeTrue -Because 'the grid copy is patched at a known shape line'
        $patched = $src.Replace($anchor, $anchor + "`r`n        zzUnknownProp      = @('guest', 'zzNotAProperty')")
        $patched = $patched.Replace("        b2bInvited     = @{ IsB2BInvitedGuest = `$true; ExternalUserState = 'Accepted' }",
                                    "        b2bInvited     = @{ IsB2BInvitedGuest = `$true; ExternalUserState = 'Accepted' }`r`n        zzNotAProperty = @{ ZzNoSuchUserContextProperty = `$true }")
        $patched.Contains('ZzNoSuchUserContextProperty') | Should -BeTrue -Because 'the trait copy was patched'
        $script:ukGrid = Join-Path $TestDrive 'grid-unknown-key.psd1'
        [System.IO.File]::WriteAllText($script:ukGrid, $patched, [System.Text.Encoding]::ASCII)
        $script:ukOut = Join-Path $TestDrive 'unknown-key'
        $script:uk = & $script:sweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot -GridPath $script:ukGrid `
            -Families 'Enterprise' -PstnData $false -Shapes @('zzUnknownProp', 'gMbx') -Stacks @('SPE_E3') `
            -OutputDirectory $script:ukOut -BaselineLabel 'left' -CandidateLabel 'right' -PassThru 6>&1
        $script:ukDiff = @($script:uk | Where-Object { $_ -isnot [string] -and $null -ne $_.PSObject.Properties['invariants'] })[0]
        $script:ukHost = @($script:uk | Where-Object { $_ -is [string] -or $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { [string]$_ }) -join "`n"
    }
    It 'runs to a PASS with both seats present on both sides' {
        $script:ukDiff | Should -Not -BeNullOrEmpty
        $script:ukDiff.invariants.verdict | Should -Be 'PASS'
        $script:ukDiff.seatsCompared | Should -Be 2
        $script:ukDiff.seatsDiffering | Should -Be 0
    }
    It 'records EXACTLY the skipped key under grid.unsupportedTraitKeys on both runs (the guest trait both shapes share records none -- the control)' {
        foreach ($side in @('baseline', 'candidate')) {
            $run = Get-Content (Join-Path $script:ukOut "run-$side.json") -Raw | ConvertFrom-Json
            @($run.grid.unsupportedTraitKeys) | Should -Be @('zzNotAProperty.ZzNoSuchUserContextProperty')
        }
    }
    It 'the unknown-key seat is the plain guest seat: the property was skipped, nothing else changed' {
        $run = Get-Content (Join-Path $script:ukOut 'run-candidate.json') -Raw | ConvertFrom-Json
        $plain = @($run.seats | Where-Object { $_.seat -eq 'Enterprise/pstn=False/gMbx/SPE_E3' })[0]
        $odd = @($run.seats | Where-Object { $_.seat -eq 'Enterprise/pstn=False/zzUnknownProp/SPE_E3' })[0]
        $plain | Should -Not -BeNullOrEmpty; $odd | Should -Not -BeNullOrEmpty
        $odd.rowSav | Should -Be $plain.rowSav
        $odd.allTags | Should -Be $plain.allTags
    }
    It 'names the skipped key in the markdown report and on the console' {
        $md = Get-Content (Join-Path $script:ukOut 'seat-sweep.md') -Raw
        $md | Should -Match "NOTE: the baseline tree's \[UserContext\] does not declare zzNotAProperty\.ZzNoSuchUserContextProperty"
        $md | Should -Match "NOTE: the candidate tree's \[UserContext\] does not declare zzNotAProperty\.ZzNoSuchUserContextProperty"
        $script:ukHost | Should -Match "NOTE: the baseline tree's \[UserContext\] does not declare zzNotAProperty\.ZzNoSuchUserContextProperty"
    }
}

# ============================================================================================
# END TO END. Each sweep spawns one child pwsh per tree (the class must come from THAT tree's
# Classes.psm1, and `using module` pins classes for a session, so two trees cannot share one
# process). The grid is the real default grid filtered down to a few shapes and stacks through
# the script's own subset parameters -- no second grid to drift from the first.
# ============================================================================================
Describe 'Invoke-SeatSweep.ps1 -- the same tree swept twice' {
    BeforeAll {
        $script:sweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $script:e2eShapes = @('gMbx', 'gMbxCa', 'nonGuestDormant', 'nonGuestNoAct')
        $script:e2eStacks = @('SPE_E3', 'ENTERPRISEPACK+WIN10_PRO_ENT_SUB')
        $script:e2eOut = Join-Path $TestDrive 'identity'
        $script:e2e = & $script:sweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot `
            -Families 'Enterprise' -PstnData $false -Shapes $script:e2eShapes -Stacks $script:e2eStacks `
            -OutputDirectory $script:e2eOut -BaselineLabel 'left' -CandidateLabel 'right' -PassThru -InformationVariable e2eInfo
        $script:e2eInfo = @($e2eInfo | ForEach-Object { "$_" })
        # The same subset with three workers per tree: 8 seats split 3 + 3 + 2, so an uneven last slice is covered.
        # The named priority is Normal, never Idle: a seat sweep running on the same machine (the CI sweep job, below normal on
        # nearly every processor) leaves idle-priority workers no processor, and the suite shard then runs into its time limit.
        $script:e2eSlicedOut = Join-Path $TestDrive 'identity-sliced'
        $script:e2eSliced = & $script:sweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot `
            -Families 'Enterprise' -PstnData $false -Shapes $script:e2eShapes -Stacks $script:e2eStacks `
            -OutputDirectory $script:e2eSlicedOut -BaselineLabel 'left' -CandidateLabel 'right' -WorkersPerTree 3 -WorkerPriority Normal -PassThru -InformationVariable e2eSlicedInfo
        $script:e2eSlicedInfo = @($e2eSlicedInfo | ForEach-Object { "$_" })
    }
    It 'starts every worker below normal priority by default, and at the priority -WorkerPriority names' {
        $default = @($script:e2eInfo | Where-Object { $_ -match 'worker started' })
        $default.Count | Should -Be 2 -Because 'one worker per tree'
        foreach ($l in $default) { $l | Should -Match 'priority BelowNormal\)' -Because 'a sweep keeps a processor busy per worker; below normal the machine stays usable' }
        $named = @($script:e2eSlicedInfo | Where-Object { $_ -match 'worker started' })
        $named.Count | Should -Be 6 -Because 'three workers per tree'
        foreach ($l in $named) { $l | Should -Match 'priority Normal\)' }
    }
    It 'with -WorkersPerTree 3, puts each tree back together seat for seat as the run one worker writes, in the grid''s order' {
        foreach ($side in @('baseline', 'candidate')) {
            $whole = Get-Content (Join-Path $script:e2eOut "run-$side.json") -Raw | ConvertFrom-Json
            $merged = Get-Content (Join-Path $script:e2eSlicedOut "run-$side.json") -Raw | ConvertFrom-Json
            ($merged.seats | ConvertTo-Json -Depth 8 -Compress) | Should -BeExactly ($whole.seats | ConvertTo-Json -Depth 8 -Compress) -Because "the $side seats, their order included, do not depend on the worker count"
            ($merged.scenarios | ConvertTo-Json -Depth 6 -Compress) | Should -BeExactly ($whole.scenarios | ConvertTo-Json -Depth 6 -Compress)
            ($merged.files | ConvertTo-Json -Compress) | Should -BeExactly ($whole.files | ConvertTo-Json -Compress)
            $merged.scenarioErrors | Should -Be $whole.scenarioErrors
            $merged.grid.seats | Should -Be 8
            $merged.grid.slices | Should -Be 3
            $merged.grid.tenantDataSeats | Should -Be $whole.grid.tenantDataSeats
            $merged.grid.disabledPlanSeats | Should -Be $whole.grid.disabledPlanSeats
        }
        $script:e2eSliced.seatsCompared | Should -Be 8
        $script:e2eSliced.invariants.verdict | Should -Be 'PASS'
    }
    It 'runs three workers per tree, each on its own share of the seats (3 + 3 + 2), and keeps their runs and logs apart' {
        $counts = foreach ($i in 1..3) {
            $slice = Get-Content (Join-Path $script:e2eSlicedOut "run-candidate-$i.json") -Raw | ConvertFrom-Json
            $slice.grid.slice.index | Should -Be ($i - 1)
            $slice.grid.slice.count | Should -Be 3
            @($slice.seats).Count
        }
        $counts | Should -Be @(3, 3, 2)
        foreach ($side in @('baseline', 'candidate')) { foreach ($i in 1..3) { Test-Path (Join-Path $script:e2eSlicedOut "worker-$side-$i.log") | Should -BeTrue } }
        @($script:e2eSliced.outputs.candidateLog).Count | Should -Be 3
        $script:e2eSliced.outputs.candidateRun | Should -Be (Join-Path $script:e2eSlicedOut 'run-candidate.json')
        $script:e2e.outputs.candidateLog | Should -BeOfType ([string]) -Because 'one worker per tree keeps the single log path of every earlier run'
    }
    It 'sweeps the filtered grid on both sides with the expected seat count' {
        $script:e2e.meta.baseline.seats | Should -Be 8
        $script:e2e.meta.candidate.seats | Should -Be 8
        $script:e2e.seatsCompared | Should -Be 8
        $script:e2e.meta.baseline.label | Should -Be 'left'
        $script:e2e.meta.candidate.label | Should -Be 'right'
    }
    It 'finds zero differences when the two trees are the same tree' {
        $script:e2e.seatsDiffering | Should -Be 0
        @($script:e2e.rows.higher).Count | Should -Be 0
        @($script:e2e.rows.lower).Count | Should -Be 0
        @($script:e2e.recs.added).Count | Should -Be 0
        @($script:e2e.recs.removed).Count | Should -Be 0
        @($script:e2e.recs.changed).Count | Should -Be 0
        @($script:e2e.cofire.newPairs).Count | Should -Be 0
        $script:e2e.touched.sharedCodeChanged | Should -BeFalse
        @($script:e2e.touched.scenarios.modified).Count | Should -Be 0
        @($script:e2e.touched.scenarios.added).Count | Should -Be 0
    }
    It 'reports the invariants identically on both sides and no scenario errors' {
        @($script:e2e.invariants.rowsAboveAnnualCost.baseline).Count | Should -Be @($script:e2e.invariants.rowsAboveAnnualCost.candidate).Count
        @($script:e2e.invariants.breakdownAboveAnnualCost.newOnCandidate).Count | Should -Be 0
        @($script:e2e.invariants.tier1GuestNotAnnualCost.newOnCandidate).Count | Should -Be 0
        @($script:e2e.invariants.changesOutsideTouched).Count | Should -Be 0
        $script:e2e.invariants.scenarioErrors.baseline | Should -Be 0
        $script:e2e.invariants.scenarioErrors.candidate | Should -Be 0
        $script:e2e.invariants.verdict | Should -Be 'PASS'
    }
    It 'actually ran the scenario set (non-vacuity of the worker)' {
        $run = Get-Content (Join-Path $script:e2eOut 'run-candidate.json') -Raw | ConvertFrom-Json
        @($run.seats).Count | Should -Be 8
        @($run.scenarios).Count | Should -BeGreaterThan 60 -Because 'the full scenario set was imported'
        $booked = @($run.seats | ForEach-Object { $_.recs } | Where-Object { $_.savings -gt 0 })
        $booked.Count | Should -BeGreaterThan 0 -Because 'a licensed guest with a mailbox and a dormant non-guest both book money'
        $guest = @($run.seats | Where-Object { $_.seat -eq 'Enterprise/pstn=False/gMbx/SPE_E3' })[0]
        $guest.annual | Should -BeGreaterThan 0
        $guest.recs.tag | Should -Contain 'GUEST_REVIEW'
        @($run.seats | Where-Object { $_.seat -eq 'Enterprise/pstn=False/nonGuestDormant/SPE_E3' })[0].recs.tag | Should -Contain 'DORMANT'
        $run.files.PSObject.Properties.Name | Should -Contain 'scenarios/125-GuestReview.ps1'
        $run.files.PSObject.Properties.Name | Should -Contain 'modules/Helpers.psm1'
        $run.files.PSObject.Properties.Name | Should -Contain 'M365SkuPricing.csv'
        $own = @($run.scenarios | Where-Object { $_.file -eq '110-ComplianceGaps.ps1' })[0]
        @($own.emits) | Should -Contain 'CA_COMPLIANCE' -Because 'sub-tags are attributed to their file by the emitted-tag scan'
    }
    It 'writes the JSON diff and the markdown summary' {
        $json = Join-Path $script:e2eOut 'seat-sweep.json'
        $md = Join-Path $script:e2eOut 'seat-sweep.md'
        Test-Path $json | Should -BeTrue
        Test-Path $md | Should -BeTrue
        (Get-Content $json -Raw | ConvertFrom-Json).invariants.verdict | Should -Be 'PASS'
        $text = Get-Content $md -Raw
        $text | Should -Match '# Seat sweep -- left vs right'
        $text | Should -Match 'Verdict: \*\*PASS\*\*'
        $text | Should -Match 'No row moved'
        $script:e2e.outputs.json | Should -Be $json
        $script:e2e.outputs.markdown | Should -Be $md
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the default grid reaches legacy-service and bundle ownership states' {
    BeforeAll {
        $script:legacySweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $script:legacyPositiveOut = Join-Path $TestDrive 'legacy-grid-positive'
        $script:legacyPositiveDiff = & $script:legacySweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot `
            -Families 'Business' -PstnData $false `
            -Shapes @('exMeasuredLegacy', 'exMeasuredHold') -Stacks 'EXCHANGESTANDARD+O365_BUSINESS' `
            -OutputDirectory $script:legacyPositiveOut -BaselineLabel 'left' -CandidateLabel 'right' -PassThru
        $script:legacyPositiveRun = Get-Content (Join-Path $script:legacyPositiveOut 'run-candidate.json') -Raw | ConvertFrom-Json

        $script:legacyMissingTargetTree = Join-Path $TestDrive 'legacy-missing-plan2'
        New-Item -ItemType Directory -Path $script:legacyMissingTargetTree -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'modules') -Destination (Join-Path $script:legacyMissingTargetTree 'modules') -Recurse
        Copy-Item -Path (Join-Path $script:repoRoot 'scenarios') -Destination (Join-Path $script:legacyMissingTargetTree 'scenarios') -Recurse
        New-Item -ItemType Directory -Path (Join-Path $script:legacyMissingTargetTree 'data') -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuData.json') -Destination (Join-Path $script:legacyMissingTargetTree 'data')
        $pricingLines=[System.IO.File]::ReadAllLines((Join-Path $script:repoRoot 'data\M365SkuPricing.csv'))
        $withoutPlan2=@($pricingLines|Where-Object { $_ -notmatch '^EXCHANGEENTERPRISE,' })
        if($withoutPlan2.Count -ne $pricingLines.Count-1){throw 'The missing-price fixture must remove exactly one EXCHANGEENTERPRISE row'}
        [System.IO.File]::WriteAllLines((Join-Path $script:legacyMissingTargetTree 'data\M365SkuPricing.csv'),$withoutPlan2,[System.Text.UTF8Encoding]::new($false))
        $script:legacyZeroOut = Join-Path $TestDrive 'legacy-grid-zero'
        $script:legacyZeroDiff = & $script:legacySweep -BaselinePath $script:legacyMissingTargetTree -CandidatePath $script:legacyMissingTargetTree `
            -Families 'Business' -PstnData $false -Shapes 'exLegacyHold' -Stacks 'EXCHANGESTANDARD+O365_BUSINESS' `
            -OutputDirectory $script:legacyZeroOut -BaselineLabel 'left-zero' -CandidateLabel 'right-zero' -PassThru
        $script:legacyZeroRun = Get-Content (Join-Path $script:legacyZeroOut 'run-candidate.json') -Raw | ConvertFrom-Json
    }
    It 'executes both stock-price controls and the missing-target seat without scenario errors' {
        $script:legacyPositiveDiff.seatsCompared | Should -Be 2
        $script:legacyZeroDiff.seatsCompared | Should -Be 1
        $script:legacyPositiveDiff.invariants.scenarioErrors.candidate | Should -Be 0
        $script:legacyZeroDiff.invariants.scenarioErrors.candidate | Should -Be 0
        $script:legacyPositiveDiff.invariants.verdict | Should -Be 'PASS'
        $script:legacyZeroDiff.invariants.verdict | Should -Be 'PASS'
    }
    It 'reaches a positive legacy claim that owns the Plan 1 plus Apps stack instead of the bundle assessment' {
        $seat=@($script:legacyPositiveRun.seats|Where-Object seat -eq 'Business/pstn=False/exMeasuredLegacy/EXCHANGESTANDARD+O365_BUSINESS')[0]
        $legacy=@($seat.recs|Where-Object tag -eq 'LEGACY_SERVICE')
        $legacy.Count|Should -Be 1; $legacy[0].savings|Should -BeGreaterThan 0
        @($seat.recs|Where-Object tag -eq 'BUNDLE_OPPORTUNITY').Count|Should -Be 0
    }
    It 'reaches a missing-Plan-2 zero legacy Review and a positive bundle assessment on the same eligible seat' {
        $seat=$script:legacyZeroRun.seats[0]
        $seat.seat|Should -Be 'Business/pstn=False/exLegacyHold/EXCHANGESTANDARD+O365_BUSINESS'
        $legacy=@($seat.recs|Where-Object tag -eq 'LEGACY_SERVICE')
        $legacy.Count|Should -Be 1; $legacy[0].savings|Should -Be 0; $legacy[0].confidence|Should -Be Review
        $bundle=@($seat.recs|Where-Object tag -eq 'BUNDLE_OPPORTUNITY')
        $bundle.Count|Should -Be 1; $bundle[0].savings|Should -BeGreaterThan 0
    }
    It 'keeps a non-legacy bundle control on the stock price list' {
        $bundleSeat=@($script:legacyPositiveRun.seats|Where-Object seat -eq 'Business/pstn=False/exMeasuredHold/EXCHANGESTANDARD+O365_BUSINESS')[0]
        @($bundleSeat.recs|Where-Object tag -eq 'LEGACY_SERVICE').Count|Should -Be 0
        $bundle=@($bundleSeat.recs|Where-Object tag -eq 'BUNDLE_OPPORTUNITY')
        $bundle.Count|Should -Be 1; $bundle[0].savings|Should -BeGreaterThan 0
    }
}

Describe 'Invoke-SeatSweep.ps1 -- every seat carries the swept tree''s own audit-log confirmation list, unless a trait names its own (2026-10-25)' {
    # The orchestrator threads the collector's confirmation list into every TenantContext ([string[]]@(Get-AuditLogConfirmedFamilies)). Until 2026-10-25 the
    # worker did not, so a seat whose trait named no list read every family as unconfirmed on BOTH trees and no sweep could show what confirming a family
    # changes. The worker now imports that one function from the swept tree's collector and gives every seat's tenant a copy; a trait's _Tenant that names
    # its own list (alFlowC, alZeroUnconfirmed) keeps it. Two trees: a copy of the current tree whose list is emptied, and the current tree (flow and copilot).
    BeforeAll {
        $script:cfSweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $script:cfEmpty = Join-Path $TestDrive 'confirm-empty'
        New-Item -ItemType Directory -Path $script:cfEmpty -Force | Out-Null
        foreach ($sub in @('modules', 'scenarios')) { Copy-Item -Path (Join-Path $script:repoRoot $sub) -Destination (Join-Path $script:cfEmpty $sub) -Recurse }
        New-Item -ItemType Directory -Path (Join-Path $script:cfEmpty 'data') -Force | Out-Null
        foreach ($file in @('M365SkuData.json', 'M365SkuPricing.csv')) { Copy-Item -Path (Join-Path $script:repoRoot "data\$file") -Destination (Join-Path $script:cfEmpty 'data') }
        $collectorPath = Join-Path $script:cfEmpty 'modules\AuditLogCollection.psm1'
        $collectorText = [System.IO.File]::ReadAllText($collectorPath)
        $shipped = "`$script:AuditLogConfirmedFamilies = [string[]]@('flow', 'copilot')"
        ([regex]::Matches($collectorText, [regex]::Escape($shipped))).Count | Should -Be 1 -Because 'the copy empties the shipped list at its one literal'
        [System.IO.File]::WriteAllText($collectorPath, $collectorText.Replace($shipped, "`$script:AuditLogConfirmedFamilies = [string[]]@()"), [System.Text.UTF8Encoding]::new($false))
        $script:cfOut = Join-Path $TestDrive 'confirm-empty-vs-current'
        $null = & $script:cfSweep -BaselinePath $script:cfEmpty -CandidatePath $script:repoRoot -GridPath (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -Families 'Enterprise' -PstnData $false `
            -Shapes @('nonGuestNoActAlFlow', 'nonGuestNoActAlFlowC', 'nonGuestNoActAlZeroUnconfirmed') -Stacks @('SPE_E3') -OutputDirectory $script:cfOut -BaselineLabel 'empty' -CandidateLabel 'current' 6>&1
        $script:cfBase = Get-Content (Join-Path $script:cfOut 'run-baseline.json') -Raw | ConvertFrom-Json
        $script:cfCand = Get-Content (Join-Path $script:cfOut 'run-candidate.json') -Raw | ConvertFrom-Json
        function script:Get-CfSeat { param($Run, [string]$Shape) @($Run.seats | Where-Object { $_.seat -eq "Enterprise/pstn=False/$Shape/SPE_E3" })[0] }
        function script:Get-CfTags { param($Seat) @($Seat.recs | ForEach-Object { [string]$_.tag }) }
    }
    It 'runs both trees without a scenario error, on the three seats' {
        foreach ($run in @($script:cfBase, $script:cfCand)) {
            [int]$run.scenarioErrors | Should -Be 0
            foreach ($shape in 'nonGuestNoActAlFlow', 'nonGuestNoActAlFlowC', 'nonGuestNoActAlZeroUnconfirmed') { Get-CfSeat $run $shape | Should -Not -BeNullOrEmpty -Because "non-vacuity: the $shape seat was swept" }
        }
    }
    It 'reads the real-state flow seat through each tree''s own list: NO_ACTIVITY where the list is empty, none where it confirms flow' {
        Get-CfTags (Get-CfSeat $script:cfBase 'nonGuestNoActAlFlow') | Should -Contain 'NO_ACTIVITY' -Because 'with no family confirmed the flow authoring changes nothing'
        Get-CfTags (Get-CfSeat $script:cfCand 'nonGuestNoActAlFlow') | Should -Not -Contain 'NO_ACTIVITY' -Because 'the current tree confirms flow, so the account the log shows authoring a flow is at work'
    }
    It 'keeps a trait''s own list on both trees: the confirmed twin and the unconfirmed zero are the same seat on each' {
        foreach ($shape in 'nonGuestNoActAlFlowC', 'nonGuestNoActAlZeroUnconfirmed') {
            $base = Get-CfSeat $script:cfBase $shape
            $cand = Get-CfSeat $script:cfCand $shape
            ($cand.recs | ConvertTo-Json -Depth 8 -Compress) | Should -BeExactly ($base.recs | ConvertTo-Json -Depth 8 -Compress) -Because "$shape names its own list"
        }
        Get-CfTags (Get-CfSeat $script:cfCand 'nonGuestNoActAlFlowC') | Should -Not -Contain 'NO_ACTIVITY' -Because 'CONTROL: the twin that names flow is read as at work'
        Get-CfTags (Get-CfSeat $script:cfCand 'nonGuestNoActAlZeroUnconfirmed') | Should -Contain 'NO_ACTIVITY' -Because 'CONTROL: the zero that names no family is not'
    }
}

Describe 'Invoke-SeatSweep.ps1 -- a trait''s tenant data reaches its own seat''s tenant and no other (2026-10-03)' {
    # A stand-in scenario writes what it read from its seat's tenant into its Category (the run
    # records that verbatim), then changes all of it: the trait's map, the row inside it, an array
    # inside the row, and the PSTN profile the PstnData axis adds. The shape with the trait sorts
    # first and has two stacks, so the seat after each probe seat -- the trait's own next seat, then
    # the first seat without the trait -- would read any change that was not confined to the seat
    # that made it. A shared map shows as keys=2, a shared row as hits=1 or first=changed.
    BeforeAll {
        $script:tpSweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $script:tpTree = Join-Path $TestDrive 'tenant-probe-tree'
        New-Item -ItemType Directory -Path $script:tpTree -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'modules') -Destination (Join-Path $script:tpTree 'modules') -Recurse
        Copy-Item -Path (Join-Path $script:repoRoot 'scenarios') -Destination (Join-Path $script:tpTree 'scenarios') -Recurse
        New-Item -ItemType Directory -Path (Join-Path $script:tpTree 'data') -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuData.json') -Destination (Join-Path $script:tpTree 'data')
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuPricing.csv') -Destination (Join-Path $script:tpTree 'data')
        $probe = @'
@{
    Tag        = 'ZZ_TENANT_PROBE'
    Category   = 'Sweep Probe'
    Tier       = 3
    Confidence = 'Review'
    Priority   = 999
    Evaluate   = {
        param($ctx, $priorResults, $tenant)
        $seen = [System.Collections.Generic.List[string]]::new()
        $has = $tenant.ContainsKey('ZzProbeMap')
        $seen.Add("has=$([int]$has)")
        if ($has) {
            $row = $tenant.ZzProbeMap[$ctx.UPN]
            $seen.Add("hits=$($row.Hits)"); $seen.Add("first=$(@($row.Seen)[0])"); $seen.Add("keys=$($tenant.ZzProbeMap.Count)")
            $row.Hits = [int]$row.Hits + 1
            $row.Seen[0] = 'changed'
            $tenant.ZzProbeMap['intruder@contoso.com'] = @{ Hits = 99 }
        }
        $seen.Add("token=$([int](@($tenant.AvailableData) -contains 'ZzProbeData'))")
        $pstnRow = $tenant.PstnCallProfile[$ctx.UPN]
        $seen.Add("pstn=$($pstnRow.Total)")
        $pstnRow.Total = [int]$pstnRow.Total + 1
        $seen.Add("cpc=$([int][bool]$ctx.HasCpcEnterprise)")
        $rec = [Recommendation]::new()
        $rec.Category = 'probe:' + ($seen -join ';')
        $rec.Text = 'Sweep probe: what this seat read from its tenant.'
        return $rec
    }
}
'@
        [System.IO.File]::WriteAllText((Join-Path $script:tpTree 'scenarios\999-ZzTenantProbe.ps1'), $probe, [System.Text.Encoding]::ASCII)
        $script:tpGridText = @'
@{
    Families = @('Enterprise')
    PstnData = @($true)
    Base = @{ UPN = 'testuser@contoso.com'; IsLicensed = $true; IsAccountEnabled = $true; SignInDataLoaded = $true
              LastSignIn = '2025-03-01'; DaysSinceSignIn = 10; CaPolicies = ''; RiskPolicies = ''; MdoPolicyCoverage = ''
              MailboxType = 'UserMailbox'; MailboxLocation = 'Cloud'; MailboxSizeMB = 1500
              HasExchangeEntitlement = $true; HasTeamsEntitlement = $true; ForwardingTarget = '' }
    Tenant = @{ AvailableData = @('SignInData', 'ActivityData'); ReportPeriod = 'D90'; InactiveSignInDays = 30
                MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0; UserDisabledPlansMap = @{}; ExoConnected = $true
                CaDataLoaded = $true; ManagedDevicesLoaded = $true; ComplianceData = @{}; BusinessFamilyConsumed = 0 }
    TenantWithPstn = @{ PstnCallProfile = @{ 'testuser@contoso.com' = @{ Domestic = 0; International = 0; Unknown = 0; Total = 0; Conference = 0; DirectRouting = 0 } }
                        PstnDataComplete = $true; PstnDirectRoutingLoaded = $true; PstnDirectRoutingComplete = $true; PstnWindowDays = 90 }
    Traits = @{
        active = @{ TeamsTotal = 80; EmailSend = 100; EmailReceive = 400; EmailTotal = 500; HasAnyActivity = $true; UsesDesktop = $true; UsesWeb = $true }
        probe  = @{ _Tenant = @{ ZzProbeMap = @{ 'testuser@contoso.com' = @{ Hits = 0; Seen = @('a') } } }; _TenantData = @('ZzProbeData') }
    }
    Shapes = @{ aProbe = @('active', 'probe'); bPlain = @('active') }
    Stacks = @( @('SPE_E3'), @('SPE_E3', 'CPC_E_2C_8GB_128GB') )
    RemovalTags = @('DORMANT')
}
'@
        $script:tpProbeLine = "        probe  = @{ _Tenant = @{ ZzProbeMap = @{ 'testuser@contoso.com' = @{ Hits = 0; Seen = @('a') } } }; _TenantData = @('ZzProbeData') }"
        $script:tpGridText.Contains($script:tpProbeLine) | Should -BeTrue -Because 'the refusal cases patch this line'
        $gridPath = Join-Path $TestDrive 'tenant-probe.psd1'
        [System.IO.File]::WriteAllText($gridPath, $script:tpGridText, [System.Text.Encoding]::ASCII)
        $script:tpOut = Join-Path $TestDrive 'tenant-probe-out'
        $script:tpDiff = & $script:tpSweep -BaselinePath $script:tpTree -CandidatePath $script:tpTree -GridPath $gridPath -OutputDirectory $script:tpOut -PassThru
        $script:tpRun = Get-Content (Join-Path $script:tpOut 'run-candidate.json') -Raw | ConvertFrom-Json
        function script:Get-TpProbe {
            param([string]$Shape, [string]$Stack)
            $seat = @($script:tpRun.seats | Where-Object { $_.seat -eq "Enterprise/pstn=True/$Shape/$Stack" })
            $seat.Count | Should -Be 1 -Because "seat $Shape/$Stack"
            $rec = @($seat[0].recs | Where-Object { $_.tag -eq 'ZZ_TENANT_PROBE' })
            $rec.Count | Should -Be 1 -Because "the probe ran on $Shape/$Stack"
            return [string]$rec[0].category
        }
    }
    It 'runs both trees to a PASS with every seat present, no scenario error, and the data applied to the trait''s two seats' {
        $script:tpDiff.invariants.verdict | Should -Be 'PASS'
        $script:tpDiff.seatsCompared | Should -Be 4
        $script:tpDiff.seatsDiffering | Should -Be 0
        foreach ($side in @('baseline', 'candidate')) {
            $run = Get-Content (Join-Path $script:tpOut "run-$side.json") -Raw | ConvertFrom-Json
            $run.scenarioErrors | Should -Be 0 -Because $side
            $run.grid.tenantDataSeats | Should -Be 2 -Because $side
        }
    }
    It 'puts the trait''s keys and token on each of its seats, every seat reading its own unchanged copy' {
        Get-TpProbe 'aProbe' 'SPE_E3' | Should -BeExactly 'probe:has=1;hits=0;first=a;keys=1;token=1;pstn=0;cpc=0'
        Get-TpProbe 'aProbe' 'SPE_E3+CPC_E_2C_8GB_128GB' | Should -BeExactly 'probe:has=1;hits=0;first=a;keys=1;token=1;pstn=0;cpc=1' -Because 'the seat before changed its map, its row, the array in the row and the PSTN profile'
    }
    It 'leaks nothing to the seats of a shape without the trait' {
        Get-TpProbe 'bPlain' 'SPE_E3' | Should -BeExactly 'probe:has=0;token=0;pstn=0;cpc=0'
        Get-TpProbe 'bPlain' 'SPE_E3+CPC_E_2C_8GB_128GB' | Should -BeExactly 'probe:has=0;token=0;pstn=0;cpc=1'
    }
    It 'derives HasCpcEnterprise from the held licences, as Build-UserContext does, on every shape' {
        foreach ($shape in @('aProbe', 'bPlain')) {
            Get-TpProbe $shape 'SPE_E3' | Should -Match ';cpc=0$' -Because "$shape holds no Cloud PC"
            Get-TpProbe $shape 'SPE_E3+CPC_E_2C_8GB_128GB' | Should -Match ';cpc=1$' -Because "$shape holds an Enterprise Cloud PC"
        }
    }
    It 'refuses a _Tenant key the worker builds itself and a _TenantData token an axis owns, naming the trait' {
        foreach ($case in @(
            @{ Name = 'available-data'; Line = "        probe  = @{ _Tenant = @{ AvailableData = @('ZzProbeData') } }"; Message = "Trait 'probe': _Tenant may not set 'AvailableData'" }
            @{ Name = 'pstn-key';       Line = "        probe  = @{ _Tenant = @{ PstnDataComplete = `$false } }";    Message = "Trait 'probe': _Tenant may not set 'PstnDataComplete'" }
            @{ Name = 'pstn-token';     Line = "        probe  = @{ _TenantData = @('PstnData') }";                   Message = "Trait 'probe': _TenantData may not add 'PstnData'" }
        )) {
            $badGrid = Join-Path $TestDrive "tenant-probe-$($case.Name).psd1"
            [System.IO.File]::WriteAllText($badGrid, $script:tpGridText.Replace($script:tpProbeLine, $case.Line), [System.Text.Encoding]::ASCII)
            $err = $null
            try {
                & $script:tpSweep -BaselinePath $script:tpTree -CandidatePath $script:tpTree -GridPath $badGrid -OutputDirectory (Join-Path $TestDrive "tenant-probe-$($case.Name)-out") | Out-Null
            } catch { $err = $_ }
            $err | Should -Not -BeNullOrEmpty -Because $case.Name
            # The worker's error log wraps the message at the console width ("     | ..." on the
            # next line); fold those continuations and any colour codes back out before matching.
            $text = ("$err" -replace "\x1b\[[0-9;]*[A-Za-z]", '' -replace '\r?\n\s*\|\s?', ' ' -replace '\s+', ' ')
            $text.Contains($case.Message) | Should -BeTrue -Because "$($case.Name): $text"
        }
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the default grid books Cloud PC usage and the Power BI activity log (2026-10-03)' {
    # The four tenant-data shapes and their twin over the four stacks that hold the licences the
    # data is about, plus Microsoft 365 E3 alone. Every figure is checked against the catalogue
    # price it books, so a price change does not read as a broken op.
    BeforeAll {
        Import-Module (Join-Path $script:repoRoot 'modules\Helpers.psm1') -Force -DisableNameChecking
        $null = Initialize-SkuData -ScriptRoot $script:repoRoot -WarningAction SilentlyContinue
        $script:tgAnnual = @{}
        foreach ($sku in @('CPC_E_2C_8GB_128GB', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER')) { $script:tgAnnual[$sku] = [math]::Round((ConvertTo-StableDecimal (Get-SkuMonthlyPrice $sku)) * 12, 2) }
        $script:tgOut = Join-Path $TestDrive 'tenant-data-grid'
        $script:tgDiff = & (Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1') -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot `
            -Families 'Enterprise' -PstnData $false `
            -Shapes @('nonGuestActive', 'nonGuestActiveCpcIdle', 'nonGuestActiveCpcLowUse', 'nonGuestActivePbiNoEvents', 'nonGuestActivePbiViewer') `
            -Stacks @('SPE_E3', 'SPE_E3+CPC_E_2C_8GB_128GB', 'SPE_E3+POWER_BI_PRO', 'SPE_E3+PBI_PREMIUM_PER_USER', 'SPE_E3+POWER_BI_PRO+PBI_PREMIUM_PER_USER') `
            -OutputDirectory $script:tgOut -PassThru
        $script:tgRun = Get-Content (Join-Path $script:tgOut 'run-candidate.json') -Raw | ConvertFrom-Json
        function script:Get-TgSeat { param([string]$Shape, [string]$Stack) @($script:tgRun.seats | Where-Object { $_.shape -eq $Shape -and $_.stack -eq $Stack })[0] }
        function script:Get-TgRecs { param([string]$Shape, [string]$Stack, [string]$Tag) @((Get-TgSeat $Shape $Stack).recs | Where-Object { $_.tag -eq $Tag }) }
    }
    It 'runs every seat without a scenario error and applies the data to the four shapes'' seats alone' {
        $script:tgDiff.invariants.verdict | Should -Be 'PASS'
        $script:tgDiff.seatsCompared | Should -Be 25
        $script:tgRun.scenarioErrors | Should -Be 0 -Because '176-178 call the Power BI collector''s helpers, which the worker imports from the swept tree'
        $script:tgRun.grid.tenantDataSeats | Should -Be 20
    }
    It 'books an idle Cloud PC whole and a low-use one at its step down, where the twin without usage data books neither' {
        $idle = Get-TgRecs 'nonGuestActiveCpcIdle' 'SPE_E3+CPC_E_2C_8GB_128GB' 'CPC_DORMANT'
        $idle.Count | Should -Be 1
        (ConvertTo-StableDecimal $idle[0].savings) | Should -Be $script:tgAnnual['CPC_E_2C_8GB_128GB']
        $low = Get-TgRecs 'nonGuestActiveCpcLowUse' 'SPE_E3+CPC_E_2C_8GB_128GB' 'CPC_LOW_USAGE'
        $low.Count | Should -Be 1
        (ConvertTo-StableDecimal $low[0].savings) | Should -BeGreaterThan 0
        (ConvertTo-StableDecimal $low[0].savings) | Should -BeLessThan $script:tgAnnual['CPC_E_2C_8GB_128GB'] -Because 'low but real use books the step down to the smallest Enterprise configuration, not the whole Cloud PC'
        foreach ($tag in @('CPC_DORMANT', 'CPC_LOW_USAGE')) { (Get-TgRecs 'nonGuestActive' 'SPE_E3+CPC_E_2C_8GB_128GB' $tag).Count | Should -Be 0 -Because "CONTROL: $tag" }
        (Get-TgRecs 'nonGuestActive' 'SPE_E3+CPC_E_2C_8GB_128GB' 'DATA_GAP').Count | Should -Be 1 -Because 'CONTROL: without usage data 150 says it could not assess the Cloud PC'
        (Get-TgRecs 'nonGuestActiveCpcIdle' 'SPE_E3+CPC_E_2C_8GB_128GB' 'CPC_PREREQUISITE').Count | Should -Be 0 -Because 'Microsoft 365 E3 carries every Cloud PC Enterprise prerequisite'
    }
    It 'books a Power BI licence with no events on a complete log, and both licences once where they are held together' {
        $pro = $script:tgAnnual['POWER_BI_PRO']; $ppu = $script:tgAnnual['PBI_PREMIUM_PER_USER']
        $shelf = Get-TgRecs 'nonGuestActivePbiNoEvents' 'SPE_E3+POWER_BI_PRO' 'PBI_SHELFWARE'
        $shelf.Count | Should -Be 1; (ConvertTo-StableDecimal $shelf[0].savings) | Should -Be $pro
        $ppuShelf = Get-TgRecs 'nonGuestActivePbiNoEvents' 'SPE_E3+PBI_PREMIUM_PER_USER' 'PBI_PPU_SHELFWARE'
        $ppuShelf.Count | Should -Be 1; (ConvertTo-StableDecimal $ppuShelf[0].savings) | Should -Be $ppu
        $both = Get-TgRecs 'nonGuestActivePbiNoEvents' 'SPE_E3+POWER_BI_PRO+PBI_PREMIUM_PER_USER' 'PBI_PPU_SHELFWARE'
        $both.Count | Should -Be 1; (ConvertTo-StableDecimal $both[0].savings) | Should -Be ($pro + $ppu)
        (Get-TgRecs 'nonGuestActivePbiNoEvents' 'SPE_E3+POWER_BI_PRO+PBI_PREMIUM_PER_USER' 'PBI_OVERLAP').Count | Should -Be 0 -Because '175 Path 3 stands down on a zero-event complete log, so 178 prices both licences once'
        (Get-TgRecs 'nonGuestActive' 'SPE_E3+POWER_BI_PRO+PBI_PREMIUM_PER_USER' 'PBI_OVERLAP').Count | Should -Be 1 -Because 'CONTROL: without the log 175 keeps the SKU overlap'
        foreach ($stack in @('SPE_E3+POWER_BI_PRO', 'SPE_E3+PBI_PREMIUM_PER_USER')) {
            foreach ($tag in @('PBI_SHELFWARE', 'PBI_PPU_SHELFWARE')) { (Get-TgRecs 'nonGuestActive' $stack $tag).Count | Should -Be 0 -Because "CONTROL: 176-178 need the log ($tag on $stack)" }
        }
    }
    It 'books a view-only account''s free move, its Premium Per User step down and the Pro overlap' {
        $pro = $script:tgAnnual['POWER_BI_PRO']; $ppu = $script:tgAnnual['PBI_PREMIUM_PER_USER']
        $free = Get-TgRecs 'nonGuestActivePbiViewer' 'SPE_E3+POWER_BI_PRO' 'PBI_VIEWER_FREE'
        $free.Count | Should -Be 1; (ConvertTo-StableDecimal $free[0].savings) | Should -Be $pro
        $free[0].confidence | Should -Be 'High' -Because 'every viewed model resolved to qualifying capacity over a complete inventory'
        $toPro = Get-TgRecs 'nonGuestActivePbiViewer' 'SPE_E3+PBI_PREMIUM_PER_USER' 'PBI_PPU_TO_PRO'
        $toPro.Count | Should -Be 1; (ConvertTo-StableDecimal $toPro[0].savings) | Should -Be ($ppu - $pro)
        $overlap = Get-TgRecs 'nonGuestActivePbiViewer' 'SPE_E3+POWER_BI_PRO+PBI_PREMIUM_PER_USER' 'PBI_OVERLAP'
        $overlap.Count | Should -Be 1; (ConvertTo-StableDecimal $overlap[0].savings) | Should -Be $pro
        $step = Get-TgRecs 'nonGuestActivePbiViewer' 'SPE_E3+POWER_BI_PRO+PBI_PREMIUM_PER_USER' 'PBI_PPU_TO_PRO'
        $step.Count | Should -Be 1; (ConvertTo-StableDecimal $step[0].savings) | Should -Be ($ppu - $pro)
        @($script:tgRun.seats | ForEach-Object { $_.recs } | Where-Object { $_.tag -eq 'PBI_UNLICENSED_CONSUMER' }).Count | Should -Be 0 -Because 'the viewed content is on qualifying capacity, so 177 has nothing to accuse'
    }
    It 'leaves every seat whose stack holds no licence the data is about exactly as its twin' {
        foreach ($case in @(
            @{ Shapes = @('nonGuestActiveCpcIdle', 'nonGuestActiveCpcLowUse'); Stacks = @('SPE_E3', 'SPE_E3+POWER_BI_PRO', 'SPE_E3+PBI_PREMIUM_PER_USER', 'SPE_E3+POWER_BI_PRO+PBI_PREMIUM_PER_USER') }
            @{ Shapes = @('nonGuestActivePbiNoEvents', 'nonGuestActivePbiViewer'); Stacks = @('SPE_E3', 'SPE_E3+CPC_E_2C_8GB_128GB') }
        )) {
            foreach ($shape in $case.Shapes) {
                foreach ($stack in $case.Stacks) {
                    $twin = Get-TgSeat 'nonGuestActive' $stack
                    $seat = Get-TgSeat $shape $stack
                    ($seat.recs | ConvertTo-Json -Depth 4 -Compress) | Should -BeExactly ($twin.recs | ConvertTo-Json -Depth 4 -Compress) -Because "$shape on $stack"
                    $seat.rowSav | Should -Be $twin.rowSav -Because "$shape on $stack"
                }
            }
        }
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the default grid puts a licensed guest with a Power BI activity log beside the Power BI cards (2026-10-09)' {
    # 176 books its Pro reclaim from the activity log and 125's guest review replaces a licensed guest's whole
    # stack, the standalone Power BI Pro included. No grid seat was a guest with a log, so no sweep saw the pair.
    # The guest shapes, their member twins and the author seats are swept over Microsoft 365 E3 alone and beside a
    # standalone Power BI Pro, on the current tree twice; every figure is read back from the catalogue price it
    # books, so a price change does not read as a broken op.
    BeforeAll {
        Import-Module (Join-Path $script:repoRoot 'modules\Helpers.psm1') -Force -DisableNameChecking
        $null = Initialize-SkuData -ScriptRoot $script:repoRoot -WarningAction SilentlyContinue
        $script:gsPro = [math]::Round((ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'POWER_BI_PRO')) * 12, 2)
        $script:gsOut = Join-Path $TestDrive 'guest-pbi-grid'
        $script:gsDiff = & (Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1') -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot `
            -Families 'Enterprise' -PstnData $false `
            -Shapes @('gActive', 'gActivePbiViewer', 'gActivePbiNoEvents', 'gActivePbiAuthor', 'gNoMbxPbiViewer', 'nonGuestActive', 'nonGuestActivePbiViewer', 'nonGuestActivePbiNoEvents', 'nonGuestActivePbiAuthor') `
            -Stacks @('SPE_E3', 'SPE_E3+POWER_BI_PRO') -OutputDirectory $script:gsOut -PassThru
        $script:gsRun = Get-Content (Join-Path $script:gsOut 'run-candidate.json') -Raw | ConvertFrom-Json
        function script:Get-GsSeat { param([string]$Shape, [string]$Stack) @($script:gsRun.seats | Where-Object { $_.shape -eq $Shape -and $_.stack -eq $Stack })[0] }
        function script:Get-GsRecs { param([string]$Shape, [string]$Stack, [string]$Tag) @((Get-GsSeat $Shape $Stack).recs | Where-Object { $_.tag -eq $Tag }) }
        function script:Get-GsPbiCards { param([string]$Shape, [string]$Stack) @((Get-GsSeat $Shape $Stack).recs | Where-Object { $_.tag -like 'PBI_*' }) }
    }
    It 'runs every seat without a scenario error and applies the log to the seven Power BI shapes'' seats alone' {
        $script:gsDiff.invariants.verdict | Should -Be 'PASS'
        $script:gsDiff.seatsCompared | Should -Be 18
        $script:gsRun.scenarioErrors | Should -Be 0 -Because '176-178 call the Power BI collector''s helpers, which the worker imports from the swept tree'
        $script:gsRun.grid.tenantDataSeats | Should -Be 14
    }
    It 'books the guest review once and no Power BI card beside it: <Shape>, <Arm>' -ForEach @(
        @{ Shape = 'gActivePbiViewer';   Arm = 'a view-only log, the increment arm';           Tier = 2 }
        @{ Shape = 'gActivePbiNoEvents'; Arm = 'no events, the increment arm';                 Tier = 2 }
        @{ Shape = 'gNoMbxPbiViewer';    Arm = 'a view-only log, the mailbox-less Tier-1 arm'; Tier = 1 }
    ) {
        $seat = Get-GsSeat $Shape 'SPE_E3+POWER_BI_PRO'
        $guestRecs = @(Get-GsRecs $Shape 'SPE_E3+POWER_BI_PRO' 'GUEST_REVIEW')
        $guestRecs.Count | Should -Be 1
        $guestRecs[0].tier | Should -Be $Tier
        (ConvertTo-StableDecimal $guestRecs[0].savings) | Should -BeGreaterThan 0
        (Get-GsPbiCards $Shape 'SPE_E3+POWER_BI_PRO').Count | Should -Be 0 -Because '176 stands down beside a booked guest review'
        [string]$seat.breakdown | Should -Not -BeLike '*PBI_*'
        if ($Tier -eq 1) { (ConvertTo-StableDecimal $guestRecs[0].savings) | Should -Be ((ConvertTo-StableDecimal $seat.annual)) -Because 'the whole-account arm books the account' }
        else { (ConvertTo-StableDecimal $seat.rowSav) | Should -Be ((ConvertTo-StableDecimal $guestRecs[0].savings)) -Because 'the row is the guest review''s own route, not that route plus the Pro' }
        (ConvertTo-StableDecimal $seat.rowSav) | Should -BeLessOrEqual ((ConvertTo-StableDecimal $seat.annual))
    }
    It 'CONTROL (the member twins): with no guest review the same logs book the Pro reclaim whole' {
        $viewer = @(Get-GsRecs 'nonGuestActivePbiViewer' 'SPE_E3+POWER_BI_PRO' 'PBI_VIEWER_FREE')
        $viewer.Count | Should -Be 1
        (ConvertTo-StableDecimal $viewer[0].savings) | Should -Be $script:gsPro
        $idle = @(Get-GsRecs 'nonGuestActivePbiNoEvents' 'SPE_E3+POWER_BI_PRO' 'PBI_SHELFWARE')
        $idle.Count | Should -Be 1
        (ConvertTo-StableDecimal $idle[0].savings) | Should -Be $script:gsPro
        foreach ($shape in @('nonGuestActivePbiViewer', 'nonGuestActivePbiNoEvents')) {
            (Get-GsRecs $shape 'SPE_E3+POWER_BI_PRO' 'GUEST_REVIEW').Count | Should -Be 0
            (ConvertTo-StableDecimal (Get-GsSeat $shape 'SPE_E3+POWER_BI_PRO').rowSav) | Should -Be $script:gsPro
        }
    }
    It 'CONTROL (an author): 176 gives an author no card, so the guest review is the whole row' {
        (Get-GsPbiCards 'gActivePbiAuthor' 'SPE_E3+POWER_BI_PRO').Count | Should -Be 0
        (Get-GsPbiCards 'nonGuestActivePbiAuthor' 'SPE_E3+POWER_BI_PRO').Count | Should -Be 0
        $guestRecs = @(Get-GsRecs 'gActivePbiAuthor' 'SPE_E3+POWER_BI_PRO' 'GUEST_REVIEW')
        $guestRecs.Count | Should -Be 1
        (ConvertTo-StableDecimal (Get-GsSeat 'gActivePbiAuthor' 'SPE_E3+POWER_BI_PRO').rowSav) | Should -Be ((ConvertTo-StableDecimal $guestRecs[0].savings))
    }
    It '177 is outside a guest: the member author with no Power BI licence is accused at the Pro price, the guest twin beside its guest review is not' {
        $member = @(Get-GsRecs 'nonGuestActivePbiAuthor' 'SPE_E3' 'PBI_UNLICENSED_CONSUMER')
        $member.Count | Should -Be 1
        $member[0].tier | Should -Be 3
        (ConvertTo-StableDecimal $member[0].complianceCost) | Should -Be $script:gsPro
        (Get-GsRecs 'gActivePbiAuthor' 'SPE_E3' 'GUEST_REVIEW' | Where-Object { (ConvertTo-StableDecimal $_.savings) -gt 0 }).Count | Should -Be 1 -Because 'non-vacuity: the guest seat carries a booked guest review'
        (Get-GsRecs 'gActivePbiAuthor' 'SPE_E3' 'PBI_UNLICENSED_CONSUMER').Count | Should -Be 0
        (ConvertTo-StableDecimal (Get-GsSeat 'gActivePbiAuthor' 'SPE_E3').rowComp) | Should -Be ([decimal]0)
    }
    It 'leaves every guest seat whose stack holds no Power BI licence exactly as its guest twin' {
        $twin = Get-GsSeat 'gActive' 'SPE_E3'
        foreach ($shape in @('gActivePbiViewer', 'gActivePbiNoEvents', 'gActivePbiAuthor')) {
            $seat = Get-GsSeat $shape 'SPE_E3'
            ($seat.recs | ConvertTo-Json -Depth 4 -Compress) | Should -BeExactly ($twin.recs | ConvertTo-Json -Depth 4 -Compress) -Because "$shape on SPE_E3"
            $seat.rowSav | Should -Be $twin.rowSav -Because "$shape on SPE_E3"
        }
    }
}

Describe 'Invoke-SeatSweep.ps1 -- a mutated tree is reported as exactly that' {
    BeforeAll {
        $script:sweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        # A minimal candidate tree: the modules, the scenarios and the two catalogue files --
        # everything the worker reads -- plus ONE added scenario that books twice the AnnualCost
        # at Tier 1 on every licensed seat, last in priority so no consumer can react to it.
        $script:mut = Join-Path $TestDrive 'mutant'
        New-Item -ItemType Directory -Path $script:mut -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'modules') -Destination (Join-Path $script:mut 'modules') -Recurse
        Copy-Item -Path (Join-Path $script:repoRoot 'scenarios') -Destination (Join-Path $script:mut 'scenarios') -Recurse
        New-Item -ItemType Directory -Path (Join-Path $script:mut 'data') -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuData.json') -Destination (Join-Path $script:mut 'data')
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuPricing.csv') -Destination (Join-Path $script:mut 'data')
        $mutant = @'
@{
    Tag        = 'SWEEP_MUTANT'
    Category   = 'Sweep Mutant'
    Tier       = 1
    Confidence = 'High'
    Priority   = 999
    Evaluate   = {
        param($ctx, $priorResults, $tenant)
        if (-not $ctx.IsLicensed) { return $null }
        $rec = [Recommendation]::new()
        $rec.Savings = [math]::Round([decimal]$ctx.AnnualCost * 2, 2)
        $rec.Text = 'Sweep mutant: books twice the annual cost.'
        return $rec
    }
}
'@
        [System.IO.File]::WriteAllText((Join-Path $script:mut 'scenarios\999-SweepMutant.ps1'), $mutant, [System.Text.Encoding]::ASCII)
        $script:mutShapes = @('gMbx', 'gMbxCa', 'nonGuestDormant', 'nonGuestNoAct')
        $script:mutStacks = @('SPE_E3', 'ENTERPRISEPACK+WIN10_PRO_ENT_SUB')
        $script:mutOut = Join-Path $TestDrive 'mutant-out'
        $script:mutDiff = & $script:sweep -BaselinePath $script:repoRoot -CandidatePath $script:mut `
            -Families 'Enterprise' -PstnData $false -Shapes $script:mutShapes -Stacks $script:mutStacks `
            -OutputDirectory $script:mutOut -BaselineLabel 'master' -CandidateLabel 'mutant' -PassThru
    }
    It 'names the added scenario file as the only touched file' {
        @($script:mutDiff.touched.scenarios.added) | Should -Be @('999-SweepMutant.ps1')
        @($script:mutDiff.touched.scenarios.modified).Count | Should -Be 0
        @($script:mutDiff.touched.scenarios.removed).Count | Should -Be 0
        $script:mutDiff.touched.sharedCodeChanged | Should -BeFalse
    }
    It 'reports the mutant rec as added on every seat, attributed to its file' {
        $t = @($script:mutDiff.recs.byTag | Where-Object { $_.tag -eq 'SWEEP_MUTANT' })[0]
        $t.added | Should -Be 8
        @($t.owners) | Should -Be @('999-SweepMutant.ps1')
        $t.touched | Should -BeTrue
        @($script:mutDiff.recs.removed).Count | Should -Be 0
    }
    It 'moves rows up where the baseline booked below the AnnualCost, and never down' {
        @($script:mutDiff.rows.higher).Count | Should -BeGreaterThan 0
        @($script:mutDiff.rows.lower).Count | Should -Be 0
        (ConvertTo-StableDecimal $script:mutDiff.rows.higherTotal) | Should -BeGreaterThan 0
        # the row builder caps a row at the AnnualCost, so a seat already booked at cost stays
        foreach ($h in @($script:mutDiff.rows.higher)) { (ConvertTo-StableDecimal $h.candidate) | Should -Be ((ConvertTo-StableDecimal $h.annual)) }
    }
    It 'flags the over-summed breakdown as new on every seat while the capped row stays within cost' {
        @($script:mutDiff.invariants.breakdownAboveAnnualCost.newOnCandidate).Count | Should -Be 8
        @($script:mutDiff.invariants.rowsAboveAnnualCost.candidate).Count | Should -Be 0
        ($script:mutDiff.invariants.reviewItems -join ' ') | Should -Match 'over-sums'
    }
    It 'lists every new co-fired pair in the matrix guard''s format' {
        $lines = @($script:mutDiff.cofire.newPairs)
        $lines.Count | Should -BeGreaterThan 0
        # The stack is not pinned: on SPE_E3 alone 125 books 0 behind 090's swap and is no claim;
        # on the E3 + Windows stack it books the Windows residual and is one.
        ($lines -join "`n") | Should -Match '(?m)^Enterprise/pstn=False/gMbx/[^:]+: GUEST_REVIEW -> SWEEP_MUTANT \(\d+\.\d\d beside \d+\.\d\d P999\)$'
        ($lines -join "`n") | Should -Match 'nonGuestDormant/SPE_E3: DORMANT -> SWEEP_MUTANT'
        @($script:mutDiff.cofire.newPairKeys | Where-Object { $_.key -eq 'GUEST_REVIEW -> SWEEP_MUTANT' })[0].count | Should -BeGreaterThan 0
    }
    It 'traces every change to the touched file, so the verdict is PASS with review items' {
        @($script:mutDiff.invariants.changesOutsideTouched).Count | Should -Be 0
        $script:mutDiff.invariants.scenarioErrors.candidate | Should -Be 0
        $script:mutDiff.invariants.verdict | Should -Be 'PASS'
        $md = Get-Content (Join-Path $script:mutOut 'seat-sweep.md') -Raw
        $md | Should -Match '999-SweepMutant\.ps1'
        $md | Should -Match '\| SWEEP_MUTANT \| 8 \|'
        $md | Should -Match 'GUEST_REVIEW -> SWEEP_MUTANT'
    }
}

Describe 'Invoke-SeatSweep.ps1 -- -BaselineRef exports the baseline from git' {
    It 'archives the ref under the output directory and sweeps it' {
        $sweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $out = Join-Path $TestDrive 'ref-out'
        $d = & $sweep -BaselineRef 'HEAD' -CandidatePath $script:repoRoot `
            -Families 'Enterprise' -PstnData $false -Shapes @('gMbx') -Stacks @('SPE_E3') `
            -OutputDirectory $out -PassThru
        $d.meta.baseline.label | Should -Be 'HEAD'
        $d.meta.baseline.root | Should -BeLike "$out*"
        Test-Path (Join-Path $d.meta.baseline.root 'scenarios\125-GuestReview.ps1') | Should -BeTrue
        $d.seatsCompared | Should -Be 1
        $d.invariants.scenarioErrors.baseline | Should -Be 0
    }
}

Describe 'Invoke-SeatSweep.ps1 -- no subset filter sweeps the whole grid it is given' {
    It 'runs a one-seat grid with no filter at all (the unfiltered path serialises empty lists)' {
        # A deliberately tiny grid of its own: this It tests the unfiltered code path, not the
        # fixture (the real grid's fixture is covered by the filtered sweeps above).
        $gridText = @'
@{
    Families = @('Enterprise')
    PstnData = @($false)
    Base = @{ UPN = 'testuser@contoso.com'; IsLicensed = $true; IsAccountEnabled = $true; SignInDataLoaded = $true
              LastSignIn = '2025-01-01'; DaysSinceSignIn = 200; CaPolicies = ''; RiskPolicies = ''; MdoPolicyCoverage = ''
              MailboxType = 'UserMailbox'; MailboxLocation = 'Cloud'; MailboxSizeMB = 1500
              HasExchangeEntitlement = $true; HasTeamsEntitlement = $true; ForwardingTarget = '' }
    Tenant = @{ AvailableData = @('SignInData', 'ActivityData'); ReportPeriod = 'D90'; InactiveSignInDays = 30
                MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0; UserDisabledPlansMap = @{}; ExoConnected = $true
                CaDataLoaded = $true; ManagedDevicesLoaded = $true; ComplianceData = @{}; BusinessFamilyConsumed = 0 }
    TenantWithPstn = @{ PstnCallProfile = @{ 'testuser@contoso.com' = @{ Total = 0 } }; PstnDataComplete = $true }
    Traits = @{ dormant = @{ IsDormant = $true } }
    Shapes = @{ dormantOnly = @('dormant') }
    Stacks = @( @('SPE_E3') )
    RemovalTags = @('DORMANT')
}
'@
        $gridPath = Join-Path $TestDrive 'one-seat.psd1'
        [System.IO.File]::WriteAllText($gridPath, $gridText, [System.Text.Encoding]::ASCII)
        $sweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $out = Join-Path $TestDrive 'unfiltered-out'
        $d = & $sweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot -GridPath $gridPath -OutputDirectory $out -PassThru
        $d.seatsCompared | Should -Be 1
        $d.seatsDiffering | Should -Be 0
        $run = Get-Content (Join-Path $out 'run-candidate.json') -Raw | ConvertFrom-Json
        $run.grid.filtered | Should -BeFalse
        $run.seats[0].seat | Should -Be 'Enterprise/pstn=False/dormantOnly/SPE_E3'
        $run.seats[0].recs.tag | Should -Contain 'DORMANT'
        $job = Get-Content (Join-Path $out 'job-candidate.json') -Raw | ConvertFrom-Json
        @($job.Families).Count | Should -Be 0 -Because 'an unset filter must serialise as an empty list, never as [null]'
    }
}

# ============================================================================================
# REVIEW ROUND 1 (normal + adversarial local passes on 847c4cc): every accepted finding has its
# test here, written before the fix and watched failing.
# ============================================================================================
Describe 'Compare-SeatSweepRuns -- the money tolerance is the pinned default, not a mutable convenience' {
    It 'treats a 0.004 EUR move as no move and a 0.006 EUR move as a move, with the DEFAULT tolerance' {
        # Adversarial finding: widening the default 400x survived every test. This It uses the
        # default (no -Tolerance) on both sides of the boundary so that mutant dies.
        $r1 = New-SwRec -Tag 'TEAMS_UNBUNDLING' -Savings 93.480 -Priority 90
        $r2 = New-SwRec -Tag 'TEAMS_UNBUNDLING' -Savings 93.484 -Priority 90
        $r3 = New-SwRec -Tag 'TEAMS_UNBUNDLING' -Savings 93.486 -Priority 90
        $touched = $script:swFiles.Clone(); $touched['scenarios/090-TeamsUnbundling.ps1'] = 'h090-new'
        $a = New-SwRun -Label 'base' -Seats @((New-SwSeat -RowSav 93.480 -Recs @($r1))) -Files $script:swFiles -Scenarios $script:swScenarios
        $near = New-SwRun -Label 'near' -Seats @((New-SwSeat -RowSav 93.484 -Recs @($r2))) -Files $touched -Scenarios $script:swScenarios
        $over = New-SwRun -Label 'over' -Seats @((New-SwSeat -RowSav 93.486 -Recs @($r3))) -Files $touched -Scenarios $script:swScenarios
        $dNear = Compare-SeatSweepRuns -Baseline $a -Candidate $near -RemovalTags $script:swRemoval
        $dOver = Compare-SeatSweepRuns -Baseline $a -Candidate $over -RemovalTags $script:swRemoval
        $dNear.meta.tolerance | Should -Be 0.005
        @($dNear.rows.higher).Count | Should -Be 0
        @($dNear.recs.changed).Count | Should -Be 0
        @($dOver.rows.higher).Count | Should -Be 1
        @($dOver.recs.changed).Count | Should -Be 1
        @($dOver.recs.changed[0].fields) | Should -Be @('savings')
    }
}

Describe 'Compare-SeatSweepRuns -- a change downstream of a touched scenario is a review item, an upstream one is a failure' {
    BeforeAll {
        # Adversarial finding: the engine hands priorResults forward by design, so a consumer
        # that nets against a touched producer changes without its own file changing. Only a
        # change that CANNOT be downstream of any touched scenario is "outside" the change.
        $files = $script:swFiles.Clone()
        $files['scenarios/010-Producer.ps1'] = 'hP'; $files['scenarios/050-Consumer.ps1'] = 'hC'; $files['scenarios/005-Early.ps1'] = 'hE'
        $touched = $files.Clone(); $touched['scenarios/010-Producer.ps1'] = 'hP-new'
        $scen = @(
            (New-SwScenario -File '005-Early.ps1' -Tag 'EARLY' -Priority 5),
            (New-SwScenario -File '010-Producer.ps1' -Tag 'PRODUCER' -Priority 10),
            (New-SwScenario -File '050-Consumer.ps1' -Tag 'CONSUMER' -Priority 50)
        )
        $p0 = New-SwRec -Tag 'PRODUCER' -Savings 0 -Priority 10
        $p1 = New-SwRec -Tag 'PRODUCER' -Savings 50 -Priority 10
        $c0 = New-SwRec -Tag 'CONSUMER' -Savings 100 -Priority 50
        $c1 = New-SwRec -Tag 'CONSUMER' -Savings 50 -Priority 50
        $e0 = New-SwRec -Tag 'EARLY' -Savings 10 -Priority 5
        $e1 = New-SwRec -Tag 'EARLY' -Savings 20 -Priority 5
        $script:base = New-SwRun -Label 'base' -Seats @((New-SwSeat -RowSav 100 -Recs @($e0, $p0, $c0))) -Files $files -Scenarios $scen
        $script:cascade = New-SwRun -Label 'cascade' -Seats @((New-SwSeat -RowSav 100 -Recs @($e0, $p1, $c1))) -Files $touched -Scenarios $scen
        $script:upstream = New-SwRun -Label 'upstream' -Seats @((New-SwSeat -RowSav 110 -Recs @($e1, $p1, $c0))) -Files $touched -Scenarios $scen
    }
    It 'PASSES with a review item naming the consumer as downstream of the touched producer' {
        $d = Compare-SeatSweepRuns -Baseline $script:base -Candidate $script:cascade -RemovalTags $script:swRemoval
        $d.invariants.verdict | Should -Be 'PASS'
        @($d.invariants.changesOutsideTouched).Count | Should -Be 0
        $down = @($d.invariants.changesDownstream)
        $down.Count | Should -Be 1
        $down[0].tag | Should -Be 'CONSUMER'
        @($down[0].downstreamOf) | Should -Be @('010-Producer.ps1')
        ($d.invariants.reviewItems -join ' ') | Should -Match 'downstream'
        ($d.invariants.reviewItems -join ' ') | Should -Match 'CONSUMER'
    }
    It 'FAILS on a change in a scenario that runs BEFORE every touched one (it cannot be a cascade)' {
        $d = Compare-SeatSweepRuns -Baseline $script:base -Candidate $script:upstream -RemovalTags $script:swRemoval
        $d.invariants.verdict | Should -Be 'FAIL'
        @($d.invariants.changesOutsideTouched | ForEach-Object { $_.tag }) | Should -Be @('EARLY')
        ($d.invariants.failures -join ' ') | Should -Match 'EARLY'
    }
    It 'renders the downstream list in the markdown' {
        $d = Compare-SeatSweepRuns -Baseline $script:base -Candidate $script:cascade -RemovalTags $script:swRemoval
        $md = Format-SeatSweepMarkdown -Diff $d
        $md | Should -Match 'downstream of a touched scenario'
        $md | Should -Match 'CONSUMER.*010-Producer\.ps1'
    }
}

Describe 'Compare-SeatSweepRuns -- the co-fire claim admission mirrors the guard (key present, value irrelevant)' {
    It 'admits a Savings-0 claim whose hatch key is present with an empty value' {
        $claim = [PSCustomObject]@{ tag = 'NO_ACTIVITY'; tier = 1; savings = 0; confidence = 'High'; priority = 50; flaggedSkus = ''; hatch = ''; hasHatch = $true; complianceCost = 0; category = 'Cat'; textHash = 'aaaaaaaaaaaa' }
        $money = New-SwRec -Tag 'SWEEP_MUTANT' -Tier 1 -Savings 50 -Priority 999
        $a = New-SwRun -Label 'base' -Seats @((New-SwSeat -Shape 'noact' -Recs @($claim))) -Files $script:swFiles -Scenarios $script:swScenarios
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat -Shape 'noact' -Recs @($claim, $money))) -Files $script:swFiles -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $a -Candidate $b
        @($d.cofire.newPairs) | Should -Contain 'Enterprise/pstn=True/noact/SPE_E3: NO_ACTIVITY -> SWEEP_MUTANT (0.00 beside 50.00 P999)'
        # CONTROL: the key absent and the value empty is no claim
        $noClaim = [PSCustomObject]@{ tag = 'NO_ACTIVITY'; tier = 1; savings = 0; confidence = 'High'; priority = 50; flaggedSkus = ''; hatch = ''; hasHatch = $false; complianceCost = 0; category = 'Cat'; textHash = 'aaaaaaaaaaaa' }
        $c = New-SwRun -Label 'cand2' -Seats @((New-SwSeat -Shape 'noact' -Recs @($noClaim, $money))) -Files $script:swFiles -Scenarios $script:swScenarios
        $d2 = Compare-Sw -Baseline $a -Candidate $c
        @($d2.cofire.newPairs).Count | Should -Be 0
    }
}

Describe 'Compare-SeatSweepRuns -- the fast paths and the two threads give the result of the plain comparison' {
    # The comparison skips the card pairing of a seat whose cards are the same on both sides (Get-SweepRunSignatures) and,
    # with -Parallel, runs each run's census, co-fire pairs and ledger on a thread of its own. Neither may change a byte of
    # the result: here every kind of difference the comparator reports, on two threads and on one.
    BeforeAll {
        $e3 = 476.04d
        $p = [ordered]@{ SPE_E3 = $e3; MCOEV = 96.00d }
        $seats = {
            param([bool]$Cand)
            $swap = New-SwRec -Tag 'TEAMS_PHONE_RIGHTSIZE' -Savings 74.40d -FlaggedSkus 'MCOEV'
            $suite = New-SwRec -Tag 'SUITE_INVERSION' -Savings 47.04d -FlaggedSkus 'MCOEV'
            $guest = New-SwRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings $e3 -Priority 125 -FlaggedSkus 'SPE_E3'
            $dorm = New-SwRec -Tag 'DORMANT' -Tier 1 -Savings $(if ($Cand) { 400d } else { $e3 }) -Priority 40
            $a = New-SwRec -Tag 'SHELFWARE' -Savings 10d -FlaggedSkus 'SPE_E3' -TextHash 'aaaaaaaaaaaa'
            $b = New-SwRec -Tag 'SHELFWARE' -Savings 10d -FlaggedSkus 'SPE_E3' -TextHash 'bbbbbbbbbbbb'
            @(
                (New-SwSeat -Shape 'same' -SkuAnnual $p -Recs @($swap))
                (New-SwSeat -Shape 'over' -Stack 'SPE_E3+MCOEV' -SkuAnnual $p -Recs $(if ($Cand) { @($swap, $suite) } else { @($swap) }))
                (New-SwSeat -Shape 'tier1' -SkuAnnual $p -Recs @($dorm))
                (New-SwSeat -Shape 'guest' -SkuAnnual $p -Recs @($guest))
                # The same two cards in another order: the same cards, no change.
                (New-SwSeat -Shape 'order' -SkuAnnual $p -Recs $(if ($Cand) { @($b, $a) } else { @($a, $b) }))
                # The row moves while the cards stay the same: the seat still differs.
                (New-SwSeat -Shape 'row' -RowSav $(if ($Cand) { 99d } else { 74.40d }) -SkuAnnual $p -Recs @($swap))
                # One field of one card changes (its text): a change, though every figure is equal.
                (New-SwSeat -Shape 'text' -SkuAnnual $p -Recs @($(if ($Cand) { New-SwRec -Tag 'SHELFWARE' -Savings 10d -FlaggedSkus 'SPE_E3' -TextHash 'cccccccccccc' } else { $a })))
            )
        }
        $script:fpBase = New-SwRun -Label 'base' -Seats (& $seats $false) -Files $script:swFiles -Scenarios $script:swScenarios
        $script:fpCand = New-SwRun -Label 'cand' -Seats (& $seats $true) -Files $script:swFiles -Scenarios $script:swScenarios
        $toJson = { param($diff) $diff.meta.comparedUtc = 'X'; $diff | ConvertTo-Json -Depth 12 }
        $script:fpNever = Compare-SeatSweepRuns -Baseline $script:fpBase -Candidate $script:fpCand -RemovalTags $script:swRemoval -Parallel Never
        $script:fpAlways = Compare-SeatSweepRuns -Baseline $script:fpBase -Candidate $script:fpCand -RemovalTags $script:swRemoval -Parallel Always
        $script:fpNeverJson = & $toJson $script:fpNever
        $script:fpAlwaysJson = & $toJson $script:fpAlways
    }
    It 'gives the same result, byte for byte, on two threads as on one' {
        $script:fpAlwaysJson | Should -BeExactly $script:fpNeverJson
        $script:fpNever.ledger.newOverClaims.Count | Should -Be 1 -Because 'non-vacuity: the run sides hold something to get wrong'
        @($script:fpNever.cofire.newPairs).Count + @($script:fpNever.invariants.tier1BelowAnnualCost.newOnCandidate).Count | Should -BeGreaterThan 0
    }
    It 'counts a seat whose row moved as differing although its cards are the same' {
        @($script:fpNever.rows.higher | Where-Object { $_.seat -like '*/row/*' }).Count | Should -Be 1
        $script:fpNever.seatsDiffering | Should -Be 4 -Because 'over, tier1, row and text differ; same, guest and order do not'
    }
    It 'finds no change in the same cards in another order, and a change in one card whose text alone moved' {
        @($script:fpNever.recs.changed + $script:fpNever.recs.added + $script:fpNever.recs.removed | Where-Object { $_.seat -like '*/order/*' }).Count | Should -Be 0
        $text = @($script:fpNever.recs.changed | Where-Object { $_.seat -like '*/text/*' })
        $text.Count | Should -Be 1
        @($text[0].fields) | Should -Be @('textHash')
    }
    It 'takes one thread below the size where two pay off, by default' {
        $auto = Compare-SeatSweepRuns -Baseline $script:fpBase -Candidate $script:fpCand -RemovalTags $script:swRemoval
        (& { param($diff) $diff.meta.comparedUtc = 'X'; $diff | ConvertTo-Json -Depth 12 } $auto) | Should -BeExactly $script:fpNeverJson
    }
    It 'refuses a -Parallel value it does not know' {
        { Compare-SeatSweepRuns -Baseline $script:fpBase -Candidate $script:fpCand -Parallel 'Sometimes' } | Should -Throw -ExpectedMessage '*Parallel*'
    }
    Context 'the seats of a run split into groups, each group on a thread of its own' {
        # With -Parallel the comparison divides each run's seats into -Groups groups and gives every group its own thread
        # (2027-01-01: the comparison was 16.7 of a sweep's 49 minutes, all of it per-seat work). The report may not change by
        # one character, so the fixture holds what a split gets wrong: sums whose result depends on the order of the additions,
        # lists whose order is not the order the seats come in, a seat id carried twice and a seat without an id.
        BeforeAll {
            $prices = [ordered]@{ SPE_E3 = 476.04d; MCOEV = 96.00d }
            # 29 significant digits: adding a few of these already rounds, so (a + b) + (c + d) is not ((a + b) + c) + d.
            $long = { param([int]$i) [decimal]::Parse(('{0}.63999999999999986357579471' -f (100 + $i)), [System.Globalization.CultureInfo]::InvariantCulture) }
            $seatsOf = {
                param([bool]$Cand)
                foreach ($i in 0..59) {
                    $amount = & $long $i
                    $recs = switch ($i % 6) {
                        0 { @((New-SwRec -Tag 'TEAMS_PHONE_RIGHTSIZE' -Savings $amount -FlaggedSkus 'MCOEV')) }
                        1 { @((New-SwRec -Tag 'SHELFWARE' -Savings 300d -FlaggedSkus 'SPE_E3'), (New-SwRec -Tag 'SUITE_INVERSION' -Savings $(if ($Cand) { 250d } else { 100d }) -FlaggedSkus 'SPE_E3')) }
                        2 {
                            if ($Cand -and $i -eq 32) { @((New-SwRec -Tag 'SHELFWARE' -Savings 10d -FlaggedSkus 'SPE_E3')) }
                            else { @((New-SwRec -Tag 'DORMANT' -Tier 1 -Savings $(if ($Cand) { 400d } else { 462d }) -Priority 40), (New-SwRec -Tag 'SHELFWARE' -Savings 10d -FlaggedSkus 'SPE_E3')) }
                        }
                        3 { @((New-SwRec -Tag 'SHELFWARE' -Savings $amount -FlaggedSkus 'NOT_HELD')) }
                        4 { @((New-SwRec -Tag 'SHELFWARE' -Savings $amount)) }
                        5 { if ($Cand) { @((New-SwRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings 462d -Priority 125 -FlaggedSkus 'SPE_E3'), (New-SwRec -Tag 'SHELFWARE' -Savings 10d -FlaggedSkus 'SPE_E3')) } else { @() } }
                    }
                    New-SwSeat -Shape ('s{0:00}' -f $i) -RowSav $(if ($Cand -and $i % 4 -eq 0) { $amount + 1 } else { $amount }) -RowComp $amount -SkuAnnual $prices -Recs @($recs)
                }
            }
            # The baseline carries the id of s32 twice: the first copy, far ahead of the second, books other amounts. Every reader
            # keeps the LAST seat of an id, except the co-fire pass and the ledger, which read every seat and keep an id's first pair.
            $twin = New-SwSeat -Shape 's32' -RowSav 1d -SkuAnnual $prices -Recs @((New-SwRec -Tag 'DORMANT' -Tier 1 -Savings 300d -Priority 40), (New-SwRec -Tag 'SHELFWARE' -Savings 20d -FlaggedSkus 'SPE_E3'))
            $noId = New-SwSeat -Shape 'noId' -SkuAnnual $prices -Recs @((New-SwRec -Tag 'SHELFWARE' -Savings 33d -FlaggedSkus 'SPE_E3'))
            $noId.seat = ''
            $baseSeats = @($twin) + @(& $seatsOf $false) + @($noId)
            # The candidate holds its seats in the opposite order: a group of one run is not the same seats as that group of the other.
            $candSeats = @(& $seatsOf $true); [array]::Reverse($candSeats)
            $script:grBase = New-SwRun -Label 'base' -Seats $baseSeats -Files $script:swFiles -Scenarios $script:swScenarios
            $script:grCand = New-SwRun -Label 'cand' -Seats $candSeats -Files $script:swFiles -Scenarios $script:swScenarios
            $script:grText = { param($diff) $diff.meta.comparedUtc = 'X'; (($diff | ConvertTo-Json -Depth 12), (Format-SeatSweepMarkdown -Diff $diff -MaxRows 40)) -join "`n=====`n" }
            $script:grNever = Compare-SeatSweepRuns -Baseline $script:grBase -Candidate $script:grCand -RemovalTags $script:swRemoval -Parallel Never
            $script:grNeverText = & $script:grText $script:grNever
            $script:grAmounts = @(0..59 | ForEach-Object { & $long $_ })
        }
        It 'gives the same report, byte for byte, with <Groups> group(s) a run' -ForEach @(
            @{ Groups = 1 }, @{ Groups = 2 }, @{ Groups = 3 }, @{ Groups = 7 }, @{ Groups = 64 }
        ) {
            $split = Compare-SeatSweepRuns -Baseline $script:grBase -Candidate $script:grCand -RemovalTags $script:swRemoval -Parallel Always -Groups $Groups
            (& $script:grText $split) | Should -BeExactly $script:grNeverText
        }
        It 'gives the same report with the number of groups it picks itself' {
            $split = Compare-SeatSweepRuns -Baseline $script:grBase -Candidate $script:grCand -RemovalTags $script:swRemoval -Parallel Always
            (& $script:grText $split) | Should -BeExactly $script:grNeverText
        }
        It 'holds sums that depend on the order of their additions, so adding up the groups'' own totals would show' {
            [decimal]$inOrder = 0; foreach ($a in $script:grAmounts) { $inOrder += $a }
            [decimal]$firstHalf = 0; foreach ($a in $script:grAmounts[0..29]) { $firstHalf += $a }
            [decimal]$secondHalf = 0; foreach ($a in $script:grAmounts[30..59]) { $secondHalf += $a }
            ($firstHalf + $secondHalf).ToString([System.Globalization.CultureInfo]::InvariantCulture) | Should -Not -BeExactly $inOrder.ToString([System.Globalization.CultureInfo]::InvariantCulture)
        }
        It 'holds every kind of entry a group returns, a seat id carried twice and a seat without an id' {
            $d = $script:grNever
            $d.seatsCompared | Should -Be 60
            @($d.rows.higher).Count | Should -Be 15
            @($d.recs.changed).Count | Should -BeGreaterThan 0
            @($d.recs.added).Count | Should -BeGreaterThan 0
            @($d.recs.removed).Count | Should -BeGreaterThan 0
            @($d.invariants.breakdownAboveAnnualCost.newOnCandidate).Count | Should -Be 20 -Because 'ten seats whose two cards on one license grew, and ten whose guest card gained a second card'
            @($d.invariants.tier1BelowAnnualCost.newOnCandidate).Count | Should -Be 9
            @($d.invariants.tier1BelowAnnualCost.baseline).Count | Should -Be 0 -Because 'the first seat of the id carried twice books a Tier 1 figure below the cost, and the census reads the last seat of an id'
            @($d.cofire.newPairs).Count | Should -Be 10
            @($d.cofire.removedPairs).Count | Should -Be 1
            @($d.cofire.removedPairs)[0] | Should -BeLike '*/s32/*(300.00 beside 20.00 *' -Because 'of an id carried twice the co-fire pass keeps the pair of the FIRST seat'
            @($d.ledger.newOverClaims).Count | Should -Be 10
            @($d.ledger.baseline.shared).Count | Should -Be 10
            @($d.ledger.baseline.unheld).Count | Should -Be 10
            $d.ledger.baseline.unattributed | Should -BeGreaterThan 0
            $d.ledger.baseline.exemptTier1Rows | Should -Be 11 -Because 'ten seats with a Tier 1 card and the first seat of the id carried twice'
            @($script:grBase.seats | Where-Object { $_.seat -eq '' }).Count | Should -Be 1
        }
        It 'stops on an error in one group, and hands back no report that looks whole' {
            # A figure that is no number: the thread of its group cannot read it. A thread's error does not end the caller by
            # itself, and a group that went on past it would return lists without that seat.
            $bad = New-SwRec -Tag 'SHELFWARE' -Savings 10d -FlaggedSkus 'SPE_E3'
            $bad.savings = 'not a number'
            $seats = @(0..5 | ForEach-Object { New-SwSeat -Shape "e$_" -SkuAnnual ([ordered]@{ SPE_E3 = 476.04d }) -Recs @($(if ($_ -eq 4) { $bad } else { New-SwRec -Tag 'SHELFWARE' -Savings 10d -FlaggedSkus 'SPE_E3' })) })
            $run = New-SwRun -Label 'bad' -Seats $seats -Files $script:swFiles -Scenarios $script:swScenarios
            # Both ways a caller can be set: where errors do not end the caller, the comparison counts the threads' errors and
            # stops itself; where they do (the suite runner's shards), the thread's own error ends it first. Either way it stops.
            { Compare-SeatSweepRuns -Baseline $script:grBase -Candidate $run -RemovalTags $script:swRemoval -Parallel Always -Groups 3 -ErrorAction Continue } | Should -Throw -ExpectedMessage '*threads returned*'
            { Compare-SeatSweepRuns -Baseline $script:grBase -Candidate $run -RemovalTags $script:swRemoval -Parallel Always -Groups 3 -ErrorAction Stop } | Should -Throw -ExpectedMessage '*not a number*'
            { Compare-SeatSweepRuns -Baseline $script:grBase -Candidate $run -RemovalTags $script:swRemoval -Parallel Never } | Should -Throw
        }
        It 'stops on an error in a group of the seat diffs too, which would otherwise count its seats as equal' {
            # The row's compliance figure is read by the seat diffs alone, after the groups of each run are done: a second place
            # where a thread can fail, with its own check.
            $seats = @(0..5 | ForEach-Object { New-SwSeat -Shape ('s{0:00}' -f $_) -SkuAnnual ([ordered]@{ SPE_E3 = 476.04d }) -Recs @((New-SwRec -Tag 'SHELFWARE' -Savings 10d -FlaggedSkus 'SPE_E3')) })
            $seats[4].rowComp = 'not a number'
            $run = New-SwRun -Label 'bad' -Seats $seats -Files $script:swFiles -Scenarios $script:swScenarios
            { Compare-SeatSweepRuns -Baseline $script:grBase -Candidate $run -RemovalTags $script:swRemoval -Parallel Always -Groups 3 -ErrorAction Continue } | Should -Throw -ExpectedMessage '*seat-diff result*'
            { Compare-SeatSweepRuns -Baseline $script:grBase -Candidate $run -RemovalTags $script:swRemoval -Parallel Always -Groups 3 -ErrorAction Stop } | Should -Throw -ExpectedMessage '*not a number*'
            { Compare-SeatSweepRuns -Baseline $script:grBase -Candidate $run -RemovalTags $script:swRemoval -Parallel Never } | Should -Throw
        }
        It 'gives the same report where a run holds no seat, and where the two runs share none' {
            $empty = New-SwRun -Label 'cand' -Seats @() -Files $script:swFiles -Scenarios $script:swScenarios
            $other = New-SwRun -Label 'cand' -Seats @((New-SwSeat -Shape 'elsewhere' -SkuAnnual ([ordered]@{ SPE_E3 = 476.04d }) -Recs @((New-SwRec -Tag 'SHELFWARE' -Savings 10d -FlaggedSkus 'SPE_E3')))) -Files $script:swFiles -Scenarios $script:swScenarios
            foreach ($candidate in $empty, $other) {
                $never = Compare-SeatSweepRuns -Baseline $script:grBase -Candidate $candidate -RemovalTags $script:swRemoval -Parallel Never
                $split = Compare-SeatSweepRuns -Baseline $script:grBase -Candidate $candidate -RemovalTags $script:swRemoval -Parallel Always -Groups 3
                (& $script:grText $split) | Should -BeExactly (& $script:grText $never)
                $never.seatsCompared | Should -Be 0
                @($never.seatsOnlyInBaseline).Count | Should -Be 60
            }
        }
        It 'refuses a number of groups below 0' {
            { Compare-SeatSweepRuns -Baseline $script:grBase -Candidate $script:grCand -Parallel Always -Groups -1 } | Should -Throw -ExpectedMessage '*Groups*'
        }
    }
}

Describe 'Compare-SeatSweepRuns -- two recs with one tag are matched by content, not by emission order' {
    It 'reports nothing when two identical-tag recs merely swap places' {
        $x = New-SwRec -Tag 'CA_COMPLIANCE' -Tier 3 -ComplianceCost 76.92 -Priority 110 -TextHash 'aaaaaaaaaaaa'
        $y = New-SwRec -Tag 'CA_COMPLIANCE' -Tier 3 -ComplianceCost 20.76 -Priority 110 -TextHash 'bbbbbbbbbbbb'
        $a = New-SwRun -Label 'base' -Seats @((New-SwSeat -Recs @($x, $y))) -Files $script:swFiles -Scenarios $script:swScenarios
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat -Recs @($y, $x))) -Files $script:swFiles -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $a -Candidate $b
        @($d.recs.changed).Count | Should -Be 0
        $d.seatsDiffering | Should -Be 0
    }
    It 'still reports a real change to one of the two' {
        $x = New-SwRec -Tag 'CA_COMPLIANCE' -Tier 3 -ComplianceCost 76.92 -Priority 110 -TextHash 'aaaaaaaaaaaa'
        $y = New-SwRec -Tag 'CA_COMPLIANCE' -Tier 3 -ComplianceCost 20.76 -Priority 110 -TextHash 'bbbbbbbbbbbb'
        $y2 = New-SwRec -Tag 'CA_COMPLIANCE' -Tier 3 -ComplianceCost 30.00 -Priority 110 -TextHash 'bbbbbbbbbbbb'
        $touched = $script:swFiles.Clone(); $touched['scenarios/110-ComplianceGaps.ps1'] = 'h110-new'
        $scen = @($script:swScenarios) + (New-SwScenario -File '110-ComplianceGaps.ps1' -Tag 'COMPLIANCE_GAP' -Priority 110 -Emits @('COMPLIANCE_GAP', 'CA_COMPLIANCE'))
        $a = New-SwRun -Label 'base' -Seats @((New-SwSeat -Recs @($x, $y))) -Files $script:swFiles -Scenarios $scen
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat -Recs @($y2, $x))) -Files $touched -Scenarios $scen
        $d = Compare-Sw -Baseline $a -Candidate $b
        @($d.recs.changed).Count | Should -Be 1
        @($d.recs.changed[0].fields) | Should -Be @('complianceCost')
    }
}

Describe 'Compare-SeatSweepRuns -- Tier-1 figures below the AnnualCost on other producers are a review census' {
    It 'lists a Tier-1 DORMANT below cost as new on the candidate without failing the sweep' {
        $full = New-SwRec -Tag 'DORMANT' -Tier 1 -Savings 400 -Priority 40 -FlaggedSkus 'SPE_E3'
        $part = New-SwRec -Tag 'DORMANT' -Tier 1 -Savings 300 -Priority 40 -FlaggedSkus 'SPE_E3'
        $touched = $script:swFiles.Clone(); $touched['scenarios/040-Dormant.ps1'] = 'h040-new'
        $scen = @($script:swScenarios) + (New-SwScenario -File '040-Dormant.ps1' -Tag 'DORMANT' -Priority 40)
        $a = New-SwRun -Label 'base' -Seats @((New-SwSeat -Annual 400 -RowSav 400 -Recs @($full))) -Files $script:swFiles -Scenarios $scen
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat -Annual 400 -RowSav 300 -Recs @($part))) -Files $touched -Scenarios $scen
        $d = Compare-Sw -Baseline $a -Candidate $b
        @($d.invariants.tier1BelowAnnualCost.candidate).Count | Should -Be 1
        $d.invariants.tier1BelowAnnualCost.candidate[0].tag | Should -Be 'DORMANT'
        @($d.invariants.tier1BelowAnnualCost.newOnCandidate).Count | Should -Be 1
        $d.invariants.verdict | Should -Be 'PASS' -Because 'a retained add-on legitimately leaves a Tier-1 figure below the cost; only GUEST_REVIEW carries the structural equality'
        ($d.invariants.reviewItems -join ' ') | Should -Match 'Tier-1'
        (Format-SeatSweepMarkdown -Diff $d) | Should -Match 'Tier-1 figures below AnnualCost'
    }
}

Describe 'Compare-SeatSweepRuns -- generatedUtc survives the ConvertFrom-Json DateTime round trip' {
    It 'renders the run timestamp as the ISO-8601 UTC instant, not a culture string' {
        $iso = '2026-09-05T08:43:33.4139277Z'
        $run = New-SwRun -Label 'b' -Seats @((New-SwSeat)) -Files $script:swFiles -Scenarios $script:swScenarios
        $roundTripped = (@{ generatedUtc = $iso } | ConvertTo-Json) | ConvertFrom-Json
        $run.generatedUtc = $roundTripped.generatedUtc
        $run.generatedUtc.GetType().Name | Should -Be 'DateTime' -Because 'ConvertFrom-Json re-types the ISO string; the fixture must carry that shape'
        $d = Compare-Sw -Baseline $run -Candidate $run
        $d.meta.baseline.generatedUtc | Should -Be $iso
    }
}

Describe 'Merge-SeatSweepSlices -- N slices of one tree become the run one worker writes' {
    BeforeAll {
        # Slice i of n holds grid positions i, i + n, ...; the seat ids name their grid position.
        function script:New-SwSlice {
            param([int]$Index, [int]$Count, [int]$GridSeats, [string[]]$TraitKeys = @(), [int]$TenantDataSeats = 0, [int]$Errors = 0,
                  [double]$Elapsed = 1, [string]$Generated = '2026-11-28T10:00:00.0000000Z', [string]$Label = 'tree', [object]$Files = $null)
            $seats = @(for ($k = $Index; $k -lt $GridSeats; $k += $Count) { [ordered]@{ seat = "s$k"; rowSav = [decimal]$k; recs = @() } })
            if ($null -eq $Files) { $Files = [ordered]@{ 'scenarios/010-A.ps1' = 'aa' } }
            return [ordered]@{
                schema = 1; label = $Label; root = '/tree'; generatedUtc = $Generated; elapsedSeconds = $Elapsed; scenarioErrors = $Errors
                grid = [ordered]@{
                    path = 'grid.psd1'; families = @('Enterprise'); pstn = @($false); shapes = 7; stacks = 1; seats = $seats.Count; filtered = $true
                    unsupportedTraitKeys = $TraitKeys; disabledPlanResolver = 'tree'; disabledPlanSeats = 0; licenseOffMapResolver = 'tree'; licenseOffMapSeats = 0
                    effectiveSetResolver = 'tree'; unknownSkuResolver = 'tree'; costSplitResolver = 'tree'; licenseStateResolver = 'tree'; licenseStateSeats = 0
                    tenantDataSeats = $TenantDataSeats
                    slice = [ordered]@{ index = $Index; count = $Count; gridSeats = $GridSeats }
                }
                scenarios = @([ordered]@{ file = '010-A.ps1'; tag = 'A'; priority = 10; tier = 2; emits = @('A') })
                files = $Files
                seats = $seats
            }
        }
    }
    It 'interleaves the seats back into the grid''s order (7 seats in 3 slices: 3 + 2 + 2)' {
        $m = Merge-SeatSweepSlices -Runs @((New-SwSlice 0 3 7), (New-SwSlice 1 3 7), (New-SwSlice 2 3 7))
        @($m.seats | ForEach-Object { $_.seat }) | Should -Be @('s0', 's1', 's2', 's3', 's4', 's5', 's6')
        $m.grid.seats | Should -Be 7
        $m.grid.slices | Should -Be 3
        $m.grid.PSObject.Properties.Name | Should -Not -Contain 'slice' -Because 'the merged run is the whole tree, not a slice of it'
    }
    It 'sums the per-seat counters and the scenario errors, unites the trait keys, keeps the longest elapsed time and the latest stamp' {
        $m = Merge-SeatSweepSlices -Runs @(
            (New-SwSlice 0 2 5 -TraitKeys @('t.B') -TenantDataSeats 2 -Errors 1 -Elapsed 10 -Generated '2026-11-28T10:00:00.0000000Z'),
            (New-SwSlice 1 2 5 -TraitKeys @('t.A', 't.B') -TenantDataSeats 3 -Errors 2 -Elapsed 12 -Generated '2026-11-28T10:05:00.0000000Z'))
        $m.grid.tenantDataSeats | Should -Be 5
        $m.scenarioErrors | Should -Be 3
        @($m.grid.unsupportedTraitKeys) | Should -Be @('t.A', 't.B')
        $m.elapsedSeconds | Should -Be 12
        $m.generatedUtc | Should -Be '2026-11-28T10:05:00.0000000Z'
        $m.grid.disabledPlanResolver | Should -Be 'tree' -Because 'what the tree decides is carried over'
    }
    It 'keeps the latest stamp in its round-trip form after the JSON round trip, chosen by time across a year boundary (Codex, #431)' {
        # As Invoke-SeatSweep reads the slices: ConvertFrom-Json turns the stamps into [DateTime] values.
        $read = { param($run) $run | ConvertTo-Json -Depth 8 | ConvertFrom-Json }
        $m = Merge-SeatSweepSlices -Runs @(
            (& $read (New-SwSlice 0 2 4 -Generated '2026-12-31T23:59:00.1234567Z')),
            (& $read (New-SwSlice 1 2 4 -Generated '2027-01-01T00:01:00.7654321Z')))
        $m.generatedUtc | Should -BeExactly '2027-01-01T00:01:00.7654321Z' -Because 'a text order of the default DateTime string (12/31/2026 after 01/01/2027) would keep the older one, and lose the Z and the fraction'
    }
    It 'refuses slices that are not one tree in order: <Case>' -ForEach @(
        @{ Case = 'a slice out of place'; Make = { @((New-SwSlice 1 2 4), (New-SwSlice 0 2 4)) }; Pattern = 'is slice 2 of 2, expected slice 1' }
        @{ Case = 'a slice of another split'; Make = { @((New-SwSlice 0 2 4), (New-SwSlice 1 3 4)) }; Pattern = 'is slice 2 of 3' }
        @{ Case = 'another tree''s file hashes'; Make = { @((New-SwSlice 0 2 4), (New-SwSlice 1 2 4 -Files ([ordered]@{ 'scenarios/010-A.ps1' = 'bb' }))) }; Pattern = "differs from slice 1 in 'files'" }
        @{ Case = 'another label'; Make = { @((New-SwSlice 0 2 4), (New-SwSlice 1 2 4 -Label 'other')) }; Pattern = "differs from slice 1 in 'label'" }
        @{ Case = 'a grid of another size'; Make = { @((New-SwSlice 0 2 4), (New-SwSlice 1 2 6)) }; Pattern = 'grid of a different size' }
    ) {
        { Merge-SeatSweepSlices -Runs (& $Make) } | Should -Throw -ExpectedMessage "*$Pattern*"
    }
    It 'refuses a slice that holds more or fewer seats than its share' {
        $short = New-SwSlice 1 2 5
        $short.seats = @($short.seats[0])
        { Merge-SeatSweepSlices -Runs @((New-SwSlice 0 2 5), $short) } | Should -Throw -ExpectedMessage '*holds 1 seats, its share of 5 is 2*'
    }
}

Describe 'Get-SeatSweepGate -- what a pull request must fix, fix or explain, and explain' {
    BeforeAll {
        function script:New-SwGateDiff {
            param([string[]]$Failures = @(), [string[]]$Advisories = @(), [string[]]$Review = @(), [object[]]$NewOver = @(), [object[]]$NewUnheld = @(),
                  [object[]]$NewShared = @(), [int]$Higher = 0, [int]$Lower = 0)
            $verdict = if ($Failures.Count -gt 0) { 'FAIL' } else { 'PASS' }
            return @{
                invariants = @{ verdict = $verdict; failures = $Failures; advisories = $Advisories; reviewItems = $Review }
                ledger = @{ newOverClaims = $NewOver; newUnheld = $NewUnheld; newShared = $NewShared }
                rows = @{ higher = @(1..$Higher | Where-Object { $Higher -gt 0 }); lower = @(1..$Lower | Where-Object { $Lower -gt 0 }); higherTotal = 120.5d; lowerTotal = -40d }
            }
        }
        function script:New-SwGateItem { param([string]$Line) return @{ line = $Line; key = $Line } }
    }
    It 'passes a sweep that reports nothing, with no line of any kind' {
        $g = Get-SeatSweepGate -Diff (New-SwGateDiff)
        $g.failed | Should -BeFalse
        $g.verdict | Should -Be 'PASS'
        @($g.errors).Count + @($g.warnings).Count + @($g.notices).Count | Should -Be 0
    }
    It 'fails on <Case>, and names it in the error' -ForEach @(
        @{ Case = 'an invariant failure'; Make = { New-SwGateDiff -Failures @('2 candidate row(s) book more than the AnnualCost') }; Expect = 'Invariant failure: 2 candidate row(s) book more than the AnnualCost' }
        @{ Case = 'a new licence over-claim'; Make = { New-SwGateDiff -NewOver @((New-SwGateItem 'seat-a: X=60.00 + Y=50.00 on SKU books 110.00 against 100.00')) }; Expect = '  seat-a: X=60.00 + Y=50.00 on SKU books 110.00 against 100.00' }
        @{ Case = 'a new card naming a licence the seat does not hold'; Make = { New-SwGateDiff -NewUnheld @((New-SwGateItem 'seat-b: Z names VISIOCLIENT, which the seat does not hold')) }; Expect = '  seat-b: Z names VISIOCLIENT, which the seat does not hold' }
    ) {
        $g = Get-SeatSweepGate -Diff (& $Make)
        $g.failed | Should -BeTrue
        @($g.errors) | Should -Contain $Expect
    }
    It 'warns, and does not fail, on advisories, review items and new shared claims; notes rows moved without failing' {
        $g = Get-SeatSweepGate -Diff (New-SwGateDiff -Advisories @('shared code changed') -Review @('a rec moved downstream') -NewShared @((New-SwGateItem 'seat-c: A=10.00 + B=20.00 share SKU, 30.00 within 40.00')) -Higher 3 -Lower 1)
        $g.failed | Should -BeFalse
        @($g.errors).Count | Should -Be 0
        @($g.warnings) | Should -Contain 'Advisory: shared code changed'
        @($g.warnings) | Should -Contain 'Review: a rec moved downstream'
        @($g.warnings) | Should -Contain '  seat-c: A=10.00 + B=20.00 share SKU, 30.00 within 40.00'
        @($g.notices) | Should -Be @('Rows moved: 3 higher (+120.50), 1 lower (-40.00); explain them in the pull request')
    }
    It 'shows at most MaxItems lines of a list and says how many more the JSON holds' {
        $items = @(1..5 | ForEach-Object { New-SwGateItem "seat-$_ over" })
        $g = Get-SeatSweepGate -Diff (New-SwGateDiff -NewOver $items) -MaxItems 2
        @($g.errors) | Should -Be @('New licence over-claims: two or more booked cards claim more than the licence they name costs (5):', '  seat-1 over', '  seat-2 over', '  ... and 3 more (seat-sweep.json)')
    }
    It 'holds the comparator''s own diff to the ledger: the planted over-claim of a real comparison fails it' {
        $base = New-SwRun -Label 'b' -Seats @((New-SwSeat -Shape 'p' -Stack 'SPE_E3+MCOEV' -SkuAnnual ([ordered]@{ SPE_E3 = 476.04d; MCOEV = 96.00d }) -Recs @((New-SwRec -Tag 'TEAMS_PHONE_RIGHTSIZE' -Savings 74.40d -FlaggedSkus 'MCOEV')))) -Files $script:swFiles -Scenarios $script:swScenarios
        $cand = New-SwRun -Label 'c' -Seats @((New-SwSeat -Shape 'p' -Stack 'SPE_E3+MCOEV' -SkuAnnual ([ordered]@{ SPE_E3 = 476.04d; MCOEV = 96.00d }) -Recs @((New-SwRec -Tag 'TEAMS_PHONE_RIGHTSIZE' -Savings 74.40d -FlaggedSkus 'MCOEV'), (New-SwRec -Tag 'SUITE_INVERSION' -Savings 47.04d -FlaggedSkus 'MCOEV')))) -Files $script:swFiles -Scenarios $script:swScenarios
        $diff = Compare-Sw -Baseline $base -Candidate $cand
        @($diff.invariants.failures | Where-Object { $_ -like '*MCOEV*' -or $_ -like '*over-claim*' }).Count | Should -Be 0 -Because 'non-vacuity: the ledger is not in the verdict, so the over-claim below comes from the gate alone'
        $g = Get-SeatSweepGate -Diff $diff
        $g.failed | Should -BeTrue
        @($g.errors | Where-Object { $_ -like '*SUITE_INVERSION=47.04 + TEAMS_PHONE_RIGHTSIZE=74.40 on MCOEV books 121.44 against 96.00*' }).Count | Should -Be 1
    }
}

Describe 'Invoke-SeatSweepGate.ps1 -- the check a pull request sees' {
    BeforeAll {
        $script:gateScript = Join-Path $script:toolsDir 'Invoke-SeatSweepGate.ps1'
        function script:Invoke-SwGateScript {
            param([string]$Dir, [hashtable]$Env = @{})
            $saved = @{}
            foreach ($k in $Env.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $Env[$k]) }
            try { $out = @(& pwsh -NoProfile -NonInteractive -File $script:gateScript -ReportDirectory $Dir -Reproduce 'REPRO-CMD' 2>&1 | ForEach-Object { "$_" }); $code = $LASTEXITCODE }
            finally { foreach ($k in $Env.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) } }
            return [PSCustomObject]@{ Code = $code; Out = $out }
        }
        function script:Write-SwGateReport {
            param([string]$Dir, $Diff)
            New-Item -ItemType Directory -Path $Dir -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $Dir 'seat-sweep.json'), ($Diff | ConvertTo-Json -Depth 8), [System.Text.UTF8Encoding]::new($false))
        }
        $failing = @{ invariants = @{ verdict = 'PASS'; failures = @(); advisories = @(); reviewItems = @('downstream move') }
                      ledger = @{ newOverClaims = @(@{ line = 'seat-a: X=60.00 + Y=50.00 on SKU books 110.00 against 100.00' }); newUnheld = @(); newShared = @() }
                      rows = @{ higher = @(); lower = @() } }
        $script:gFailDir = Join-Path $TestDrive 'gate-fail'; Write-SwGateReport $script:gFailDir $failing
        $script:gSummary = Join-Path $TestDrive 'summary.md'
        $script:gFail = Invoke-SwGateScript -Dir $script:gFailDir -Env @{ GITHUB_ACTIONS = 'true'; GITHUB_STEP_SUMMARY = $script:gSummary }
    }
    It 'exits 1 on an error, prints it, and ends with what to do and how to reproduce' {
        $script:gFail.Code | Should -Be 1
        $script:gFail.Out | Should -Contain '  seat-a: X=60.00 + Y=50.00 on SKU books 110.00 against 100.00'
        ($script:gFail.Out -join "`n") | Should -Match 'Seat sweep gate FAILED\. Fix every ERROR above in this pull request'
        $script:gFail.Out[-1] | Should -BeExactly 'Reproduce locally: REPRO-CMD'
    }
    It 'writes one GitHub annotation per item under Actions, its lines joined with the escaped newline' {
        $ann = @($script:gFail.Out | Where-Object { $_ -like '::error title=Seat sweep::*' })
        $ann.Count | Should -Be 1 -Because 'the list head and its line are one item'
        $ann[0] | Should -BeLike '*costs (1):%0A  seat-a: X=60.00*'
        @($script:gFail.Out | Where-Object { $_ -like '::warning title=Seat sweep::Review: downstream move' }).Count | Should -Be 1
    }
    It 'appends the gate to the job summary' {
        $text = Get-Content -LiteralPath $script:gSummary -Raw
        $text | Should -Match '## Seat sweep gate'
        $text | Should -Match '\*\*FAILED\.\*\*'
        $text | Should -Match 'Reproduce: `REPRO-CMD`'
    }
    It 'exits 0 on a sweep with warnings only, and prints no annotation outside GitHub Actions' {
        $dir = Join-Path $TestDrive 'gate-pass'
        Write-SwGateReport $dir @{ invariants = @{ verdict = 'PASS'; failures = @(); advisories = @('shared code changed'); reviewItems = @() }; ledger = @{ newOverClaims = @(); newUnheld = @(); newShared = @() }; rows = @{ higher = @(); lower = @() } }
        $r = Invoke-SwGateScript -Dir $dir -Env @{ GITHUB_ACTIONS = ''; GITHUB_STEP_SUMMARY = '' }
        $r.Code | Should -Be 0
        $r.Out | Should -Contain 'WARNING: Advisory: shared code changed'
        @($r.Out | Where-Object { $_ -like '::*' }).Count | Should -Be 0
    }
    It 'exits 1 and says the sweep did not finish when there is no report' {
        $r = Invoke-SwGateScript -Dir (Join-Path $TestDrive 'no-report') -Env @{ GITHUB_ACTIONS = 'true' }
        $r.Code | Should -Be 1
        ($r.Out -join "`n") | Should -Match 'No seat-sweep\.json .*the sweep did not finish, so nothing was checked.*REPRO-CMD'
    }
}

Describe 'Invoke-SeatSweep.ps1 and the worker -- the slice settings are checked before any work' {
    It 'refuses -WorkersPerTree <Value> at parameter binding' -ForEach @(@{ Value = 0 }, @{ Value = 65 }) {
        { & (Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1') -BaselinePath $script:repoRoot -WorkersPerTree $Value -OutputDirectory (Join-Path $TestDrive 'never') } |
            Should -Throw -ExpectedMessage '*WorkersPerTree*'
    }
    It 'the worker refuses slice <Index> of <Count> before it imports anything' -ForEach @(@{ Index = 3; Count = 3 }, @{ Index = -1; Count = 2 }, @{ Index = 0; Count = 0 }) {
        $jobPath = Join-Path $TestDrive "bad-slice-$Index-$Count.json"
        $job = [ordered]@{ Root = (Join-Path $TestDrive 'no-tree'); GridPath = 'x'; OutPath = (Join-Path $TestDrive 'x.json'); Label = 'x'; ScannerPath = 'x'
            Families = @(); PstnData = @(); Shapes = @(); Stacks = @(); SliceIndex = $Index; SliceCount = $Count }
        [System.IO.File]::WriteAllText($jobPath, ($job | ConvertTo-Json), [System.Text.UTF8Encoding]::new($false))
        # In its own pwsh, as the orchestrator runs it: the worker sets $PSStyle.OutputRendering, which would leak into this session.
        $out = & pwsh -NoProfile -NonInteractive -File (Join-Path $script:toolsDir 'SeatSweep.Worker.ps1') -JobPath $jobPath 2>&1
        $LASTEXITCODE | Should -Not -Be 0
        ($out | Out-String) | Should -Match 'Invalid slice'
    }
}

Describe 'Invoke-SeatSweep.ps1 -- a failing worker never leaves its sibling running' {
    It 'kills the still-running candidate worker when the baseline worker fails first (parallel mode)' {
        # Normal-pass HIGH: the parallel path awaited the jobs in order with no finally, so a
        # baseline failure left the candidate's pwsh as an orphan. The baseline here has a
        # broken Classes.psm1 (its wrapper dies at parse, well before the candidate's ~3 s of
        # module imports), the candidate is the real tree on eight seats.
        $broken = Join-Path $TestDrive 'broken-baseline'
        New-Item -ItemType Directory -Path (Join-Path $broken 'modules') -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'scenarios') -Destination (Join-Path $broken 'scenarios') -Recurse
        foreach ($m in @('Helpers.psm1', 'ScenarioEngine.psm1', 'OutputWriter.psm1')) { Copy-Item (Join-Path $script:repoRoot "modules\$m") (Join-Path $broken "modules\$m") }
        [System.IO.File]::WriteAllText((Join-Path $broken 'modules\Classes.psm1'), "class Broken {`r`n", [System.Text.Encoding]::ASCII)
        New-Item -ItemType Directory -Path (Join-Path $broken 'data') -Force | Out-Null
        Copy-Item (Join-Path $script:repoRoot 'data\M365SkuData.json') (Join-Path $broken 'data')
        Copy-Item (Join-Path $script:repoRoot 'data\M365SkuPricing.csv') (Join-Path $broken 'data')
        $sweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $out = Join-Path $TestDrive 'orphan-out'
        $err = $null
        try {
            & $sweep -BaselinePath $broken -CandidatePath $script:repoRoot -Families 'Enterprise' -PstnData $false `
                -Shapes @('gMbx', 'gMbxCa', 'nonGuestDormant', 'nonGuestNoAct') -Stacks @('SPE_E3', 'ENTERPRISEPACK+WIN10_PRO_ENT_SUB') `
                -OutputDirectory $out -PassThru | Out-Null
        } catch { $err = $_ }
        $err | Should -Not -BeNullOrEmpty -Because 'the broken baseline must fail the sweep'
        "$err" | Should -Match 'worker failed'
        $pidFile = Join-Path $out 'worker-candidate.pid'
        Test-Path $pidFile | Should -BeTrue -Because 'the candidate worker was started before the baseline failure was noticed'
        $candidatePid = [int](Get-Content $pidFile -Raw).Trim()
        # Asserted at once, not by polling: with the fix the finally block kills and waits; without
        # it the candidate is still importing modules at this moment.
        (Get-Process -Id $candidatePid -ErrorAction SilentlyContinue) | Should -BeNullOrEmpty -Because 'the sibling must be killed when the sweep aborts'
        Test-Path (Join-Path $out 'run-candidate.json') | Should -BeFalse -Because 'a killed worker writes no run'
    }
}

Describe 'Invoke-SeatSweep.ps1 -- paths with an apostrophe and a space' {
    It 'sweeps from an output directory whose path contains an apostrophe and a space' {
        # The space is the Start-Process case: -ArgumentList does not quote an element that
        # contains one, so an unquoted wrapper path splits into two arguments.
        $sweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $out = Join-Path (Join-Path $TestDrive "o'brien co") 'out'
        $d = & $sweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot -Families 'Enterprise' -PstnData $false `
            -Shapes @('gMbx') -Stacks @('SPE_E3') -OutputDirectory $out -PassThru
        $d.seatsCompared | Should -Be 1
        (Get-Content (Join-Path $out 'wrapper-candidate.ps1') -Raw) | Should -Match "o''brien co" -Because 'the single-quoted literal must double the apostrophe'
    }
}

# ============================================================================================
# REVIEW ROUND 2 (CodeRabbit on c0e00d3): six accepted findings, each pinned here first.
# ============================================================================================
Describe 'Compare-SeatSweepRuns -- hatch admission: the key decides, the value does not, and a legacy run falls back to the value' {
    BeforeAll {
        $script:hMoney = New-SwRec -Tag 'SWEEP_MUTANT' -Tier 1 -Savings 50 -Priority 999
        $script:hBase = New-SwRun -Label 'base' -Seats @((New-SwSeat -Shape 'noact' -Recs @())) -Files $script:swFiles -Scenarios $script:swScenarios
        function script:Test-HatchPair {
            param($Claim)
            $cand = New-SwRun -Label 'cand' -Seats @((New-SwSeat -Shape 'noact' -Recs @($Claim, $script:hMoney))) -Files $script:swFiles -Scenarios $script:swScenarios
            $d = Compare-Sw -Baseline $script:hBase -Candidate $cand
            return (@($d.cofire.newPairs) -contains 'Enterprise/pstn=True/noact/SPE_E3: NO_ACTIVITY -> SWEEP_MUTANT (0.00 beside 50.00 P999)')
        }
    }
    It 'admits on hasHatch=$true whatever the value, refuses on hasHatch=$false whatever the value' {
        (Test-HatchPair (New-SwRec -Tag 'NO_ACTIVITY' -Tier 1 -Savings 0 -Priority 50 -Hatch '' -HasHatch $true)) | Should -BeTrue
        (Test-HatchPair (New-SwRec -Tag 'NO_ACTIVITY' -Tier 1 -Savings 0 -Priority 50 -Hatch '100' -HasHatch $true)) | Should -BeTrue
        (Test-HatchPair (New-SwRec -Tag 'NO_ACTIVITY' -Tier 1 -Savings 0 -Priority 50 -Hatch '100' -HasHatch $false)) | Should -BeFalse -Because 'the key flag wins over a stray value'
        (Test-HatchPair (New-SwRec -Tag 'NO_ACTIVITY' -Tier 1 -Savings 0 -Priority 50 -Hatch '' -HasHatch $false)) | Should -BeFalse
    }
    It 'on a legacy run (no hasHatch field) admits a non-empty value and refuses an empty one' {
        (Test-HatchPair (New-SwRec -Tag 'NO_ACTIVITY' -Tier 1 -Savings 0 -Priority 50 -Hatch '100')) | Should -BeTrue
        (Test-HatchPair (New-SwRec -Tag 'NO_ACTIVITY' -Tier 1 -Savings 0 -Priority 50 -Hatch '')) | Should -BeFalse -Because 'a mutant admitting every legacy rec must die here'
    }
    It 'diffs a hatch KEY that appears with an empty value as a changed rec (hasHatch is a diffed field)' {
        $before = New-SwRec -Tag 'NO_ACTIVITY' -Tier 1 -Savings 0 -Priority 50 -Hatch '' -HasHatch $false
        $after = New-SwRec -Tag 'NO_ACTIVITY' -Tier 1 -Savings 0 -Priority 50 -Hatch '' -HasHatch $true
        $touched = $script:swFiles.Clone(); $touched['scenarios/050-NoActivity.ps1'] = 'h050-new'
        $scen = @($script:swScenarios) + (New-SwScenario -File '050-NoActivity.ps1' -Tag 'NO_ACTIVITY' -Priority 50)
        $a = New-SwRun -Label 'base' -Seats @((New-SwSeat -Recs @($before))) -Files $script:swFiles -Scenarios $scen
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat -Recs @($after))) -Files $touched -Scenarios $scen
        $d = Compare-Sw -Baseline $a -Candidate $b
        @($d.recs.changed).Count | Should -Be 1
        @($d.recs.changed[0].fields) | Should -Be @('hasHatch')
    }
}

Describe 'Compare-SeatSweepRuns -- a Tier-1 figure zeroed without the hatch is the re-inflation class and FAILS' {
    # OutputWriter re-inflates a Tier-1 rec with Savings 0 to the full AnnualCost unless the
    # NoActRightsizeSave hatch is stamped (Build-UserRow, the MAX over the Tier-1 set). A change
    # that "just zeroes" a Tier-1 figure therefore leaves the row at the AnnualCost and slipped
    # past every other check. On both real runs the class is empty, so a new occurrence is a FAIL.
    BeforeAll {
        $touched = $script:swFiles.Clone(); $touched['scenarios/125-GuestReview.ps1'] = 'h125-new'
        $script:zBase = New-SwRun -Label 'base' -Seats @((New-SwSeat -RowSav 462 -Recs @((New-SwRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings 462 -Priority 125 -HasHatch $false)))) -Files $script:swFiles -Scenarios $script:swScenarios
        $script:zTouched = $touched
    }
    It 'FAILS when a candidate Tier-1 GUEST_REVIEW books 0 with no hatch (the row still reads the AnnualCost)' {
        $zero = New-SwRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings 0 -Priority 125 -HasHatch $false
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat -RowSav 462 -Recs @($zero))) -Files $script:zTouched -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $script:zBase -Candidate $b
        @($d.invariants.tier1ZeroNoHatch.candidate).Count | Should -Be 1
        $d.invariants.tier1ZeroNoHatch.candidate[0].tag | Should -Be 'GUEST_REVIEW'
        @($d.invariants.tier1ZeroNoHatch.newOnCandidate).Count | Should -Be 1
        $d.invariants.verdict | Should -Be 'FAIL'
        ($d.invariants.failures -join ' ') | Should -Match 'zero'
        (Format-SeatSweepMarkdown -Diff $d) | Should -Match 'Tier-1 figures at zero without the hatch'
    }
    It 'does not fire on a hatch-carrying zero (050''s documented right-size arm) nor on a Tier-2 zero' {
        $hatched = New-SwRec -Tag 'NO_ACTIVITY' -Tier 1 -Savings 0 -Priority 50 -Hatch '0' -HasHatch $true
        $tier2 = New-SwRec -Tag 'GUEST_REVIEW' -Tier 2 -Savings 0 -Priority 125 -HasHatch $false
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat -RowSav 0 -Recs @($hatched, $tier2))) -Files $script:zTouched -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $script:zBase -Candidate $b
        @($d.invariants.tier1ZeroNoHatch.candidate).Count | Should -Be 0
    }
    It 'does not fire on a pre-existing zero (present on the baseline too)' {
        $zero = New-SwRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings 0 -Priority 125 -HasHatch $false
        $a = New-SwRun -Label 'base' -Seats @((New-SwSeat -RowSav 462 -Recs @($zero))) -Files $script:swFiles -Scenarios $script:swScenarios
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat -RowSav 462 -Recs @($zero))) -Files $script:swFiles -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $a -Candidate $b
        @($d.invariants.tier1ZeroNoHatch.baseline).Count | Should -Be 1
        @($d.invariants.tier1ZeroNoHatch.newOnCandidate).Count | Should -Be 0
        $d.invariants.verdict | Should -Be 'PASS'
    }
    It 'does not census a zero on a seat that costs nothing -- there is nothing to re-inflate -- but does on a seat with a cost (2026-10-08)' {
        # The disabled shared mailbox holding only unpriced licences books a Tier-1 card at 0 on an
        # AnnualCost of 0: the row builder re-inflates it to 0. The same card on a priced seat is
        # the defect the check guards. The boundary is the tolerance: a cost within it counts as 0.
        $zero = New-SwRec -Tag 'GUEST_REVIEW' -Tier 1 -Savings 0 -Priority 125 -HasHatch $false
        $cases = @(
            @{ Annual = [decimal]0;     Censused = 0; Verdict = 'PASS' }
            @{ Annual = 0.005d; Censused = 0; Verdict = 'PASS' }
            @{ Annual = 0.01d;  Censused = 1; Verdict = 'FAIL' }
            @{ Annual = [decimal]462;   Censused = 1; Verdict = 'FAIL' }
        )
        foreach ($c in $cases) {
            $a = New-SwRun -Label 'base' -Seats @((New-SwSeat -Annual $c.Annual -RowSav 0 -Recs @())) -Files $script:swFiles -Scenarios $script:swScenarios
            $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat -Annual $c.Annual -RowSav 0 -Recs @($zero))) -Files $script:zTouched -Scenarios $script:swScenarios
            $d = Compare-Sw -Baseline $a -Candidate $b
            @($d.invariants.tier1ZeroNoHatch.candidate).Count | Should -Be $c.Censused -Because "AnnualCost $($c.Annual)"
            @($d.invariants.tier1ZeroNoHatch.newOnCandidate).Count | Should -Be $c.Censused -Because "AnnualCost $($c.Annual)"
            $d.invariants.verdict | Should -Be $c.Verdict -Because "AnnualCost $($c.Annual): the only change is the added Tier-1 zero, in the touched scenario"
        }
    }
}

Describe 'SeatSweep.Grid.psd1 -- shape names say what the OneDrive trait sets' {
    It 'uses the 60 GB trait on every *BigOd* shape and the 5 GB trait on the *Od5g* shapes' {
        $grid = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $big = @($grid.Shapes.Keys | Where-Object { $_ -like '*BigOd*' })
        $big.Count | Should -BeGreaterThan 0
        foreach ($s in $big) { @($grid.Shapes[$s]) | Should -Contain 'bigOd' -Because "$s says BigOd" }
        foreach ($s in @('gNoMbxOd5g', 'gNoMbxCaOd5g')) { $grid.Shapes.ContainsKey($s) | Should -BeTrue; @($grid.Shapes[$s]) | Should -Contain 'od5g' }
        $grid.Traits.bigOd.ODStorageMB | Should -Be 60000
        $grid.Traits.od5g.ODStorageMB | Should -Be 5000
    }
}

Describe 'Invoke-SeatSweep.ps1 -- exit code and the -PstnData spelling' {
    BeforeAll {
        $script:sweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
    }
    It 'exits 2 on a FAIL verdict after writing the report, and still returns the object with -PassThru' {
        # A candidate tree with a scenario that throws on every seat: the run records scenario
        # errors, the verdict is FAIL, and a caller chaining the sweep with && must see it.
        $mut = Join-Path $TestDrive 'thrower'
        New-Item -ItemType Directory -Path $mut -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'modules') -Destination (Join-Path $mut 'modules') -Recurse
        Copy-Item -Path (Join-Path $script:repoRoot 'scenarios') -Destination (Join-Path $mut 'scenarios') -Recurse
        New-Item -ItemType Directory -Path (Join-Path $mut 'data') -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuData.json') -Destination (Join-Path $mut 'data')
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuPricing.csv') -Destination (Join-Path $mut 'data')
        $thrower = "@{ Tag = 'SWEEP_THROWER'; Category = 'Sweep'; Tier = 2; Confidence = 'Review'; Priority = 998; Evaluate = { param(`$ctx, `$prior, `$tenant); throw 'sweep thrower' } }"
        [System.IO.File]::WriteAllText((Join-Path $mut 'scenarios\998-SweepThrower.ps1'), $thrower, [System.Text.Encoding]::ASCII)
        $out = Join-Path $TestDrive 'exit-out'
        $global:LASTEXITCODE = 0
        $d = & $script:sweep -BaselinePath $script:repoRoot -CandidatePath $mut -Families 'Enterprise' -PstnData $false -Shapes @('gMbx') -Stacks @('SPE_E3') -OutputDirectory $out -PassThru
        $code = $LASTEXITCODE
        $d.invariants.verdict | Should -Be 'FAIL'
        $d.invariants.scenarioErrors.candidate | Should -Be 1
        $code | Should -Be 2
        Test-Path (Join-Path $out 'seat-sweep.md') | Should -BeTrue -Because 'the report is written before the exit code is raised'
    }
    It 'exits 0 on a PASS verdict' {
        $out = Join-Path $TestDrive 'exit0-out'
        $global:LASTEXITCODE = 5
        & $script:sweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot -Families 'Enterprise' -PstnData $false -Shapes @('gMbx') -Stacks @('SPE_E3') -OutputDirectory $out | Out-Null
        $LASTEXITCODE | Should -Be 0
    }
    It 'reads the string false as the PstnData=false state, not as a non-empty (true) string' {
        $out = Join-Path $TestDrive 'pstn-string-out'
        $d = & $script:sweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot -Families 'Enterprise' -PstnData 'false' -Shapes @('gMbx') -Stacks @('SPE_E3') -OutputDirectory $out -PassThru
        $d.seatsCompared | Should -Be 1
        (Get-Content (Join-Path $out 'run-candidate.json') -Raw | ConvertFrom-Json).seats[0].seat | Should -Be 'Enterprise/pstn=False/gMbx/SPE_E3'
    }
    It 'refuses an unparsable PstnData value before any worker starts' {
        $out = Join-Path $TestDrive 'pstn-bad-out'
        { & $script:sweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot -PstnData 'maybe' -Shapes @('gMbx') -Stacks @('SPE_E3') -OutputDirectory $out } | Should -Throw -ExpectedMessage '*PstnData*'
        Test-Path (Join-Path $out 'job-baseline.json') | Should -BeFalse -Because 'the value is rejected before the jobs are written'
    }
}

# ============================================================================================
# REVIEW ROUND 3 (second-model panel on f408040): five findings, each pinned here first.
# ============================================================================================
Describe 'Compare-SeatSweepRuns -- a changed AnnualCost is a difference even when nothing books' {
    It 'lists the seat under annualChanged, counts it as differing, and says so in the markdown' {
        $touched = $script:swFiles.Clone(); $touched['M365SkuPricing.csv'] = 'hP-new'
        $a = New-SwRun -Label 'base' -Seats @((New-SwSeat -Shape 'nonGuestActive' -Annual 462 -RowSav 0)) -Files $script:swFiles -Scenarios $script:swScenarios
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat -Shape 'nonGuestActive' -Annual 600 -RowSav 0)) -Files $touched -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $a -Candidate $b
        $d.seatsDiffering | Should -Be 1
        @($d.rows.annualChanged).Count | Should -Be 1
        $d.rows.annualChanged[0].baseline | Should -Be 462
        $d.rows.annualChanged[0].candidate | Should -Be 600
        [math]::Round((ConvertTo-StableDecimal $d.rows.annualBaselineTotal), 2) | Should -Be 462
        [math]::Round((ConvertTo-StableDecimal $d.rows.annualCandidateTotal), 2) | Should -Be 600
        $md = Format-SeatSweepMarkdown -Diff $d
        $md | Should -Match 'AnnualCost changed on 1 seat'
        $md | Should -Not -Match '1 identical'
    }
}

Describe 'Compare-SeatSweepRuns -- a scenario that threw on the BASELINE fails the sweep too' {
    It 'FAILS with a message naming the baseline, because the comparison is against a truncated tree' {
        $a = New-SwRun -Label 'base' -Seats @((New-SwSeat)) -Files $script:swFiles -Scenarios $script:swScenarios -ScenarioErrors 2
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat)) -Files $script:swFiles -Scenarios $script:swScenarios
        $d = Compare-Sw -Baseline $a -Candidate $b
        $d.invariants.scenarioErrors.baseline | Should -Be 2
        $d.invariants.verdict | Should -Be 'FAIL'
        ($d.invariants.failures -join ' ') | Should -Match 'baseline'
        ($d.invariants.failures -join ' ') | Should -Match 'incomplete'
    }
}

Describe 'Compare-SeatSweepRuns -- same-tag recs are paired by closest content, so one change stays one change' {
    It 'pairs a changed card with itself even when the change moves it past its sibling in sort order' {
        # Panel finding: an ordinal assigned by sorting every diffed field re-pairs the cards when
        # the changed field crosses the sibling. Baseline A (20, bbbb) / B (76, aaaa); candidate A
        # only goes to 90. Expected: exactly one changed rec, complianceCost only, from 20 to 90.
        $A0 = New-SwRec -Tag 'CA_COMPLIANCE' -Tier 3 -ComplianceCost 20 -Priority 110 -TextHash 'bbbbbbbbbbbb'
        $B0 = New-SwRec -Tag 'CA_COMPLIANCE' -Tier 3 -ComplianceCost 76 -Priority 110 -TextHash 'aaaaaaaaaaaa'
        $A1 = New-SwRec -Tag 'CA_COMPLIANCE' -Tier 3 -ComplianceCost 90 -Priority 110 -TextHash 'bbbbbbbbbbbb'
        $touched = $script:swFiles.Clone(); $touched['scenarios/110-ComplianceGaps.ps1'] = 'h110-new'
        $scen = @($script:swScenarios) + (New-SwScenario -File '110-ComplianceGaps.ps1' -Tag 'COMPLIANCE_GAP' -Priority 110 -Emits @('COMPLIANCE_GAP', 'CA_COMPLIANCE'))
        $a = New-SwRun -Label 'base' -Seats @((New-SwSeat -Recs @($A0, $B0))) -Files $script:swFiles -Scenarios $scen
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat -Recs @($B0, $A1))) -Files $touched -Scenarios $scen
        $d = Compare-Sw -Baseline $a -Candidate $b
        @($d.recs.changed).Count | Should -Be 1
        @($d.recs.changed[0].fields) | Should -Be @('complianceCost')
        $d.recs.changed[0].baseline.complianceCost | Should -Be 20
        $d.recs.changed[0].candidate.complianceCost | Should -Be 90
        @($d.recs.added).Count | Should -Be 0
        @($d.recs.removed).Count | Should -Be 0
    }
}

Describe 'Compare-SeatSweepRuns -- a second Tier-1 zero on a seat that already had one is still new' {
    It 'FAILS when the candidate carries two zeroed NO_ACTIVITY Tier-1 cards where the baseline had one' {
        $zero = New-SwRec -Tag 'NO_ACTIVITY' -Tier 1 -Savings 0 -Priority 50 -HasHatch $false
        $touched = $script:swFiles.Clone(); $touched['scenarios/050-NoActivity.ps1'] = 'h050-new'
        $scen = @($script:swScenarios) + (New-SwScenario -File '050-NoActivity.ps1' -Tag 'NO_ACTIVITY' -Priority 50)
        $a = New-SwRun -Label 'base' -Seats @((New-SwSeat -Annual 400 -RowSav 400 -Recs @($zero))) -Files $script:swFiles -Scenarios $scen
        $b = New-SwRun -Label 'cand' -Seats @((New-SwSeat -Annual 400 -RowSav 400 -Recs @($zero, $zero))) -Files $touched -Scenarios $scen
        $d = Compare-Sw -Baseline $a -Candidate $b
        @($d.invariants.tier1ZeroNoHatch.baseline).Count | Should -Be 1
        @($d.invariants.tier1ZeroNoHatch.candidate).Count | Should -Be 2
        @($d.invariants.tier1ZeroNoHatch.newOnCandidate).Count | Should -Be 1 -Because 'the count per seat and tag rose by one'
        $d.invariants.verdict | Should -Be 'FAIL'
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the per-worker timeout is measured from each worker''s own start' {
    It 'kills a hanging candidate at TimeoutSeconds after ITS start, not after the baseline finished' {
        # Panel finding: the workers start together but are awaited in order, and each wait
        # started a fresh TimeoutSeconds, so a hung second worker got up to twice the limit.
        $mut = Join-Path $TestDrive 'hanger'
        New-Item -ItemType Directory -Path $mut -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'modules') -Destination (Join-Path $mut 'modules') -Recurse
        Copy-Item -Path (Join-Path $script:repoRoot 'scenarios') -Destination (Join-Path $mut 'scenarios') -Recurse
        New-Item -ItemType Directory -Path (Join-Path $mut 'data') -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuData.json') -Destination (Join-Path $mut 'data')
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuPricing.csv') -Destination (Join-Path $mut 'data')
        $hanger = "@{ Tag = 'SWEEP_HANGER'; Category = 'Sweep'; Tier = 2; Confidence = 'Review'; Priority = 997; Evaluate = { param(`$ctx, `$prior, `$tenant); Start-Sleep -Seconds 120; return `$null } }"
        [System.IO.File]::WriteAllText((Join-Path $mut 'scenarios\997-SweepHanger.ps1'), $hanger, [System.Text.Encoding]::ASCII)
        $sweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $out = Join-Path $TestDrive 'hang-out'
        $err = $null
        try {
            & $sweep -BaselinePath $script:repoRoot -CandidatePath $mut -Families 'Enterprise' -PstnData $false -Shapes @('gMbx') -Stacks @('SPE_E3') `
                -OutputDirectory $out -TimeoutSeconds 8 -PassThru | Out-Null
        } catch { $err = $_ }
        $ended = [DateTime]::UtcNow
        "$err" | Should -Match 'timed out'
        # Measured from the CANDIDATE's own start (its pid file is written as it is spawned), so
        # the script's parse, imports and spawn time do not eat the margin. The baseline finishes
        # in about 3 s; with the old wait the candidate got 8 more seconds from that point (about
        # 11 s after its start). Measured from its own start it dies at 8 s plus the kill.
        $pidFile = Get-Item (Join-Path $out 'worker-candidate.pid')
        ($ended - $pidFile.LastWriteTimeUtc).TotalSeconds | Should -BeLessThan 10
        $candidatePid = [int](Get-Content $pidFile.FullName -Raw).Trim()
        (Get-Process -Id $candidatePid -ErrorAction SilentlyContinue) | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-SeatSweep.ps1 -- a grid without RemovalTags is refused' {
    It 'throws naming RemovalTags before any worker starts (an EMPTY list silently disabled the co-fire pass; an absent key already threw under strict mode)' {
        $gridText = @'
@{
    Families = @('Enterprise'); PstnData = @($false)
    Base = @{ UPN = 'testuser@contoso.com'; IsLicensed = $true; IsAccountEnabled = $true; SignInDataLoaded = $true
              LastSignIn = '2025-01-01'; DaysSinceSignIn = 200; CaPolicies = ''; RiskPolicies = ''; MdoPolicyCoverage = '' }
    Tenant = @{ AvailableData = @('SignInData'); ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true }
    TenantWithPstn = @{ PstnCallProfile = @{ 'testuser@contoso.com' = @{ Total = 0 } } }
    Traits = @{ dormant = @{ IsDormant = $true } }
    Shapes = @{ dormantOnly = @('dormant') }
    Stacks = @( @('SPE_E3') )
    RemovalTags = @()
}
'@
        $gridPath = Join-Path $TestDrive 'no-removal-tags.psd1'
        [System.IO.File]::WriteAllText($gridPath, $gridText, [System.Text.Encoding]::ASCII)
        $sweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $out = Join-Path $TestDrive 'no-removal-tags-out'
        { & $sweep -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot -GridPath $gridPath -OutputDirectory $out } | Should -Throw -ExpectedMessage '*RemovalTags*'
        Test-Path (Join-Path $out 'job-baseline.json') | Should -BeFalse -Because 'the grid is rejected before the jobs are written'
    }
}

# ============================================================================================
# LINE ENDINGS ARE NOT CONTENT. The touched-file attribution keys on per-file hashes, and a
# raw-byte hash reads a copy that differs in CRLF/LF alone as a modified file: a hand-made
# baseline tree beside a git checkout reported every module modified and turned the
# outside-touched FAIL into an advisory (the PR #262 review rounds). The hash folds CR LF to
# LF before digesting; everything else -- a BOM, a lone CR, a non-ASCII byte -- is content.
# ============================================================================================
Describe 'Get-SweepFileHash -- line endings are not content' {
    BeforeAll {
        $script:fhDir = Join-Path $TestDrive 'filehash'
        New-Item -ItemType Directory -Path $script:fhDir -Force | Out-Null
        $script:fhAscii = [System.Text.Encoding]::ASCII
        function script:Write-FhFixture {
            param([string]$Name, [byte[]]$Bytes)
            $p = Join-Path $script:fhDir $Name
            [System.IO.File]::WriteAllBytes($p, $Bytes)
            return $p
        }
        $script:fhLf = Write-FhFixture -Name 'lf.ps1' -Bytes $script:fhAscii.GetBytes("line one`nline two`n")
        $script:fhCrlf = Write-FhFixture -Name 'crlf.ps1' -Bytes $script:fhAscii.GetBytes("line one`r`nline two`r`n")
    }
    It 'is exported by the comparator module' {
        (Get-Command Get-SweepFileHash -ErrorAction Stop).ModuleName | Should -Be 'SeatSweep.Compare'
    }
    It 'hashes a CRLF copy and an LF copy of the same text identically' {
        # Non-vacuity: the raw bytes DO differ, so a raw-byte hash would not.
        (Get-FileHash -Path $script:fhCrlf -Algorithm SHA256).Hash | Should -Not -Be (Get-FileHash -Path $script:fhLf -Algorithm SHA256).Hash
        Get-SweepFileHash -Path $script:fhCrlf | Should -BeExactly (Get-SweepFileHash -Path $script:fhLf)
    }
    It 'is the plain SHA-256 of an LF-only file, so the fold is a no-op where nothing needs folding' {
        Get-SweepFileHash -Path $script:fhLf | Should -BeExactly (Get-FileHash -Path $script:fhLf -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    It 'still sees a one-character change (control)' {
        $p = Write-FhFixture -Name 'changed.ps1' -Bytes $script:fhAscii.GetBytes("line one`r`nline tw0`r`n")
        Get-SweepFileHash -Path $p | Should -Not -Be (Get-SweepFileHash -Path $script:fhCrlf)
    }
    It 'treats a byte-order mark as content' {
        $bom = [byte[]]([byte[]](0xEF, 0xBB, 0xBF) + [byte[]]$script:fhAscii.GetBytes("line one`nline two`n"))
        $p = Write-FhFixture -Name 'bom.ps1' -Bytes $bom
        Get-SweepFileHash -Path $p | Should -Not -Be (Get-SweepFileHash -Path $script:fhLf)
    }
    It 'folds only a CR LF pair: a lone CR stays content' {
        $p = Write-FhFixture -Name 'cr.ps1' -Bytes $script:fhAscii.GetBytes("line one`rline two`r")
        Get-SweepFileHash -Path $p | Should -Not -Be (Get-SweepFileHash -Path $script:fhLf)
    }
    It 'keeps every non-ASCII byte (the ISO-8859-1 round trip is lossless)' {
        $e9crlf = Write-FhFixture -Name 'e9crlf.txt' -Bytes ([byte[]](0x61, 0xE9, 0x0D, 0x0A))
        $e8crlf = Write-FhFixture -Name 'e8crlf.txt' -Bytes ([byte[]](0x61, 0xE8, 0x0D, 0x0A))
        $e9lf = Write-FhFixture -Name 'e9lf.txt' -Bytes ([byte[]](0x61, 0xE9, 0x0A))
        Get-SweepFileHash -Path $e9crlf | Should -Not -Be (Get-SweepFileHash -Path $e8crlf)
        Get-SweepFileHash -Path $e9crlf | Should -BeExactly (Get-SweepFileHash -Path $e9lf)
    }
}

Describe 'Invoke-SeatSweep.ps1 -- a baseline copy that differs only in line endings touches nothing' {
    BeforeAll {
        $script:sweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        # The same tree, re-written with every CR LF folded to LF -- what an editor, a Python
        # write or an archive extracted without conversion produces beside a git checkout.
        $script:lfTree = Join-Path $TestDrive 'lf-tree'
        New-Item -ItemType Directory -Path $script:lfTree -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'modules') -Destination (Join-Path $script:lfTree 'modules') -Recurse
        Copy-Item -Path (Join-Path $script:repoRoot 'scenarios') -Destination (Join-Path $script:lfTree 'scenarios') -Recurse
        New-Item -ItemType Directory -Path (Join-Path $script:lfTree 'data') -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuData.json') -Destination (Join-Path $script:lfTree 'data')
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuPricing.csv') -Destination (Join-Path $script:lfTree 'data')
        $latin1 = [System.Text.Encoding]::GetEncoding(28591)
        $script:lfRewritten = 0
        foreach ($f in (Get-ChildItem -Path $script:lfTree -Recurse -File)) {
            $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
            $folded = $latin1.GetBytes($latin1.GetString($bytes).Replace("`r`n", "`n"))
            if ($folded.Length -ne $bytes.Length) { [System.IO.File]::WriteAllBytes($f.FullName, $folded); $script:lfRewritten++ }
        }
        $script:lfOut = Join-Path $TestDrive 'lf-out'
        $script:lfDiff = & $script:sweep -BaselinePath $script:lfTree -CandidatePath $script:repoRoot `
            -Families 'Enterprise' -PstnData $false -Shapes @('gMbx') -Stacks @('SPE_E3') `
            -OutputDirectory $script:lfOut -BaselineLabel 'lf-copy' -CandidateLabel 'checkout' -PassThru
    }
    It 'actually changed the bytes of the copy (non-vacuity)' {
        $script:lfRewritten | Should -BeGreaterThan 60 -Because 'every scenario and module in the checkout carries CRLF'
        (Get-FileHash -Path (Join-Path $script:lfTree 'modules\Helpers.psm1') -Algorithm SHA256).Hash |
            Should -Not -Be (Get-FileHash -Path (Join-Path $script:repoRoot 'modules\Helpers.psm1') -Algorithm SHA256).Hash
    }
    It 'reports no touched file and no shared-code change' {
        $script:lfDiff.touched.sharedCodeChanged | Should -BeFalse
        @($script:lfDiff.touched.modules.modified).Count | Should -Be 0
        @($script:lfDiff.touched.scenarios.modified).Count | Should -Be 0
        @($script:lfDiff.touched.data.modified).Count | Should -Be 0
        @($script:lfDiff.touched.scenarios.added).Count | Should -Be 0
        @($script:lfDiff.touched.scenarios.removed).Count | Should -Be 0
    }
    It 'records identical file hashes on both sides' {
        $b = Get-Content (Join-Path $script:lfOut 'run-baseline.json') -Raw | ConvertFrom-Json
        $c = Get-Content (Join-Path $script:lfOut 'run-candidate.json') -Raw | ConvertFrom-Json
        $b.files.'modules/Helpers.psm1' | Should -BeExactly $c.files.'modules/Helpers.psm1'
        $b.files.'scenarios/125-GuestReview.ps1' | Should -BeExactly $c.files.'scenarios/125-GuestReview.ps1'
        $b.files.'M365SkuPricing.csv' | Should -BeExactly $c.files.'M365SkuPricing.csv'
    }
    It 'sweeps the seat identically and PASSES' {
        $script:lfDiff.seatsCompared | Should -Be 1
        $script:lfDiff.seatsDiffering | Should -Be 0
        $script:lfDiff.invariants.scenarioErrors.baseline | Should -Be 0
        $script:lfDiff.invariants.scenarioErrors.candidate | Should -Be 0
        $script:lfDiff.invariants.verdict | Should -Be 'PASS'
    }
}

# ============================================================================================
# THE ROOT-FOLDER MOVE (decision D2): the two catalogue files moved from the repository root into data/ (PR #381). The first sweep after it compared a
# baseline from BEFORE the move with a candidate after it through a shim that accepted the catalogue at the tree root as well: Test-SweepTree and the
# worker looked in data/ first and at the root second. The shim went in v0.9.232, the first release after the move, as the tool's own comments said it
# would: Test-SweepTree now names data\<file> among what a tree needs, so a tree from before the move is REFUSED by name, and the worker hashes the
# catalogue from data/ alone, still under the BARE file name (the key the comparator reads).
# ============================================================================================
Describe 'Invoke-SeatSweep.ps1 -- Test-SweepTree takes the catalogue files from data/ only, refuses a tree that keeps them at its root, and names what a tree lacks' {
    # The function under test is the tool's own, lifted off its AST (Get-SweepTreeCheck). The trees are stubs: the function only asks whether the four
    # modules, the scenarios folder and the two catalogue files exist, so empty files are enough to say which layout a tree is in.
    BeforeAll {
        $script:ltCheck = Get-SweepTreeCheck
        function script:New-LtStubTree {
            param([string]$Name, [string[]]$DataFiles = @(), [string[]]$RootFiles = @(), [switch]$NoScenarios)
            $tree = Join-Path $TestDrive "lt-$Name"
            New-Item -ItemType Directory -Path (Join-Path $tree 'modules') -Force | Out-Null
            foreach ($m in @('Classes', 'Helpers', 'ScenarioEngine', 'OutputWriter')) { [System.IO.File]::WriteAllText((Join-Path $tree "modules\$m.psm1"), '', [System.Text.Encoding]::ASCII) }
            if (-not $NoScenarios) { New-Item -ItemType Directory -Path (Join-Path $tree 'scenarios') -Force | Out-Null }
            if ($DataFiles.Count -gt 0) { New-Item -ItemType Directory -Path (Join-Path $tree 'data') -Force | Out-Null }
            foreach ($f in $DataFiles) { [System.IO.File]::WriteAllText((Join-Path $tree "data\$f"), '', [System.Text.Encoding]::ASCII) }
            foreach ($f in $RootFiles) { [System.IO.File]::WriteAllText((Join-Path $tree $f), '', [System.Text.Encoding]::ASCII) }
            return $tree
        }
        function script:Get-LtVerdict {
            # '' when the tool's own check accepts the tree, else the message it throws.
            param([string]$Tree, [string]$What = 'Candidate')
            try { & $script:ltCheck -Path $Tree -What $What; return '' } catch { return "$($_.Exception.Message)" }
        }
        $both = @('M365SkuData.json', 'M365SkuPricing.csv')
        $script:ltDataOnly = New-LtStubTree -Name 'data-only' -DataFiles $both
        $script:ltRootOnly = New-LtStubTree -Name 'root-only' -RootFiles $both
        $script:ltSplit = New-LtStubTree -Name 'split' -DataFiles @('M365SkuData.json') -RootFiles @('M365SkuPricing.csv')
        $script:ltNeither = New-LtStubTree -Name 'neither'
        $script:ltOnlyPricing = New-LtStubTree -Name 'only-pricing' -DataFiles @('M365SkuPricing.csv')
        $script:ltNoScenarios = New-LtStubTree -Name 'no-scenarios' -DataFiles $both -NoScenarios
    }
    It 'accepts a tree whose catalogue files are in data/ only (the moved layout)' {
        Get-LtVerdict $script:ltDataOnly | Should -BeNullOrEmpty
    }
    It 'refuses a tree whose catalogue files sit at the tree root only (a tree from before the move) and names both files where it looked' {
        Test-Path -LiteralPath (Join-Path $script:ltRootOnly 'M365SkuData.json') | Should -BeTrue -Because 'non-vacuity: the root copy is there, and is not what the check asks for'
        Get-LtVerdict $script:ltRootOnly 'Baseline' | Should -Be "Baseline tree $($script:ltRootOnly) is missing: data\M365SkuData.json, data\M365SkuPricing.csv"
    }
    It 'resolves each file on its own: one in data/ and the other at the root names only the one at the root' {
        Get-LtVerdict $script:ltSplit 'Candidate' | Should -Be "Candidate tree $($script:ltSplit) is missing: data\M365SkuPricing.csv"
    }
    It 'names both catalogue files when a tree holds neither of them anywhere' {
        Get-LtVerdict $script:ltNeither 'Baseline' | Should -Be "Baseline tree $($script:ltNeither) is missing: data\M365SkuData.json, data\M365SkuPricing.csv"
    }
    It 'names only the file that is nowhere' {
        Get-LtVerdict $script:ltOnlyPricing 'Candidate' | Should -Be "Candidate tree $($script:ltOnlyPricing) is missing: data\M365SkuData.json"
    }
    It 'still names what else a tree lacks (control: the check is not only about the catalogue)' {
        Get-LtVerdict $script:ltNoScenarios 'Candidate' | Should -Be "Candidate tree $($script:ltNoScenarios) is missing: scenarios"
    }
}

Describe 'Invoke-SeatSweep.ps1 -- a candidate copy with the catalogue in data/ is hashed from data/ under the bare names, and sweeps identical to this repository' {
    # The worker records the two catalogue hashes under the BARE file names (the key the comparator reads). This pins where it reads them from and under
    # which key, on a copy of this tree whose catalogue sits in data/ alone, swept as the CANDIDATE against this repository as the baseline.
    BeforeAll {
        $script:bhSweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $script:bhCheck = Get-SweepTreeCheck
        $script:bhNew = New-LayoutTree -Path (Join-Path $TestDrive 'layout-data-only') -DataDir
        $script:bhOut = Join-Path $TestDrive 'layout-repo-vs-data'
        $script:bhError = $null
        $script:bhDiff = $null
        try {
            $script:bhDiff = & $script:bhSweep -BaselinePath $script:repoRoot -CandidatePath $script:bhNew -Families 'Enterprise' -PstnData $false `
                -Shapes @('gMbx') -Stacks @('SPE_E3') -OutputDirectory $script:bhOut -BaselineLabel 'repo' -CandidateLabel 'data-only' -TimeoutSeconds 900 -PassThru
        } catch { $script:bhError = "$($_.Exception.Message)" }
        $script:bhBase = $null
        $script:bhCand = $null
        if (Test-Path -LiteralPath (Join-Path $script:bhOut 'run-baseline.json')) { $script:bhBase = Get-Content -LiteralPath (Join-Path $script:bhOut 'run-baseline.json') -Raw | ConvertFrom-Json }
        if (Test-Path -LiteralPath (Join-Path $script:bhOut 'run-candidate.json')) { $script:bhCand = Get-Content -LiteralPath (Join-Path $script:bhOut 'run-candidate.json') -Raw | ConvertFrom-Json }
    }
    It 'is a copy whose catalogue is in data/ only, and that copy is this repository''s own file (non-vacuity)' {
        foreach ($n in @('M365SkuData.json', 'M365SkuPricing.csv')) {
            Test-Path -LiteralPath (Join-Path $script:bhNew $n) | Should -BeFalse -Because 'the candidate copy keeps the files in data/ only'
            Test-Path -LiteralPath (Join-Path $script:bhNew "data\$n") | Should -BeTrue
            Get-SweepFileHash -Path (Join-Path $script:bhNew "data\$n") | Should -Be (Get-SweepFileHash -Path (Join-Path $script:repoRoot "data\$n"))
        }
    }
    It 'passes the tool''s own tree check as the candidate, and so does this repository as the baseline' {
        { & $script:bhCheck -Path $script:bhNew -What 'Candidate' } | Should -Not -Throw
        { & $script:bhCheck -Path $script:repoRoot -What 'Baseline' } | Should -Not -Throw
    }
    It 'sweeps, compares a seat and PASSES with nothing differing (same modules, scenarios and catalogue on both sides)' {
        $script:bhError | Should -BeNullOrEmpty
        $script:bhDiff | Should -Not -BeNullOrEmpty
        $script:bhDiff.seatsCompared | Should -BeGreaterThan 0
        $script:bhDiff.seatsDiffering | Should -Be 0
        $script:bhDiff.invariants.scenarioErrors.baseline | Should -Be 0
        $script:bhDiff.invariants.scenarioErrors.candidate | Should -Be 0
        $script:bhDiff.invariants.verdict | Should -Be 'PASS'
    }
    It 'prices the seat from the catalogue on both sides: the same annual cost, above zero' {
        $script:bhBase | Should -Not -BeNullOrEmpty -Because $script:bhError
        $script:bhCand | Should -Not -BeNullOrEmpty -Because $script:bhError
        $baseSeat = @($script:bhBase.seats)[0]
        $candSeat = @($script:bhCand.seats)[0]
        $baseSeat.seat | Should -Be 'Enterprise/pstn=False/gMbx/SPE_E3'
        $candSeat.seat | Should -Be $baseSeat.seat
        (ConvertTo-StableDecimal $candSeat.annual) | Should -BeGreaterThan 0 -Because 'the candidate copy loaded its prices from data/'
        (ConvertTo-StableDecimal $candSeat.annual) | Should -Be ((ConvertTo-StableDecimal $baseSeat.annual))
    }
    It 'records the two catalogue files under their bare names on both sides, hashed from data/, and no other file outside scenarios/ and modules/' {
        $script:bhBase | Should -Not -BeNullOrEmpty -Because $script:bhError
        $script:bhCand | Should -Not -BeNullOrEmpty -Because $script:bhError
        foreach ($run in @($script:bhBase, $script:bhCand)) {
            $names = @($run.files.PSObject.Properties.Name | Where-Object { $_ -notmatch '^(scenarios|modules)/' } | Sort-Object)
            $names | Should -Be @('M365SkuData.json', 'M365SkuPricing.csv')
        }
        foreach ($n in @('M365SkuData.json', 'M365SkuPricing.csv')) {
            $script:bhCand.files.$n | Should -Be (Get-SweepFileHash -Path (Join-Path $script:bhNew "data\$n"))
            $script:bhBase.files.$n | Should -Be (Get-SweepFileHash -Path (Join-Path $script:repoRoot "data\$n"))
        }
    }
    It 'reports no catalogue file added, removed or modified' {
        $script:bhDiff | Should -Not -BeNullOrEmpty -Because $script:bhError
        @($script:bhDiff.touched.data.added).Count | Should -Be 0
        @($script:bhDiff.touched.data.removed).Count | Should -Be 0
        @($script:bhDiff.touched.data.modified).Count | Should -Be 0
    }
}

Describe 'Invoke-SeatSweep.ps1 -- a tree that holds the catalogue nowhere is refused with the could-not-run code, before any worker starts' {
    # Measured: the tool checks the candidate first (before it creates the output directory), then creates the output directory, then checks the baseline.
    # Either throw ends the script with exit code 1 under -File; neither job file, wrapper, pid file nor run file has been written by then.
    BeforeAll {
        $script:nvSweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        function script:Invoke-NvSweep {
            param([string[]]$Arguments)
            $psi = [System.Diagnostics.ProcessStartInfo]::new((Get-Process -Id $PID).Path)
            foreach ($a in (@('-NoProfile', '-NonInteractive', '-File', $script:nvSweep) + $Arguments)) { $psi.ArgumentList.Add($a) }
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $proc = [System.Diagnostics.Process]::Start($psi)
            $stdout = $proc.StandardOutput.ReadToEndAsync()
            $stderr = $proc.StandardError.ReadToEndAsync()
            if (-not $proc.WaitForExit(300000)) { try { $proc.Kill($true) } catch { }; throw 'the child sweep did not end within 300 s' }
            $proc.WaitForExit()
            # The error view wraps a long message in a gutter ("     | ..."), and a host may colour it: compare with colour codes, gutters and spaces removed.
            $flat = ([string]$stderr.Result -replace '\x1b\[[0-9;]*m', '') -replace '[\s|]', ''
            return [pscustomobject]@{ ExitCode = $proc.ExitCode; StdOut = $stdout.Result; StdErr = $stderr.Result; Flat = $flat }
        }
        $script:nvNeither = New-LayoutTree -Path (Join-Path $TestDrive 'layout-neither')
        $script:nvOutBaseline = Join-Path $TestDrive 'neither-as-baseline'
        $script:nvOutCandidate = Join-Path $TestDrive 'neither-as-candidate'
        $common = @('-Families', 'Enterprise', '-PstnData', 'false', '-Shapes', 'gMbx', '-Stacks', 'SPE_E3')
        $script:nvAsBaseline = Invoke-NvSweep -Arguments (@('-BaselinePath', $script:nvNeither, '-CandidatePath', $script:repoRoot, '-OutputDirectory', $script:nvOutBaseline) + $common)
        $script:nvAsCandidate = Invoke-NvSweep -Arguments (@('-BaselinePath', $script:repoRoot, '-CandidatePath', $script:nvNeither, '-OutputDirectory', $script:nvOutCandidate) + $common)
    }
    It 'is a tree with the modules and scenarios and no catalogue file anywhere (non-vacuity)' {
        Test-Path -LiteralPath (Join-Path $script:nvNeither 'modules\Classes.psm1') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:nvNeither 'scenarios') | Should -BeTrue
        foreach ($n in @('M365SkuData.json', 'M365SkuPricing.csv')) {
            Test-Path -LiteralPath (Join-Path $script:nvNeither $n) | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $script:nvNeither "data\$n") | Should -BeFalse
        }
    }
    It 'exits with code 1 and names both missing files when the BASELINE holds no catalogue' {
        $script:nvAsBaseline.ExitCode | Should -Be 1 -Because $script:nvAsBaseline.StdErr
        $script:nvAsBaseline.Flat | Should -Match 'Baselinetree'
        $script:nvAsBaseline.Flat | Should -Match 'ismissing:data\\M365SkuData\.json,data\\M365SkuPricing\.csv'
    }
    It 'starts no worker for it: the output directory holds no job, wrapper, pid or run file' {
        Test-Path -LiteralPath $script:nvOutBaseline | Should -BeTrue -Because 'the baseline is checked after the output directory is created'
        @(Get-ChildItem -LiteralPath $script:nvOutBaseline -Force).Count | Should -Be 0
    }
    It 'refuses a CANDIDATE that holds no catalogue just as hard, and before it creates the output directory' {
        $script:nvAsCandidate.ExitCode | Should -Be 1 -Because $script:nvAsCandidate.StdErr
        $script:nvAsCandidate.Flat | Should -Match 'Candidatetree'
        $script:nvAsCandidate.Flat | Should -Match 'ismissing:data\\M365SkuData\.json,data\\M365SkuPricing\.csv'
        Test-Path -LiteralPath $script:nvOutCandidate | Should -BeFalse
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the worker records the Dynamics 365 cost a Tier-1 sign-in route claimed, and the comparator admits exactly that much above the AnnualCost (2026-10-12, the second owner decision)' {
    BeforeAll {
        # Same tree on both sides: the point is what the WORKER writes for the claiming seats and what the COMPARATOR then does with it.
        # Five claiming shapes (010's standard and hold cards, 030's flat removal, 040's base card and DORMANT_ADMIN) over three stacks: the suite beside
        # the Dynamics licence, the Dynamics licence alone, and -- as the control -- the suite beside a tenant-level part number, which is never claimed.
        $script:clmShapes = @('disabledPlain', 'disabledHold', 'nonGuestNever', 'nonGuestDormant', 'nonGuestDormantAdmin')
        $script:clmStacks = @('SPE_E3+DYN365_ENTERPRISE_SALES', 'DYN365_ENTERPRISE_SALES', 'SPE_E3+SHAREPOINTSTORAGE')
        $script:clmOut = Join-Path $TestDrive 'claimed-dynamics'
        $script:clm = & (Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1') -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot `
            -Families 'Enterprise' -PstnData $false -Shapes $script:clmShapes -Stacks $script:clmStacks -OutputDirectory $script:clmOut `
            -BaselineLabel 'left' -CandidateLabel 'right' -PassThru
        $script:clmRun = Get-Content (Join-Path $script:clmOut 'run-candidate.json') -Raw | ConvertFrom-Json
        function script:Get-ClmSeat { param([string]$Shape, [string]$Stack) @($script:clmRun.seats | Where-Object { $_.seat -eq "Enterprise/pstn=False/$Shape/$Stack" })[0] }
        $script:clmTags = @{ disabledPlain = 'DISABLED_ACCOUNT'; disabledHold = 'INACTIVE_HOLD'; nonGuestNever = 'NEVER_SIGNED_IN'; nonGuestDormant = 'DORMANT'; nonGuestDormantAdmin = 'DORMANT_ADMIN' }
    }
    It 'swept the filtered grid on both sides' {
        $script:clm.meta.candidate.seats | Should -Be 15
        $script:clm.seatsCompared | Should -Be 15
    }
    It 'a suite beside the Dynamics licence: the claiming card books AnnualCost + 1,092.00, the seat records the claim, the row books it, and the rec names it' {
        foreach ($shape in $script:clmShapes) {
            $seat = Get-ClmSeat $shape 'SPE_E3+DYN365_ENTERPRISE_SALES'
            (ConvertTo-StableDecimal $seat.annual) | Should -Be 476.04d -Because "$shape : the assessable cost"
            (ConvertTo-StableDecimal $seat.unassessedClaimed) | Should -Be 1092.00 -Because "$shape : the seat records the claim, mirrored from the recs"
            (ConvertTo-StableDecimal $seat.rowSav) | Should -Be 1568.04d -Because "$shape : the row books the cost plus the claimed licence"
            $card = @($seat.recs | Where-Object { $_.tag -eq $script:clmTags[$shape] })
            $card.Count | Should -Be 1 -Because "$shape : non-vacuity, the seat reached its claiming card"
            (ConvertTo-StableDecimal $card[0].savings) | Should -Be 1568.04d
            $card[0].claimsUnassessed | Should -BeExactly '1092.00' -Because 'the rec diff shows the marker'
            $card[0].flaggedSkus | Should -BeExactly 'DYN365_ENTERPRISE_SALES,SPE_E3' -Because 'the stamp names the licence beside the whole paid stack'
        }
    }
    It 'a Dynamics-only account: AnnualCost 0, and the claiming card books the licence alone' {
        foreach ($shape in $script:clmShapes) {
            $seat = Get-ClmSeat $shape 'DYN365_ENTERPRISE_SALES'
            (ConvertTo-StableDecimal $seat.annual) | Should -Be 0
            (ConvertTo-StableDecimal $seat.unassessedClaimed) | Should -Be 1092.00
            (ConvertTo-StableDecimal $seat.rowSav) | Should -Be 1092.00 -Because "$shape : the cap moved from 0 to the claimed amount"
            $card = @($seat.recs | Where-Object { $_.tag -eq $script:clmTags[$shape] })
            $card.Count | Should -Be 1
            $card[0].claimsUnassessed | Should -BeExactly '1092.00'
        }
    }
    It 'CONTROL: a tenant-level part number is never claimed -- the seat books the suite alone and records no claim' {
        foreach ($shape in $script:clmShapes) {
            $seat = Get-ClmSeat $shape 'SPE_E3+SHAREPOINTSTORAGE'
            (ConvertTo-StableDecimal $seat.unassessedClaimed) | Should -Be 0
            (ConvertTo-StableDecimal $seat.rowSav) | Should -Be 476.04d -Because "$shape : the suite alone"
            foreach ($rec in @($seat.recs)) { $rec.claimsUnassessed | Should -BeExactly '' -Because "$shape : $($rec.tag) claims nothing" }
        }
    }
    It 'the comparator passes the claiming rows against the ceiling the worker recorded, and FAILS the very same rows once the recorded claim is taken away' {
        @($script:clm.invariants.rowsAboveAnnualCost.candidate).Count | Should -Be 0
        @($script:clm.invariants.breakdownAboveAnnualCost.candidate).Count | Should -Be 0 -Because 'the slices of a claiming seat sum to its ceiling, not past it'
        $script:clm.invariants.verdict | Should -Be 'PASS'
        # Take the claim away from the recorded run and compare again: every claiming seat is now a row above its cost.
        $stripped = Get-Content (Join-Path $script:clmOut 'run-candidate.json') -Raw | ConvertFrom-Json
        foreach ($seat in @($stripped.seats)) { $seat.unassessedClaimed = 0 }
        $left = Get-Content (Join-Path $script:clmOut 'run-baseline.json') -Raw | ConvertFrom-Json
        $d = Compare-SeatSweepRuns -Baseline $left -Candidate $stripped -RemovalTags $script:swRemoval
        @($d.invariants.rowsAboveAnnualCost.candidate).Count | Should -Be 10 -Because 'five claiming shapes x the two Dynamics stacks'
        $d.invariants.verdict | Should -Be 'FAIL'
    }
    It 'the worker''s reading of the claim is the row builder''s, case for case (Get-SweepUnassessedClaimed is MIRRORED, so its rules are pinned here against tests/OutputWriter.Tests.ps1)' {
        # The worker script cannot be dot-sourced (it is a script with a parameter block and a body), so the one function is lifted out by its AST and
        # defined here. A seat that reaches the right-size hatch AND a claiming card does not exist on the grid (the claiming routes are full removals, which
        # 050 stands down beside), so the hatch rule is reachable only through this table: without it the worker would raise the sweep's ceiling by a claim
        # the row never booked, and the check meant to catch a row above its cost would let that row through.
        $parseTokens = $null
        $parseErrors = $null
        $workerAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:toolsDir 'SeatSweep.Worker.ps1'), [ref]$parseTokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0 -Because 'the worker must parse for its function to be read'
        $mirror = @($workerAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-SweepUnassessedClaimed' }, $true))
        $mirror.Count | Should -Be 1 -Because 'non-vacuity: exactly one definition to lift'
        . ([scriptblock]::Create($mirror[0].Extent.Text))
        function New-MirrorRec {
            param([int]$Tier = 1, [int]$Priority = 40, $Claim = $null, $Hatch = $null)
            $meta = @{}
            if ($null -ne $Claim) { $meta['ClaimsUnassessedCost'] = $Claim }
            if ($null -ne $Hatch) { $meta['NoActRightsizeSave'] = $Hatch }
            return [PSCustomObject]@{ Tier = $Tier; Priority = $Priority; Metadata = $meta }
        }
        # The same cases tests/OutputWriter.Tests.ps1 pins on Build-UserRow's column 108, with the value that column holds.
        $cases = @(
            @{ Name = 'no recs'; Recs = @(); Want = 0 }
            @{ Name = 'a claim on a Tier-1 rec'; Recs = @((New-MirrorRec -Claim ([decimal]1092.00))); Want = 1092.00 }
            @{ Name = 'a Tier-1 rec without the marker'; Recs = @((New-MirrorRec)); Want = 0 }
            @{ Name = 'a Tier-2 rec that carries a marker lifts nothing'; Recs = @((New-MirrorRec -Tier 2 -Claim ([decimal]1092.00))); Want = 0 }
            @{ Name = 'the MAX over the Tier-1 recs'; Recs = @((New-MirrorRec -Claim ([decimal]1092.00)), (New-MirrorRec -Priority 30 -Claim ([decimal]100.00))); Want = 1092.00 }
            @{ Name = 'a partial claim keeps its own amount'; Recs = @((New-MirrorRec -Claim ([decimal]500.00))); Want = 500.00 }
            @{ Name = 'a right-size figure decided the row (hatch above 0): no claim reaches it'; Recs = @((New-MirrorRec -Priority 50 -Hatch ([decimal]100.00)), (New-MirrorRec -Claim ([decimal]1092.00))); Want = 0 }
            @{ Name = 'an exact-zero right-size (hatch 0) decided the row: no claim reaches it'; Recs = @((New-MirrorRec -Priority 50 -Hatch ([decimal]0)), (New-MirrorRec -Claim ([decimal]1092.00))); Want = 0 }
            @{ Name = 'a hatch below 0 is "not set": the Tier-1 MAX decides and the claim counts'; Recs = @((New-MirrorRec -Priority 50 -Hatch ([decimal]-1)), (New-MirrorRec -Claim ([decimal]1092.00))); Want = 1092.00 }
            @{ Name = 'a hatch on a Tier-2 rec is not the hatch (Tier-1 carriers only): the claim counts'; Recs = @((New-MirrorRec -Tier 2 -Priority 50 -Hatch ([decimal]100.00)), (New-MirrorRec -Claim ([decimal]1092.00))); Want = 1092.00 }
            @{ Name = 'a marker that is not a number claims nothing'; Recs = @((New-MirrorRec -Claim 'not-a-number')); Want = 0 }
            @{ Name = 'a negative marker claims nothing'; Recs = @((New-MirrorRec -Claim ([decimal]-5))); Want = 0 }
        )
        foreach ($case in $cases) {
            (ConvertTo-StableDecimal (Get-SweepUnassessedClaimed -Recs $case.Recs)) | Should -Be ((ConvertTo-StableDecimal $case.Want)) -Because $case.Name
        }
        $cases.Count | Should -Be 12 -Because 'the table is the evidence; a case dropped silently is a rule unpinned'
    }
}

Describe 'SeatSweep.Worker.ps1 -- the audit-log stamping is one guarded call, placed where the orchestrator makes it (2026-10-22)' {
    # The orchestrator stamps the audit-log fields of every user once, after the context is built and before the scenarios run. The worker makes the
    # same call for each seat, from the tenant data the seat's traits put on its tenant: after that data, before Invoke-Scenarios, behind a flag that
    # says the SWEPT tree has the function (a baseline from an older release has none). Whether the call's arguments are right is the behavioural
    # Describe's business (a wrong UPN or tenant stamps nothing); this one pins that there is exactly one call, and where it sits.
    It 'calls Set-AuditLogContextFields exactly once, with the context, the UPN and the tenant, behind the swept tree''s own Get-Command answer, after the tenant data and before the scenarios' {
        $parseTokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:toolsDir 'SeatSweep.Worker.ps1'), [ref]$parseTokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0 -Because 'the worker must parse for its calls to be read'
        $calls = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Set-AuditLogContextFields' }, $true))
        $calls.Count | Should -Be 1 -Because 'one stamping call per seat, as the orchestrator makes one per user (two would stamp a seat twice, none would stamp it never)'
        $call = $calls[0]
        @($call.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] } | ForEach-Object { $_.ParameterName }) | Should -Be @('Ctx', 'Upn', 'Tenant')

        # The guard: the nearest enclosing if tests a flag the worker sets from the swept tree's own Get-Command answer.
        $guard = $call.Parent
        while ($null -ne $guard -and $guard -isnot [System.Management.Automation.Language.IfStatementAst]) { $guard = $guard.Parent }
        $guard | Should -Not -BeNullOrEmpty -Because 'the call is guarded: a tree without the function must be swept, not killed'
        $guard.Clauses[0].Item1.Extent.Text | Should -BeExactly '$treeHasAuditLogStamp'
        $flag = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$treeHasAuditLogStamp' }, $true))
        $flag.Count | Should -Be 1
        $flag[0].Right.Extent.Text | Should -Match "Get-Command -Name 'Set-AuditLogContextFields'" -Because 'the flag is the swept tree''s own answer, not a constant'

        # The place: after the block that applies the trait's tenant data, before the scenarios run, in the same per-seat body.
        $tenantData = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.IfStatementAst] -and $node.Clauses[0].Item1.Extent.Text -like '*$built.TenantData.Count*' }, $true))
        $tenantData.Count | Should -Be 1 -Because 'non-vacuity: exactly one block applies a seat''s tenant data'
        $call.Extent.StartOffset | Should -BeGreaterThan $tenantData[0].Extent.EndOffset -Because 'the stamping reads the AuditLog* keys that block puts on the tenant'
        [object]::ReferenceEquals($guard.Parent, $tenantData[0].Parent) | Should -BeTrue -Because 'the guarded call sits in the same per-seat body as the tenant data'
        $scenarioRuns = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Invoke-Scenarios' }, $true))
        $scenarioRuns.Count | Should -Be 1
        $scenarioRuns[0].Extent.StartOffset | Should -BeGreaterThan $call.Extent.EndOffset -Because 'the scenarios read the stamped fields'
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the worker stamps the audit-log fields through the swept tree''s own Set-AuditLogContextFields, one seat per trait (2026-10-22)' {
    # The worker's JSON carries no context field, so the stamping is observed the way the 'tenant data' Describe above observes tenant data: a probe
    # scenario in a scratch tree writes the six values it finds on the context into the category the run records. The grid is the REAL grid (the
    # eighteen al* traits of the PR 2 block on nonGuestNoAct, Microsoft 365 E3; the eight Copilot-intensity traits of 2026-10-24 go through the same
    # stamping call and have their entries pinned in the grid's own Describe), plus one test-only trait whose collection is NOT loaded and holds a positive in every
    # metric. The stamping of a POSITIVE ignores confirmation (an observation is preserved whatever the confirmation list says), so an unconfirmed trait and its
    # confirmed twin read alike; a ZERO needs its family confirmed (condition 5 of the absence predicate), so alZeroUnconfirmed reads blank where alZeroMeasured reads 0.
    BeforeAll {
        $script:apSweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $script:apTree = Join-Path $TestDrive 'audit-probe-tree'
        New-Item -ItemType Directory -Path $script:apTree -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'modules') -Destination (Join-Path $script:apTree 'modules') -Recurse
        Copy-Item -Path (Join-Path $script:repoRoot 'scenarios') -Destination (Join-Path $script:apTree 'scenarios') -Recurse
        New-Item -ItemType Directory -Path (Join-Path $script:apTree 'data') -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuData.json') -Destination (Join-Path $script:apTree 'data')
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuPricing.csv') -Destination (Join-Path $script:apTree 'data')
        $probe = @'
@{
    Tag        = 'ZZ_AUDIT_PROBE'
    Category   = 'Sweep Probe'
    Tier       = 3
    Confidence = 'Review'
    Priority   = 999
    Evaluate   = {
        param($ctx, $priorResults, $tenant)
        # One value as the probe records it: an [int] as its digits, the unread '' as nothing, anything else with its type, so a stamped 0, a blank and a
        # stray string or $null can never read alike in the category the run records.
        $cell = {
            param($value)
            if ($value -is [int]) { return [string]$value }
            if ($value -is [string] -and $value -eq '') { return '' }
            if ($null -eq $value) { return 'T:null:' }
            return 'T:' + $value.GetType().Name + ':' + [string]$value
        }
        $seen = @(
            'launch='     + (& $cell $ctx.PpAppLaunches)
            'flow='       + (& $cell $ctx.PpFlowAuthoringEvents)
            'agentInt='   + (& $cell $ctx.PpAgentInteractions)
            'agentAuth='  + (& $cell $ctx.PpAgentAuthoringEvents)
            'copilotInt=' + (& $cell $ctx.CopilotInteractions)
            'prompts='    + (& $cell $ctx.CopilotPrompts)
        )
        $rec = [Recommendation]::new()
        $rec.Category = 'probe:' + ($seen -join ';')
        $rec.Text = 'Sweep probe: what the worker stamped on this seat.'
        return $rec
    }
}
'@
        [System.IO.File]::WriteAllText((Join-Path $script:apTree 'scenarios\999-ZzAuditProbe.ps1'), $probe, [System.Text.Encoding]::ASCII)

        # The real grid plus ONE test-only trait and shape: the collection is not loaded (AuditLogLoaded false) while its profile holds a positive in every metric, the
        # case "a count on the profile is not proof of a loaded collection". The eighteen PR 2 audit traits of the real grid are the ones swept here.
        $script:apTraits = @('alLaunch', 'alFlow', 'alAgentAuthor', 'alAgentChat', 'alCopilot', 'alLaunchPartial',
                             'alLaunchC', 'alFlowC', 'alAgentAuthorC', 'alAgentChatC', 'alCopilotC', 'alLaunchPartialC', 'alMixedC',
                             'alZeroUnconfirmed', 'alZeroObserved', 'alZeroMeasured', 'alZeroPartial', 'alZeroDeadPipeline')
        $gridText = Get-GridCopyText
        $eol = "`n"
        if ($gridText.Contains("`r`n")) { $eol = "`r`n" }
        $unloadedTrait = @'
        alProbeUnloaded = @{ _TenantData = @('AuditLogData')
                             _Tenant = @{ AuditLogLoaded = $false; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                          AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $true
                                          AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                          AuditLogProfile = @{ 'testuser@contoso.com' = @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 5; CopilotPrompts = 7; CopilotPromptsVerified = $true } }
                                          AuditLogFamilies = @{
                                              powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                              flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                              copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
'@
        $unloadedTrait = ($unloadedTrait -replace "\r?\n", $eol)
        $unloadedShape = "        nonGuestNoActAlProbeUnloaded = @('alProbeUnloaded')$eol"
        $traitsAnchor = "    Traits = @{$eol"
        $shapesAnchor = "    Shapes = @{$eol"
        ($gridText.Split(@($traitsAnchor), [System.StringSplitOptions]::None).Count - 1) | Should -Be 1 -Because 'the grid copy is patched at its Traits list'
        ($gridText.Split(@($shapesAnchor), [System.StringSplitOptions]::None).Count - 1) | Should -Be 1 -Because 'the grid copy is patched at its Shapes list'
        $gridText = $gridText.Replace($traitsAnchor, $traitsAnchor + $unloadedTrait + $eol).Replace($shapesAnchor, $shapesAnchor + $unloadedShape)
        $script:apGrid = Join-Path $TestDrive 'audit-probe-grid.psd1'
        [System.IO.File]::WriteAllText($script:apGrid, $gridText, [System.Text.Encoding]::ASCII)

        $script:apShapes = @($script:apTraits | ForEach-Object { 'nonGuestNoActA' + $_.Substring(1) }) + @('nonGuestNoAct', 'nonGuestNoActAlProbeUnloaded')
        $script:apOut = Join-Path $TestDrive 'audit-probe-out'
        $script:apDiff = & $script:apSweep -BaselinePath $script:apTree -CandidatePath $script:apTree -GridPath $script:apGrid -Families 'Enterprise' -PstnData $false `
            -Shapes $script:apShapes -Stacks 'SPE_E3' -OutputDirectory $script:apOut -PassThru
        $script:apRun = Get-Content (Join-Path $script:apOut 'run-candidate.json') -Raw | ConvertFrom-Json
        function script:Get-ApProbe {
            param($Run, [string]$Shape)
            $seat = @($Run.seats | Where-Object { $_.seat -eq "Enterprise/pstn=False/$Shape/SPE_E3" })
            $seat.Count | Should -Be 1 -Because "seat $Shape"
            $rec = @($seat[0].recs | Where-Object { $_.tag -eq 'ZZ_AUDIT_PROBE' })
            $rec.Count | Should -Be 1 -Because "the probe ran on $Shape"
            return [string]$rec[0].category
        }
    }
    It 'runs both trees to a PASS over every seat with no scenario error, the audit-log tenant data applied to every trait seat and to no other' {
        $script:apDiff.invariants.verdict | Should -Be 'PASS'
        $script:apDiff.seatsCompared | Should -Be 20
        $script:apDiff.seatsDiffering | Should -Be 0
        foreach ($side in @('baseline', 'candidate')) {
            $run = Get-Content (Join-Path $script:apOut "run-$side.json") -Raw | ConvertFrom-Json
            $run.scenarioErrors | Should -Be 0 -Because $side
            $run.grid.tenantDataSeats | Should -Be 19 -Because "${side}: the eighteen audit-log traits and the test-only one carry tenant data, nonGuestNoAct carries none"
        }
    }
    It 'stamps <Trait> as <Want> (the stamping ignores confirmation: the unconfirmed trait and its confirmed twin read alike)' -ForEach @(
        @{ Trait = 'alLaunch';          Want = 'launch=3;flow=;agentInt=;agentAuth=;copilotInt=;prompts=' }
        @{ Trait = 'alLaunchC';         Want = 'launch=3;flow=;agentInt=;agentAuth=;copilotInt=;prompts=' }
        @{ Trait = 'alLaunchPartial';   Want = 'launch=3;flow=;agentInt=;agentAuth=;copilotInt=;prompts=' }
        @{ Trait = 'alLaunchPartialC';  Want = 'launch=3;flow=;agentInt=;agentAuth=;copilotInt=;prompts=' }
        @{ Trait = 'alFlow';            Want = 'launch=;flow=2;agentInt=;agentAuth=;copilotInt=;prompts=' }
        @{ Trait = 'alFlowC';           Want = 'launch=;flow=2;agentInt=;agentAuth=;copilotInt=;prompts=' }
        @{ Trait = 'alAgentAuthor';     Want = 'launch=;flow=;agentInt=;agentAuth=1;copilotInt=;prompts=' }
        @{ Trait = 'alAgentAuthorC';    Want = 'launch=;flow=;agentInt=;agentAuth=1;copilotInt=;prompts=' }
        @{ Trait = 'alAgentChat';       Want = 'launch=;flow=;agentInt=4;agentAuth=;copilotInt=;prompts=' }
        @{ Trait = 'alAgentChatC';      Want = 'launch=;flow=;agentInt=4;agentAuth=;copilotInt=;prompts=' }
        @{ Trait = 'alCopilot';         Want = 'launch=;flow=;agentInt=;agentAuth=;copilotInt=5;prompts=' }
        @{ Trait = 'alCopilotC';        Want = 'launch=;flow=;agentInt=;agentAuth=;copilotInt=5;prompts=' }
        @{ Trait = 'alMixedC';          Want = 'launch=3;flow=2;agentInt=;agentAuth=;copilotInt=;prompts=' }
        @{ Trait = 'alZeroMeasured';    Want = 'launch=0;flow=0;agentInt=0;agentAuth=0;copilotInt=0;prompts=' }
        @{ Trait = 'alZeroObserved';    Want = 'launch=;flow=;agentInt=;agentAuth=;copilotInt=;prompts=' }
        @{ Trait = 'alZeroPartial';     Want = 'launch=;flow=;agentInt=;agentAuth=;copilotInt=;prompts=' }
        @{ Trait = 'alZeroDeadPipeline'; Want = 'launch=;flow=;agentInt=;agentAuth=;copilotInt=;prompts=' }
    ) {
        Get-ApProbe $script:apRun ('nonGuestNoActA' + $Trait.Substring(1)) | Should -BeExactly "probe:$Want"
    }
    It 'stamps a measured zero on every count but the prompts when the quiet profile passes the predicate, and leaves the prompts blank (a zero prompt count needs CopilotPromptsVerified)' {
        $probe = Get-ApProbe $script:apRun 'nonGuestNoActAlZeroMeasured'
        $probe | Should -Match 'launch=0;' -Because 'a stamped 0 reads as the digit, a blank as nothing: the two cannot be confused'
        $probe | Should -Not -Match 'launch=;'
        $probe | Should -Match 'prompts=$' -Because 'a quiet profile never carries CopilotPromptsVerified'
    }
    It 'reads NO zero for the quiet profile whose families are not confirmed: every count stays blank although the switch is on and every family was read completely (condition 5 of the absence predicate)' {
        Get-ApProbe $script:apRun 'nonGuestNoActAlZeroUnconfirmed' | Should -BeExactly 'probe:launch=;flow=;agentInt=;agentAuth=;copilotInt=;prompts='
    }
    It 'stamps nothing when the collection is not loaded, whatever the profile holds: a positive in every metric still reads blank everywhere' {
        Get-ApProbe $script:apRun 'nonGuestNoActAlProbeUnloaded' | Should -BeExactly 'probe:launch=;flow=;agentInt=;agentAuth=;copilotInt=;prompts='
    }
    It 'leaves a seat with no audit-log trait unread: its tenant has no AuditLogLoaded key and the function stamps nothing' {
        Get-ApProbe $script:apRun 'nonGuestNoAct' | Should -BeExactly 'probe:launch=;flow=;agentInt=;agentAuth=;copilotInt=;prompts='
    }
    It 'sweeps a tree that has no Set-AuditLogContextFields (a baseline from an older release) without an error, and stamps nothing there' {
        $noFunctionTree = Join-Path $TestDrive 'audit-probe-tree-nofunction'
        Copy-Item -Path $script:apTree -Destination $noFunctionTree -Recurse
        $helpersPath = Join-Path $noFunctionTree 'modules\Helpers.psm1'
        $helpersText = [System.IO.File]::ReadAllText($helpersPath)
        # The export list names the function on a line of its own, and it is the list's last entry or not: drop the entry with the comma that joins it.
        $exportEntry = ",\s*'Set-AuditLogContextFields'(?=\s*[,)])"
        [regex]::Matches($helpersText, $exportEntry).Count | Should -Be 1 -Because 'Helpers exports the function once, and that entry is what this copy removes'
        [System.IO.File]::WriteAllText($helpersPath, [regex]::Replace($helpersText, $exportEntry, ''), [System.Text.UTF8Encoding]::new($false))
        $noFunctionOut = Join-Path $TestDrive 'audit-probe-out-nofunction'
        $diff = & $script:apSweep -BaselinePath $noFunctionTree -CandidatePath $noFunctionTree -GridPath $script:apGrid -Families 'Enterprise' -PstnData $false `
            -Shapes @('nonGuestNoActAlLaunchC') -Stacks 'SPE_E3' -OutputDirectory $noFunctionOut -PassThru
        $diff.invariants.verdict | Should -Be 'PASS'
        $run = Get-Content (Join-Path $noFunctionOut 'run-candidate.json') -Raw | ConvertFrom-Json
        $run.scenarioErrors | Should -Be 0
        Get-ApProbe $run 'nonGuestNoActAlLaunchC' | Should -BeExactly 'probe:launch=;flow=;agentInt=;agentAuth=;copilotInt=;prompts=' -Because 'the tree has no function to stamp with, so the seat keeps the class default; the same shape on the current tree reads launch=3 above'
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the worker builds the Power Apps review shapes as named: the clause state, the Power Platform counts and the seat facts of each, on the card''s stack and on the per app control (2026-10-24, PR 4 of the audit-log lane)' {
    # The review card reads the state of Get-PowerPlatformUseClause (which reads the four Power Platform counts the stamper writes from a seat's audit-log tenant data) and a few facts of the seat.
    # A shape that lost a trait, or a trait whose tenant block lost a key, would still parse and still sweep while the card met a different seat -- so what the worker BUILT is observed the way the
    # Describe on the stamping observes the PR 2 traits: a probe scenario in a scratch tree writes what it finds on the context into the category the run records. The REAL grid: the sixteen review
    # shapes and the plain active member, on the stack that carries the card and on its control. The expectations are the plan's evidence E1 (the clause's states through the real stamper) read off
    # swept seats: a measured 0 is the digit, a count the entry does not hold and an absence nobody can measure is nothing. MeasuredZero is the card's only trigger.
    BeforeAll {
        $blank = 'launch=;flow=;agentInt=;agentAuth=;copilotInt=;msAgent='
        $zeros = 'launch=0;flow=0;agentInt=0;agentAuth=0;copilotInt=0;msAgent=0'
        $member = 'guest=False;shared=False;enabled=True;dormant=False;hold=False;admin=False'
        $script:prCases = @(
            @{ Shape = 'nonGuestActive';                      State = 'Unread';       Human = 'False'; Stamp = $blank; Facts = $member }
            @{ Shape = 'nonGuestActiveAlZeroMeasured';        State = 'MeasuredZero'; Human = 'False'; Stamp = $zeros; Facts = $member }
            @{ Shape = 'nonGuestActiveAlZeroObserved';        State = 'ObservedZero'; Human = 'False'; Stamp = $blank; Facts = $member }
            @{ Shape = 'nonGuestActiveAlZeroUnconfirmed';     State = 'Unread';       Human = 'False'; Stamp = $blank; Facts = $member }
            @{ Shape = 'nonGuestActiveAlZeroPartial';         State = 'ObservedZero'; Human = 'False'; Stamp = $blank; Facts = $member }
            @{ Shape = 'nonGuestActiveAlZeroDeadPipeline';    State = 'Unread';       Human = 'False'; Stamp = $blank; Facts = $member }
            @{ Shape = 'nonGuestActiveAlLaunch';              State = 'Unread';       Human = 'False'; Stamp = 'launch=3;flow=;agentInt=;agentAuth=;copilotInt=;msAgent='; Facts = $member }
            @{ Shape = 'nonGuestActiveAlLaunchC';             State = 'Positive';     Human = 'True';  Stamp = 'launch=3;flow=;agentInt=;agentAuth=;copilotInt=;msAgent='; Facts = $member }
            @{ Shape = 'nonGuestActiveAlFlowC';               State = 'Positive';     Human = 'True';  Stamp = 'launch=;flow=2;agentInt=;agentAuth=;copilotInt=;msAgent='; Facts = $member }
            # THE STUDIO HOLD (2026-10-25, Held in Helpers' metric table): copilot is confirmed, yet a Copilot Studio agent interaction is stamped (agentInt=4) and never read, so this seat
            # reads as the member with no audit data does (Unread, not a person at work). The confirmed path of the same family is the agent-authoring row below (Positive, True).
            @{ Shape = 'nonGuestActiveAlAgentChatC';          State = 'Unread';       Human = 'False'; Stamp = 'launch=;flow=;agentInt=4;agentAuth=;copilotInt=;msAgent='; Facts = $member; Held = $true }
            @{ Shape = 'nonGuestActiveAlAgentAuthorC';        State = 'Positive';     Human = 'True';  Stamp = 'launch=;flow=;agentInt=;agentAuth=1;copilotInt=;msAgent='; Facts = $member }
            @{ Shape = 'nonGuestActiveAlZeroMeasuredCopilot'; State = 'MeasuredZero'; Human = 'True';  Stamp = 'launch=0;flow=0;agentInt=0;agentAuth=0;copilotInt=5;msAgent=0'; Facts = $member }
            @{ Shape = 'nonGuestActiveAlZeroMeasuredMsAgent'; State = 'MeasuredZero'; Human = 'True';  Stamp = 'launch=0;flow=0;agentInt=0;agentAuth=0;copilotInt=0;msAgent=6'; Facts = $member }
            @{ Shape = 'nonGuestSharedMbxAlZeroMeasured';     State = 'MeasuredZero'; Human = 'False'; Stamp = $zeros; Facts = 'guest=False;shared=True;enabled=True;dormant=False;hold=False;admin=False' }
            @{ Shape = 'disabledPlainAlZeroMeasured';         State = 'MeasuredZero'; Human = 'False'; Stamp = $zeros; Facts = 'guest=False;shared=False;enabled=False;dormant=False;hold=False;admin=False' }
            @{ Shape = 'nonGuestDormantHoldAlZeroMeasured';   State = 'MeasuredZero'; Human = 'False'; Stamp = $zeros; Facts = 'guest=False;shared=False;enabled=True;dormant=True;hold=True;admin=False' }
            @{ Shape = 'nonGuestActiveAdminAlZeroMeasured';   State = 'MeasuredZero'; Human = 'False'; Stamp = $zeros; Facts = 'guest=False;shared=False;enabled=True;dormant=False;hold=False;admin=True' }
        )
        $script:prSweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $script:prTree = Join-Path $TestDrive 'power-apps-probe-tree'
        New-Item -ItemType Directory -Path $script:prTree -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'modules') -Destination (Join-Path $script:prTree 'modules') -Recurse
        Copy-Item -Path (Join-Path $script:repoRoot 'scenarios') -Destination (Join-Path $script:prTree 'scenarios') -Recurse
        New-Item -ItemType Directory -Path (Join-Path $script:prTree 'data') -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuData.json') -Destination (Join-Path $script:prTree 'data')
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuPricing.csv') -Destination (Join-Path $script:prTree 'data')
        $probe = @'
@{
    Tag        = 'ZZ_PA_PROBE'
    Category   = 'Sweep Probe'
    Tier       = 3
    Confidence = 'Review'
    Priority   = 999
    Evaluate   = {
        param($ctx, $priorResults, $tenant)
        # One count as the probe records it: an [int] as its digits, the unread '' as nothing, anything else with its type, so a stamped 0, a blank and a
        # stray string or $null can never read alike in the category the run records.
        $cell = {
            param($value)
            if ($value -is [int]) { return [string]$value }
            if ($value -is [string] -and $value -eq '') { return '' }
            if ($null -eq $value) { return 'T:null:' }
            return 'T:' + $value.GetType().Name + ':' + [string]$value
        }
        $clause = Get-PowerPlatformUseClause -Ctx $ctx -Tenant $tenant -Families @('powerapps', 'flow', 'copilot')
        $seen = @(
            'launch='     + (& $cell $ctx.PpAppLaunches)
            'flow='       + (& $cell $ctx.PpFlowAuthoringEvents)
            'agentInt='   + (& $cell $ctx.PpAgentInteractions)
            'agentAuth='  + (& $cell $ctx.PpAgentAuthoringEvents)
            'copilotInt=' + (& $cell $ctx.CopilotInteractions)
            'msAgent='    + (& $cell $ctx.MicrosoftAgentInteractions)
            'state='      + [string]$clause.State
            'human='      + [string](Test-AuditLogHumanUse -Ctx $ctx -Tenant $tenant)
            'guest='      + [string]$ctx.IsGuest
            'shared='     + [string]$ctx.IsSharedMailbox
            'enabled='    + [string]$ctx.IsAccountEnabled
            'dormant='    + [string]$ctx.IsDormant
            'hold='       + [string]$ctx.IsLitigationHold
            'admin='      + [string]$ctx.IsAdmin
            'skus='       + (@($ctx.SkuList) -join ',')
        )
        $rec = [Recommendation]::new()
        $rec.Category = 'probe:' + ($seen -join ';')
        $rec.Text = 'Sweep probe: what the worker built on this seat.'
        return $rec
    }
}
'@
        [System.IO.File]::WriteAllText((Join-Path $script:prTree 'scenarios\999-ZzPowerAppsProbe.ps1'), $probe, [System.Text.Encoding]::ASCII)
        $script:prOut = Join-Path $TestDrive 'power-apps-probe-out'
        $script:prDiff = & $script:prSweep -BaselinePath $script:prTree -CandidatePath $script:prTree -Families 'Enterprise' -PstnData $false `
            -Shapes @($script:prCases | ForEach-Object { $_.Shape }) -Stacks @('SPE_E3+POWERAPPS_PER_USER', 'SPE_E3+POWERAPPS_PER_APP') -OutputDirectory $script:prOut -PassThru
        $script:prRun = Get-Content (Join-Path $script:prOut 'run-candidate.json') -Raw | ConvertFrom-Json
        function script:Get-PrProbe {
            param($Run, [string]$Shape, [string]$Stack)
            $seat = @($Run.seats | Where-Object { $_.seat -eq "Enterprise/pstn=False/$Shape/$Stack" })
            $seat.Count | Should -Be 1 -Because "seat $Shape on $Stack"
            $rec = @($seat[0].recs | Where-Object { $_.tag -eq 'ZZ_PA_PROBE' })
            $rec.Count | Should -Be 1 -Because "the probe ran on $Shape on $Stack"
            return [string]$rec[0].category
        }
    }
    It 'sweeps clean: seventeen shapes on two stacks, built on both trees with no scenario error, the audit-log tenant data applied to the sixteen review shapes and not to the plain active member' {
        $script:prCases.Count | Should -Be 17 -Because 'the sixteen review shapes and the plain active member'
        $script:prDiff.invariants.verdict | Should -Be 'PASS'
        $script:prDiff.seatsCompared | Should -Be 34
        $script:prDiff.seatsDiffering | Should -Be 0
        foreach ($side in @('baseline', 'candidate')) {
            $run = Get-Content (Join-Path $script:prOut "run-$side.json") -Raw | ConvertFrom-Json
            $run.scenarioErrors | Should -Be 0 -Because $side
            $run.grid.tenantDataSeats | Should -Be 32 -Because "${side}: the sixteen review shapes on two stacks carry audit-log tenant data, the plain active member carries none"
        }
    }
    It 'builds every review shape as named on <Stack>: the clause state, the Power Platform counts and the seat facts' -ForEach @(
        @{ Stack = 'SPE_E3+POWERAPPS_PER_USER'; Skus = 'SPE_E3,POWERAPPS_PER_USER' }
        @{ Stack = 'SPE_E3+POWERAPPS_PER_APP';  Skus = 'SPE_E3,POWERAPPS_PER_APP' }
    ) {
        foreach ($case in $script:prCases) {
            $want = "probe:$($case.Stamp);state=$($case.State);human=$($case.Human);$($case.Facts);skus=$Skus"
            $why = "shape $($case.Shape) on $Stack"
            if ($case.ContainsKey('Held')) { $why += ': the Studio hold (2026-10-25) stamps the held Copilot Studio agent interaction and never reads it, so the confirmed seat reads as the member with no audit data does' }
            Get-PrProbe $script:prRun $case.Shape $Stack | Should -BeExactly $want -Because $why
        }
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the default grid reaches 050''s Tier-1 BACKGROUND_SYNC arm on a sign-in 45 days old, and keeps the 10-day seat on the Review arm (2026-10-22)' {
    # 050 books the abandoned-device claim (BACKGROUND_SYNC, Tier 1, the whole AnnualCost) only for a sync-only account whose sign-in on record is neither
    # recent (a fixed 30 days) nor dormant (below the run's -InactiveSignInDays); a sign-in 10 days ago takes the Review / Savings 0 arm above it. The audit-log
    # lane's passive-sync exclusion withdraws exactly this card for a person the log shows at work, so the sweep has to be able to see it. The call logs are
    # on and empty: without them Microsoft 365 E5 is held over its Phone System (audit finding 32). Swept here on the
    # current tree twice (nothing else is compared), over four suites, with the 10-day seat as the control.
    BeforeAll {
        $script:bsOut = Join-Path $TestDrive 'background-sync-grid'
        $script:bsStacks = @('SPE_E3', 'SPE_E5', 'ENTERPRISEPACK', 'SPB')
        $script:bsDiff = & (Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1') -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot `
            -Families 'Enterprise' -PstnData $true `
            -Shapes @('nonGuestOdSync', 'nonGuestOdSyncStale', 'nonGuestOdSyncStaleAlLaunch', 'nonGuestOdSyncStaleSpZero', 'nonGuestOdSyncStaleSpVisits',
                'nonGuestOdSyncStaleSpUnread', 'nonGuestOdSyncSpVisits') -Stacks $script:bsStacks -OutputDirectory $script:bsOut -PassThru
        $script:bsRun = Get-Content (Join-Path $script:bsOut 'run-candidate.json') -Raw | ConvertFrom-Json
        function script:Get-BsSeat { param([string]$Shape, [string]$Stack) @($script:bsRun.seats | Where-Object { $_.shape -eq $Shape -and $_.stack -eq $Stack })[0] }
    }
    It 'sweeps clean: every seat present, no scenario error, the larger threshold applied to the stale-sign-in seats alone' {
        $script:bsDiff.invariants.verdict | Should -Be 'PASS'
        $script:bsDiff.seatsCompared | Should -Be 28
        $script:bsDiff.seatsDiffering | Should -Be 0
        $script:bsRun.scenarioErrors | Should -Be 0
        $script:bsRun.grid.tenantDataSeats | Should -Be 20 -Because 'five stale-sign-in shapes x four stacks carry the seat''s own threshold; the two 10-day shapes carry no tenant data'
    }
    It 'books the abandoned-device claim at the whole AnnualCost, Tier 1, stamped with the licence it claims: <Stack>' -ForEach @(
        @{ Stack = 'SPE_E3' }
        @{ Stack = 'SPE_E5' }
        @{ Stack = 'ENTERPRISEPACK' }
        @{ Stack = 'SPB' }
    ) {
        $seat = Get-BsSeat 'nonGuestOdSyncStale' $Stack
        $rec = @($seat.recs | Where-Object { $_.tag -eq 'BACKGROUND_SYNC' })
        $rec.Count | Should -Be 1
        $rec[0].tier | Should -Be 1
        (ConvertTo-StableDecimal $seat.annual) | Should -BeGreaterThan 0
        (ConvertTo-StableDecimal $rec[0].savings) | Should -Be ((ConvertTo-StableDecimal $seat.annual)) -Because 'the arm books the whole AnnualCost'
        (ConvertTo-StableDecimal $seat.rowSav) | Should -Be ((ConvertTo-StableDecimal $seat.annual)) -Because 'the row is that claim'
        $rec[0].flaggedSkus | Should -BeExactly $Stack -Because 'a Tier-1 whole-licence claim stamps the paid stack it removes'
    }
    It 'CONTROL: the same seat with a sign-in 10 days ago stays on the Review arm (Tier 2, Savings 0): <Stack>' -ForEach @(
        @{ Stack = 'SPE_E3' }
        @{ Stack = 'SPE_E5' }
        @{ Stack = 'ENTERPRISEPACK' }
        @{ Stack = 'SPB' }
    ) {
        $rec = @((Get-BsSeat 'nonGuestOdSync' $Stack).recs | Where-Object { $_.tag -eq 'BACKGROUND_SYNC' })
        $rec.Count | Should -Be 1
        $rec[0].tier | Should -Be 2
        (ConvertTo-StableDecimal $rec[0].savings) | Should -Be 0
        $rec[0].confidence | Should -Be 'Review'
    }
    It 'books a measured-zero SharePoint row at the whole AnnualCost, as it books the seat with no SharePoint row, in different words (audit finding 30): <Stack>' -ForEach @(
        @{ Stack = 'SPE_E3' }
        @{ Stack = 'SPE_E5' }
        @{ Stack = 'ENTERPRISEPACK' }
        @{ Stack = 'SPB' }
    ) {
        $noRow = @((Get-BsSeat 'nonGuestOdSyncStale' $Stack).recs | Where-Object { $_.tag -eq 'BACKGROUND_SYNC' })[0]
        $seat = Get-BsSeat 'nonGuestOdSyncStaleSpZero' $Stack
        $rec = @($seat.recs | Where-Object { $_.tag -eq 'BACKGROUND_SYNC' })
        $rec.Count | Should -Be 1
        $rec[0].tier | Should -Be 1
        (ConvertTo-StableDecimal $rec[0].savings) | Should -Be ((ConvertTo-StableDecimal $seat.annual))
        (ConvertTo-StableDecimal $seat.rowSav) | Should -Be ((ConvertTo-StableDecimal $seat.annual))
        $rec[0].textHash | Should -Not -BeNullOrEmpty
        $rec[0].textHash | Should -Not -BeExactly $noRow.textHash -Because 'the seat with no SharePoint row says SharePoint use could not be verified; the measured zero does not'
    }
    It 'drops the reclaim and books no substitute no-activity removal where the SharePoint row shows visits and shares (audit finding 30): <Stack>' -ForEach @(
        @{ Stack = 'SPE_E3' }
        @{ Stack = 'SPE_E5' }
        @{ Stack = 'ENTERPRISEPACK' }
        @{ Stack = 'SPB' }
    ) {
        foreach ($shape in 'nonGuestOdSyncStaleSpVisits', 'nonGuestOdSyncSpVisits') {
            $seat = Get-BsSeat $shape $Stack
            $seat | Should -Not -BeNullOrEmpty -Because $shape
            @($seat.recs | Where-Object { $_.tag -in 'BACKGROUND_SYNC', 'NO_ACTIVITY' }).Count | Should -Be 0 -Because "$shape on $Stack"
            (ConvertTo-StableDecimal $seat.rowSav) | Should -BeLessThan ((ConvertTo-StableDecimal $seat.annual)) -Because "$shape on $Stack"
        }
    }
    It 'claims nothing where a SharePoint count in the row cannot be read (audit finding 30): <Stack>' -ForEach @(
        @{ Stack = 'SPE_E3' }
        @{ Stack = 'SPE_E5' }
        @{ Stack = 'ENTERPRISEPACK' }
        @{ Stack = 'SPB' }
    ) {
        $rec = @((Get-BsSeat 'nonGuestOdSyncStaleSpUnread' $Stack).recs | Where-Object { $_.tag -eq 'BACKGROUND_SYNC' })
        $rec.Count | Should -Be 1
        $rec[0].tier | Should -Be 2
        $rec[0].confidence | Should -Be 'Review'
        (ConvertTo-StableDecimal $rec[0].savings) | Should -Be 0
    }
    It 'sweeps the unconfirmed audit-log twin exactly as the plain stale seat: stamping a launch no family is confirmed for moves no card (strict D1)' {
        foreach ($stack in $script:bsStacks) {
            $plain = Get-BsSeat 'nonGuestOdSyncStale' $stack
            $twin = Get-BsSeat 'nonGuestOdSyncStaleAlLaunch' $stack
            ($twin.recs | ConvertTo-Json -Depth 4 -Compress) | Should -BeExactly ($plain.recs | ConvertTo-Json -Depth 4 -Compress) -Because $stack
            $twin.rowSav | Should -Be $plain.rowSav -Because $stack
        }
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the F1 plan-off control takes the Power Virtual Agents plan off through the swept tree''s own resolver, per licence, on each of the sixteen source licences, and covers every stack the F1 cards move a seat on (2026-10-24; the EEA F3 spellings 2026-11-02; Microsoft 365 E3 no Teams 2026-11-23)' {
    # Decision D1 of the Copilot intensity (PR 3): a confirmed agent authoring event keeps a seat off Microsoft 365 F1 while the SOURCE licence's Power Virtual Agents
    # plan is live, and an explicit off entry for that licence releases it. The grid's control shape, nonGuestF1FitAlAgentAuthorPvaOffC, switches the plan off on whichever
    # of the sixteen source licences a stack holds. The worker refuses a plan its ServicePlans table does not list on a licence (Q3), so this sweep is the proof that the
    # table and the trait agree on every source -- and that the entry the F1 rule reads is the one the swept tree's OWN SkuInventory helpers built (a map is never injected
    # here). A probe scenario in a scratch tree reads the entry back through Helpers' Get-LoaUserLicenseOffEntry, the reader the F1 rule is specified to use, and writes it
    # into the category the run records (the worker's JSON carries no tenant field). The sweep is the current tree against itself: it asserts what the worker BUILT for
    # the seat and never what a card does with it, so it holds before and after the F1 rule lands. It runs over EVERY stack of the grid, three shapes each (the plain F1-fit
    # seat, which books its F1 card on every source whatever the F1 rule says about authoring, the confirmed authoring seat and the control), so a stack added later that holds
    # a twelfth source licence fails the coverage It at the end.
    BeforeAll {
        $script:pvSweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $script:pvTree = Join-Path $TestDrive 'pva-probe-tree'
        New-Item -ItemType Directory -Path $script:pvTree -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'modules') -Destination (Join-Path $script:pvTree 'modules') -Recurse
        Copy-Item -Path (Join-Path $script:repoRoot 'scenarios') -Destination (Join-Path $script:pvTree 'scenarios') -Recurse
        New-Item -ItemType Directory -Path (Join-Path $script:pvTree 'data') -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuData.json') -Destination (Join-Path $script:pvTree 'data')
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuPricing.csv') -Destination (Join-Path $script:pvTree 'data')
        $probe = @'
@{
    Tag        = 'ZZ_PVA_PROBE'
    Category   = 'Sweep Probe'
    Tier       = 3
    Confidence = 'Review'
    Priority   = 999
    Evaluate   = {
        param($ctx, $priorResults, $tenant)
        # Per held licence the sorted members of its entry in the seat's UserLicenseOffTokensMap (read through Helpers' own reader), and whether a member names
        # the Power Virtual Agents for Office 365 plan; then the seat's flat set, both entitlement flags and EffectiveSkuSet.
        $entry = Get-LoaUserLicenseOffEntry -Ctx $ctx -Tenant $tenant
        $parts = [System.Collections.Generic.List[string]]::new()
        foreach ($sku in @($ctx.SkuList)) {
            if ($null -ne $entry -and $entry.Contains($sku)) {
                $members = @($entry[$sku] | Sort-Object)
                $pvaOff = @($members | Where-Object { $_ -match '^POWER_VIRTUAL_AGENTS_O365' }).Count -gt 0
                $parts.Add("entry[$sku]=" + ($members -join '|') + ";pvaOff[$sku]=" + [string]$pvaOff)
            }
        }
        if ($parts.Count -eq 0) { $parts.Add('entry=none') }
        $flat = ''
        if ($tenant.ContainsKey('UserDisabledPlansMap') -and $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) {
            $flat = (@($tenant.UserDisabledPlansMap[$ctx.UPN]) | Sort-Object) -join '|'
        }
        $seen = @(
            ($parts -join ';')
            'flat=' + $flat
            'hasEx=' + [string]$ctx.HasExchangeEntitlement
            'hasTeams=' + [string]$ctx.HasTeamsEntitlement
            'eff=' + ((@($ctx.EffectiveSkuSet) | Sort-Object) -join ',')
        )
        $rec = [Recommendation]::new()
        $rec.Category = 'probe:' + ($seen -join ' ## ')
        $rec.Text = 'Sweep probe: what the worker built for this seat.'
        return $rec
    }
}
'@
        [System.IO.File]::WriteAllText((Join-Path $script:pvTree 'scenarios\999-ZzPvaProbe.ps1'), $probe, [System.Text.Encoding]::ASCII)
        # EVERY stack of the grid, three shapes each: the plain F1-fit seat, the confirmed authoring seat (its twin) and the control, which takes the plan off.
        $script:pvGrid = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $script:pvOff = $script:pvGrid.Traits['disPvaO365']._DisabledPlans
        $script:pvStacks = @($script:pvGrid.Stacks | ForEach-Object { @{ Key = (@($_) -join '+'); Skus = [string[]]@($_) } })
        $script:pvShapes = @('nonGuestF1Fit', 'nonGuestF1FitDlpClear', 'nonGuestF1FitAlAgentAuthorC', 'nonGuestF1FitAlAgentAuthorPvaOffC')
        $script:pvOut = Join-Path $TestDrive 'pva-probe-out'
        $script:pvDiff = & $script:pvSweep -BaselinePath $script:pvTree -CandidatePath $script:pvTree -Families 'Enterprise' -PstnData $false `
            -Shapes $script:pvShapes -OutputDirectory $script:pvOut -PassThru
        $script:pvRun = Get-Content (Join-Path $script:pvOut 'run-candidate.json') -Raw | ConvertFrom-Json
        $script:pvSeats = @{}
        foreach ($seat in $script:pvRun.seats) { $script:pvSeats["$($seat.shape)|$($seat.stack)"] = $seat }
        function script:Get-PvSeat {
            param([string]$Shape, [string]$Stack)
            $script:pvSeats.ContainsKey("$Shape|$Stack") | Should -BeTrue -Because "seat $Shape on $Stack"
            return $script:pvSeats["$Shape|$Stack"]
        }
        function script:Get-PvExpected {
            # What the worker must build for the control seat of a stack, read off the trait: per held licence the trait lists, in stack order, the entry the probe
            # prints; the plan names the seat ends with, sorted (its flat set and its per-seat list); and whether the stack holds a listed licence at all.
            param([string[]]$Skus)
            $entry = [System.Collections.Generic.List[string]]::new()
            $plans = [System.Collections.Generic.List[string]]::new()
            foreach ($sku in $Skus) {
                if (-not $script:pvOff.ContainsKey($sku)) { continue }
                $members = @($script:pvOff[$sku] | Sort-Object)
                $entry.Add("entry[$sku]=" + ($members -join '|') + ";pvaOff[$sku]=True")
                foreach ($pn in $members) { $plans.Add($pn) }
            }
            $sorted = @($plans | Sort-Object -Unique)
            $entryText = 'entry=none'
            if ($entry.Count -gt 0) { $entryText = $entry -join ';' }
            return @{ Entry = $entryText; Flat = 'flat=' + ($sorted -join '|'); Plans = ($sorted -join ';'); Holds = ($entry.Count -gt 0) }
        }
        function script:Get-PvProbe {
            param($Seat)
            $rec = @($Seat.recs | Where-Object { $_.tag -eq 'ZZ_PVA_PROBE' })
            $rec.Count | Should -Be 1 -Because "the probe ran on $($Seat.seat)"
            $parts = ([string]$rec[0].category).Substring('probe:'.Length) -split ' ## '
            $parts.Count | Should -Be 5 -Because 'the probe writes five fields'
            return @{ Entry = $parts[0]; Flat = $parts[1]; HasEx = $parts[2]; HasTeams = $parts[3]; Eff = $parts[4] }
        }
    }
    It 'sweeps clean with no scenario error over every stack and builds the plan-off maps for exactly the control seats on a stack that holds a source licence' {
        $holding = @($script:pvStacks | Where-Object { (Get-PvExpected $_.Skus).Holds })
        $holding.Count | Should -BeGreaterThan 100 -Because 'non-vacuity: the control takes a plan off on most stacks of the grid (126 on 2026-10-24)'
        $script:pvDiff.invariants.verdict | Should -Be 'PASS'
        $script:pvDiff.seatsCompared | Should -Be ($script:pvShapes.Count * $script:pvStacks.Count) -Because 'four shapes on every stack of the grid'
        $script:pvDiff.seatsDiffering | Should -Be 0
        $script:pvRun.scenarioErrors | Should -Be 0
        $script:pvRun.grid.disabledPlanResolver | Should -Be 'tree' -Because 'the plan is resolved by the swept tree''s own SkuInventory helpers'
        $script:pvRun.grid.licenseOffMapResolver | Should -Be 'tree'
        $script:pvRun.grid.disabledPlanSeats | Should -Be $holding.Count -Because 'only the control on a stack that holds a source licence takes a plan off; its two twins and every stack holding none take nothing off'
        $script:pvRun.grid.licenseOffMapSeats | Should -Be $holding.Count
    }
    It 'puts <Plan> in the entry of <Licence> on <Stack> and in the seat''s flat set, and gives the twin no entry' -ForEach @(
        @{ Licence = 'SPE_F1'; Stack = 'SPE_F1'; Plan = 'POWER_VIRTUAL_AGENTS_O365_F1' }
        @{ Licence = 'DESKLESSPACK'; Stack = 'DESKLESSPACK'; Plan = 'POWER_VIRTUAL_AGENTS_O365_F1' }
        @{ Licence = 'STANDARDPACK'; Stack = 'STANDARDPACK'; Plan = 'POWER_VIRTUAL_AGENTS_O365_P1' }
        @{ Licence = 'O365_BUSINESS_ESSENTIALS'; Stack = 'O365_BUSINESS_ESSENTIALS'; Plan = 'POWER_VIRTUAL_AGENTS_O365_P1' }
        @{ Licence = 'Microsoft_365_Business_Basic_EEA_(no_Teams)'; Stack = 'Microsoft_365_Business_Basic_EEA_(no_Teams)+O365_BUSINESS'; Plan = 'POWER_VIRTUAL_AGENTS_O365_P1' }
        @{ Licence = 'SPE_E3'; Stack = 'SPE_E3'; Plan = 'POWER_VIRTUAL_AGENTS_O365_P2' }
        @{ Licence = 'ENTERPRISEPACK'; Stack = 'ENTERPRISEPACK'; Plan = 'POWER_VIRTUAL_AGENTS_O365_P2' }
        @{ Licence = 'Microsoft_365_E3_(no_Teams)'; Stack = 'Microsoft_365_E3_(no_Teams)+MCOEV+IDENTITY_THREAT_PROTECTION'; Plan = 'POWER_VIRTUAL_AGENTS_O365_P2' }
        @{ Licence = 'Microsoft_365_E5_(no_Teams)'; Stack = 'Microsoft_365_E5_(no_Teams)+Microsoft_Teams_EEA_New'; Plan = 'POWER_VIRTUAL_AGENTS_O365_P3' }
        @{ Licence = 'Office_365_E3_(no_Teams)'; Stack = 'Office_365_E3_(no_Teams)+EMS'; Plan = 'POWER_VIRTUAL_AGENTS_O365_P2' }
        @{ Licence = 'SPE_E5'; Stack = 'SPE_E5'; Plan = 'POWER_VIRTUAL_AGENTS_O365_P3' }
        @{ Licence = 'SPB'; Stack = 'SPB'; Plan = 'POWER_VIRTUAL_AGENTS_O365_P3' }
        @{ Licence = 'Microsoft_365_Business_Premium_(no_Teams)'; Stack = 'Microsoft_365_Business_Premium_(no_Teams)'; Plan = 'POWER_VIRTUAL_AGENTS_O365_P3' }
        @{ Licence = 'Office_365_w/o_Teams_Bundle_Business_Premium'; Stack = 'Office_365_w/o_Teams_Bundle_Business_Premium'; Plan = 'POWER_VIRTUAL_AGENTS_O365_P3' }
        @{ Licence = 'SPE_F1'; Stack = 'SPE_F1+SPE_F5_COMP'; Plan = 'POWER_VIRTUAL_AGENTS_O365_F1' }
        @{ Licence = 'Microsoft_365_F3_EEA_(no_Teams)'; Stack = 'Microsoft_365_F3_EEA_(no_Teams)+EXCHANGESTANDARD'; Plan = 'POWER_VIRTUAL_AGENTS_O365_F1' }
        @{ Licence = 'Office_365_F3_EEA_(no_Teams)'; Stack = 'Office_365_F3_EEA_(no_Teams)+EXCHANGESTANDARD'; Plan = 'POWER_VIRTUAL_AGENTS_O365_F1' }
    ) {
        # The catalogue has no token for the plan, so the tree's per-licence map carries the plan's own name and nothing else; only the licence it was switched off
        # on has an entry (SPE_F5_COMP, held beside SPE_F1, has none; nor does Exchange Online Plan 1 beside an EEA F3 spelling).
        $control = Get-PvSeat 'nonGuestF1FitAlAgentAuthorPvaOffC' $Stack
        $probeOff = Get-PvProbe $control
        $probeOff.Entry | Should -BeExactly "entry[$Licence]=$Plan;pvaOff[$Licence]=True"
        $probeOff.Flat | Should -BeExactly "flat=$Plan"
        $control.disabledPlans | Should -BeExactly $Plan
        (Get-PvProbe (Get-PvSeat 'nonGuestF1FitAlAgentAuthorC' $Stack)).Entry | Should -BeExactly 'entry=none'
    }
    It 'takes the plan off on each source licence a stack holds, in stack order, when it holds two of them' {
        # Business Premium beside Office 365 E3 and Microsoft 365 E5 beside Office 365 E3: two sources, two different plans (P3 and P2), both in the flat set and the per-seat list.
        $control = Get-PvSeat 'nonGuestF1FitAlAgentAuthorPvaOffC' 'SPB+ENTERPRISEPACK'
        $probe = Get-PvProbe $control
        $probe.Entry | Should -BeExactly 'entry[SPB]=POWER_VIRTUAL_AGENTS_O365_P3;pvaOff[SPB]=True;entry[ENTERPRISEPACK]=POWER_VIRTUAL_AGENTS_O365_P2;pvaOff[ENTERPRISEPACK]=True'
        $probe.Flat | Should -BeExactly 'flat=POWER_VIRTUAL_AGENTS_O365_P2|POWER_VIRTUAL_AGENTS_O365_P3'
        $control.disabledPlans | Should -BeExactly 'POWER_VIRTUAL_AGENTS_O365_P2;POWER_VIRTUAL_AGENTS_O365_P3'
        $probe = Get-PvProbe (Get-PvSeat 'nonGuestF1FitAlAgentAuthorPvaOffC' 'SPE_E5+ENTERPRISEPACK')
        $probe.Entry | Should -BeExactly 'entry[SPE_E5]=POWER_VIRTUAL_AGENTS_O365_P3;pvaOff[SPE_E5]=True;entry[ENTERPRISEPACK]=POWER_VIRTUAL_AGENTS_O365_P2;pvaOff[ENTERPRISEPACK]=True'
    }
    It 'builds on every stack exactly the entry the trait lists for the licences the stack holds and nothing on a stack that holds none, and neither twin ever takes a plan off' {
        foreach ($st in $script:pvStacks) {
            $want = Get-PvExpected $st.Skus
            $control = Get-PvSeat 'nonGuestF1FitAlAgentAuthorPvaOffC' $st.Key
            $probe = Get-PvProbe $control
            $probe.Entry | Should -BeExactly $want.Entry -Because $st.Key
            $probe.Flat | Should -BeExactly $want.Flat -Because $st.Key
            if ($want.Holds) { $control.disabledPlans | Should -BeExactly $want.Plans -Because $st.Key }
            else { ([string]$control.disabledPlans).Length | Should -Be 0 -Because "the control sweeps as its twin on $($st.Key), which holds none of the sixteen licences" }
            foreach ($twinShape in @('nonGuestF1Fit', 'nonGuestF1FitAlAgentAuthorC')) {
                $twin = Get-PvSeat $twinShape $st.Key
                (Get-PvProbe $twin).Entry | Should -BeExactly 'entry=none' -Because "$twinShape on $($st.Key) takes no plan off"
                ([string]$twin.disabledPlans).Length | Should -Be 0 -Because "$twinShape on $($st.Key)"
            }
        }
    }
    It 'leaves EffectiveSkuSet and HasExchangeEntitlement exactly as the twin has them on every stack, and HasTeamsEntitlement as the worker''s own rule makes it on a seat with a plan off' {
        # The Base states both entitlement flags true for every seat; on a seat with a plan switched off the worker makes them follow EffectiveSkuSet (SeatSweep.Worker.ps1, "entitlement
        # flags"), so HasTeamsEntitlement needs TEAMS1 in the set. A licence that carries no Teams plan -- the no-Teams spellings -- therefore leaves the control's flag false where its
        # twin keeps the Base's true: the one difference besides the plan itself. No card reads it on these seats (the census of 2026-10-24 found every card, text and row of the control
        # equal to its twin's on all 228 stacks), and the rule is pinned here so that difference is the worker's rule and nothing else.
        $noTeamsHolding = 0
        foreach ($st in $script:pvStacks) {
            $off = Get-PvProbe (Get-PvSeat 'nonGuestF1FitAlAgentAuthorPvaOffC' $st.Key)
            $twin = Get-PvProbe (Get-PvSeat 'nonGuestF1FitAlAgentAuthorC' $st.Key)
            $twin.Eff.Length | Should -BeGreaterThan 'eff='.Length -Because "non-vacuity: the set of $($st.Key) is read"
            $off.Eff | Should -BeExactly $twin.Eff -Because "no catalogue token rides on the plan, so $($st.Key)'s set does not move"
            $off.HasEx | Should -BeExactly $twin.HasEx -Because "the mailbox flag follows the set on a plan-off seat, and the set did not move ($($st.Key))"
            $wantTeams = $twin.HasTeams
            if ((Get-PvExpected $st.Skus).Holds) {
                $twinTeams = [System.Convert]::ToBoolean(($twin.HasTeams -replace '^hasTeams=', ''))
                $teamsInSet = (',' + $twin.Eff.Substring('eff='.Length) + ',').Contains(',TEAMS1,')
                $wantTeams = 'hasTeams=' + [string]($twinTeams -and $teamsInSet)
                if (-not $teamsInSet) { $noTeamsHolding++ }
            }
            $off.HasTeams | Should -BeExactly $wantTeams -Because "the worker ANDs the Base's flag with TEAMS1 in the set on a plan-off seat, and leaves the Base's value elsewhere ($($st.Key))"
        }
        $noTeamsHolding | Should -BeGreaterThan 0 -Because 'non-vacuity: the grid holds licences that carry no Teams plan, the stacks on which the control''s flag differs from its twin''s'
    }
    It 'covers every stack on which the plain F1-fit seat books an F1 card: the licence the card moves the seat from has the plan off in the control' {
        # The plain F1-fit seat books the F1 card of whichever source a stack holds -- 265 on an F3 edition, 081 on Office 365 E1 and Business Basic, 080 on the rest -- and does so
        # whatever the F1 rule says about agent authoring, which it never has (the confirmed authoring twin is the one that rule can move). So the stacks it books on are the stacks the
        # control must release. 080 and 081 stamp the licence they move the seat from in FlaggedSkus; 265 stamps nothing, so its source is the F3 edition the stack holds (265's own list).
        $f1Tags = @('F3_TO_F1', 'FRONTLINE_DOWNGRADE', 'FRONTLINE')
        # 265 resolves a held spelling onto the two F3 editions (held-or-canonical), so its sources are those editions and the two EEA no-Teams spellings that resolve onto them.
        # The EEA ones joined the grid on 2026-11-01 (scenario 205's held-Kiosk stacks) and the control trait on 2026-11-02, so the control must release them like any other source.
        $eeaF3Sources = @('Microsoft_365_F3_EEA_(no_Teams)', 'Office_365_F3_EEA_(no_Teams)')
        $f3Sources = @('DESKLESSPACK', 'SPE_F1') + $eeaF3Sources
        $eeaCovered = [System.Collections.Generic.HashSet[string]]::new()
        $withCard = 0
        $uncovered = [System.Collections.Generic.List[string]]::new()
        foreach ($st in $script:pvStacks) {
            # The complete-read twin of the plain seat: on a tenant with no DLP read the Frontline move is held (audit finding 37).
            $cards = @((Get-PvSeat 'nonGuestF1FitDlpClear' $st.Key).recs | Where-Object { $_.tag -in $f1Tags -and (ConvertTo-StableDecimal $_.savings) -gt 0 })
            if ($cards.Count -eq 0) { continue }
            $withCard++
            $control = Get-PvProbe (Get-PvSeat 'nonGuestF1FitAlAgentAuthorPvaOffC' $st.Key)
            foreach ($card in $cards) {
                $sources = @(([string]$card.flaggedSkus) -split ',' | Where-Object { $_ -ne '' })
                if ($sources.Count -eq 0) { $sources = @($st.Skus | Where-Object { $_ -in $f3Sources }) }
                if ($sources.Count -eq 0) { $uncovered.Add("$($st.Key): $($card.tag) names no source licence") }
                foreach ($source in $sources) {
                    if (-not $control.Entry.Contains("pvaOff[$source]=True")) { $uncovered.Add("$($st.Key): $($card.tag) moves the seat from $source, whose plan the control leaves on") }
                    elseif ($source -in $eeaF3Sources) { [void]$eeaCovered.Add($source) }
                }
            }
        }
        $withCard | Should -BeGreaterThan 100 -Because 'non-vacuity: the plain F1-fit seat books an F1 card on most stacks of the grid (125 on 2026-10-24); a count near zero would mean the F1 cards moved and this check is reading nothing'
        @($eeaCovered | Sort-Object) | Should -Be @($eeaF3Sources | Sort-Object) -Because 'non-vacuity: an F1 card moves a seat from each EEA F3 spelling (the 2026-11-01 held-Kiosk stacks, Plan 1 beside each), and the control releases it there'
        @($uncovered).Count | Should -Be 0 -Because ("the control must release every source the F1 cards move a seat from: " + ($uncovered -join '; '))
    }
}

# ============================================================================================
# 2026-11-03, Lane B (B1): the Intune app-protection evidence reaches the sweep. Scenarios 260 and 255 take Intune away and will read the evidence the collector (EntraCollection's
# Get-IntuneAppProtectionEvidence) builds; the grid gained the worker op _IntuneAppProtection, seven traits and fourteen shapes to put every state of that evidence on a seat that books
# the arm it decides. Four Describes: the grid's own facts, the worker's converter alone, the worker's wiring, and a sweep that observes what the worker built.
# ============================================================================================
Describe 'SeatSweep.Grid.psd1 -- the Intune app-protection evidence traits and shapes (2026-11-03, Lane B, B1)' {
    BeforeAll {
        $script:miGrid = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $script:miUpn = $script:miGrid.Base.UPN
        $script:miOther = 'other.user@contoso.com'
    }
    It 'declares exactly the nine mam traits, each only the _IntuneAppProtection op, and the eighteen shapes that carry them: a base seat plus the one trait the name ends in' {
        $traits = @('mamAbsent', 'mamCovered', 'mamPossible', 'mamUnresolved', 'mamNotCovered', 'mamUnknownScope', 'mamUnknownPaging', 'mamResolvedPartial', 'mamUnresolvedNamed')
        $traits.Count | Should -Be 9 -Because 'the self-check: the list below is the evidence, a name dropped from it is a state unpinned'
        @($script:miGrid.Traits.Keys | Where-Object { $_ -cmatch '^mam[A-Z]' } | Sort-Object) | Should -Be @($traits | Sort-Object) -Because 'exactly these traits, no more and no fewer'
        foreach ($t in $traits) {
            @($script:miGrid.Traits[$t].Keys) | Should -Be @('_IntuneAppProtection') -Because "$t states evidence and sets nothing on the seat or its tenant directly"
            $script:miGrid.Traits[$t]['_IntuneAppProtection'] | Should -BeOfType ([hashtable]) -Because "$t states its evidence as a table of plain data"
        }
        $bases = [ordered]@{ nonGuestActive = @('active'); nonGuestEmailOnly = @('emailOnly') }
        $shapes = [System.Collections.Generic.List[string]]::new()
        foreach ($base in $bases.Keys) {
            foreach ($t in $traits) {
                $name = $base + 'Mam' + $t.Substring(3)
                $script:miGrid.Shapes.ContainsKey($name) | Should -BeTrue -Because "the grid carries shape $name"
                @($script:miGrid.Shapes[$name]) | Should -Be (@($bases[$base]) + $t) -Because "$name is $base plus $t and nothing else"
                $shapes.Add($name)
            }
            @($script:miGrid.Shapes[$base]) | Should -Be @($bases[$base]) -Because "$base itself is the no-trait control of its family (the collector never ran)"
        }
        $shapes.Count | Should -Be 18 -Because 'two base seats, nine states each (seven before the per-account evidence of 2026-11-07)'
        # Lane B (B2): 256's two routes carry two of the states each (the next It pins them)
        $routeShapes = @('nonGuestEmailOnlyHoldMamCovered', 'nonGuestEmailOnlyHoldMamUnknownScope', 'nonGuestEmailOnlyExoUnvMamCovered', 'nonGuestEmailOnlyExoUnvMamUnknownScope')
        @($script:miGrid.Shapes.Keys | Where-Object { $_ -cmatch 'Mam[A-Z]' } | Sort-Object) | Should -Be @(@($shapes) + $routeShapes | Sort-Object) -Because 'no other shape carries a mam trait'
        @($script:miGrid.Shapes.Keys | Where-Object { @($script:miGrid.Shapes[$_]) -match '^mam[A-Z]' }).Count | Should -Be 22
    }
    It 'puts the covered account and the refused read on 256''s two other routes, the hold (Plan 2) and Exchange unverified (the Plan 1 vs Plan 2 comparison), each beside its control without the evidence (2026-11-03, Lane B, B2)' {
        @($script:miGrid.Traits['exoUnverified'].Keys) | Should -Be @('_Tenant') -Because 'the trait sets the seat''s own tenant and nothing on the seat'
        @($script:miGrid.Traits['exoUnverified']['_Tenant'].Keys) | Should -Be @('ExoConnected')
        $script:miGrid.Traits['exoUnverified']['_Tenant'].ExoConnected | Should -BeOfType ([bool])
        $script:miGrid.Traits['exoUnverified']['_Tenant'].ExoConnected | Should -BeFalse -Because 'Test-ExoDataVerified reads a tenant that was not connected as unverified'
        $script:miGrid.Tenant.ExoConnected | Should -BeTrue -Because 'every other seat stays on a connected tenant'
        @($script:miGrid.Traits['hold'].Keys | Sort-Object) | Should -Be @('HoldEvidenceKinds', 'HoldEvidenceState', 'IsLitigationHold') -Because 'the hold of these shapes is a measured litigation hold (audit finding 01)'
        $expected = [ordered]@{
            nonGuestEmailOnlyHold                  = @('emailOnly', 'hold')
            nonGuestEmailOnlyHoldMamCovered        = @('emailOnly', 'hold', 'mamCovered')
            nonGuestEmailOnlyHoldMamUnknownScope   = @('emailOnly', 'hold', 'mamUnknownScope')
            nonGuestEmailOnlyExoUnv                = @('emailOnly', 'exoUnverified')
            nonGuestEmailOnlyExoUnvMamCovered      = @('emailOnly', 'exoUnverified', 'mamCovered')
            nonGuestEmailOnlyExoUnvMamUnknownScope = @('emailOnly', 'exoUnverified', 'mamUnknownScope')
        }
        $expected.Count | Should -Be 6 -Because 'the self-check: two routes, each with its control and two states'
        foreach ($name in $expected.Keys) {
            $script:miGrid.Shapes.ContainsKey($name) | Should -BeTrue -Because "the grid carries shape $name"
            @($script:miGrid.Shapes[$name]) | Should -Be @($expected[$name]) -Because "$name is exactly these traits, in this order"
        }
        @($script:miGrid.Shapes.Keys | Where-Object { @($script:miGrid.Shapes[$_]) -contains 'exoUnverified' } | Sort-Object) |
            Should -Be @('gNoMbxExoNotCollected', 'nonGuestEmailOnlyExoUnv', 'nonGuestEmailOnlyExoUnvMamCovered', 'nonGuestEmailOnlyExoUnvMamUnknownScope') -Because 'no other seat is unverified; gNoMbxExoNotCollected (2026-11-22) is the guest of scenario 125''s classification review on a run without Exchange and holds no licence 256 reads'
    }
    It 'states each trait''s evidence as its name says: the flags, the count, the failure reason, the lists, and who is in which set' {
        # Each row is one state of the collector's result for the Base account. The five fields a reader decides on are required; AllUsers lists the all-users policies as the UPNs each
        # excludes joined with + ('' is a policy that excludes nobody); InCovered / InPossible say whether the Base UPN is in that set. The colleague other.user@contoso.com is in a set
        # wherever the account is NOT, so "in no set" is read off a set that is not empty.
        $facts = @(
            @{ T = 'mamAbsent';        Complete = $true;  Reason = '';             Count = 0; Scope = $true;  Regs = $false; Unread = @();                                              Types = '';                           AllUsers = @();     Covered = @();                    Possible = @();                    InCovered = $false; InPossible = $false }
            @{ T = 'mamCovered';       Complete = $true;  Reason = '';             Count = 1; Scope = $true;  Regs = $true;  Unread = @();                                              Types = 'iosManagedAppProtection=1'; AllUsers = @('');   Covered = @();                    Possible = @();                    InCovered = $false; InPossible = $false }
            @{ T = 'mamPossible';      Complete = $true;  Reason = '';             Count = 1; Scope = $true;  Regs = $true;  Unread = @();                                              Types = 'iosManagedAppProtection=1'; AllUsers = @();     Covered = @($script:miOther);    Possible = @($script:miUpn);      InCovered = $false; InPossible = $true }
            @{ T = 'mamUnresolved';    Complete = $true;  Reason = '';             Count = 1; Scope = $false; Regs = $true;  Unread = @();                                              Types = 'iosManagedAppProtection=1'; AllUsers = @();     Covered = @($script:miOther);    Possible = @();                    InCovered = $false; InPossible = $false; AllExcept = @('') }
            @{ T = 'mamNotCovered';    Complete = $true;  Reason = '';             Count = 1; Scope = $true;  Regs = $true;  Unread = @();                                              Types = 'iosManagedAppProtection=1'; AllUsers = @();     Covered = @($script:miOther);    Possible = @();                    InCovered = $false; InPossible = $false }
            @{ T = 'mamUnknownScope';  Complete = $false; Reason = 'MissingScope'; Count = 0; Scope = $false; Regs = $false; Unread = @('managedAppPolicies', 'windowsManagedAppProtections'); Types = '';                  AllUsers = @();     Covered = @();                    Possible = @();                    InCovered = $false; InPossible = $false }
            @{ T = 'mamUnknownPaging'; Complete = $false; Reason = 'PagingFailure'; Count = 1; Scope = $false;Regs = $true;  Unread = @('managedAppPolicies');                         Types = 'iosManagedAppProtection=1'; AllUsers = @('');   Covered = @();                    Possible = @();                    InCovered = $false; InPossible = $false }
            # Owner 2026-11-07, per account: the read did not finish, and the evidence says whom that leaves open. ResolvedPartial: one all-users policy whose exclusion group failed after
            # naming THIS account (the entry knows it is excluded), so the account is resolved; UnresolvedNamed: a read named THIS account (UnresolvedUpns).
            @{ T = 'mamResolvedPartial'; Complete = $true; Reason = '';            Count = 1; Scope = $false; Regs = $true;  Unread = @();                                              Types = 'iosManagedAppProtection=1'; AllUsers = @();     Covered = @($script:miOther);    Possible = @();                    InCovered = $false; InPossible = $false; AllExcept = @($script:miUpn) }
            @{ T = 'mamUnresolvedNamed'; Complete = $true; Reason = '';            Count = 1; Scope = $false; Regs = $true;  Unread = @();                                              Types = 'iosManagedAppProtection=1'; AllUsers = @();     Covered = @($script:miOther);    Possible = @();                    InCovered = $false; InPossible = $false; UnresolvedNamedSelf = $true }
        )
        $facts.Count | Should -Be 9
        foreach ($f in $facts) {
            $p = $script:miGrid.Traits[$f.T]['_IntuneAppProtection']
            $why = "trait $($f.T)"
            foreach ($flag in @('Loaded', 'Complete', 'ScopeComplete')) { $p[$flag] | Should -BeOfType ([bool]) -Because "$why states $flag as a real boolean (a reader accepts nothing else as a statement)" }
            $p.Loaded | Should -BeTrue -Because "${why}: the collector ran, whatever happened (an unknown is never 'not run')"
            $p.Complete | Should -Be $f.Complete -Because $why
            $p.ScopeComplete | Should -Be $f.Scope -Because $why
            $p.FailureReason | Should -BeOfType ([string]) -Because $why
            $p.FailureReason | Should -BeExactly $f.Reason -Because $why
            $p.PolicyCount | Should -BeOfType ([int]) -Because "$why states the count as a number"
            $p.PolicyCount | Should -Be $f.Count -Because $why
            if ($p.ContainsKey('RegistrationsRead')) { $p.RegistrationsRead | Should -BeOfType ([bool]) -Because $why; $regs = $p.RegistrationsRead } else { $regs = $false }
            $regs | Should -Be $f.Regs -Because "${why}: registrations are read when at least one policy was observed"
            (@($p['UnreadSources'] | Sort-Object) -join ',') | Should -BeExactly (@($f.Unread | Sort-Object) -join ',') -Because $why
            $types = ''
            if ($p.ContainsKey('TypeCounts')) { $types = (@($p.TypeCounts.Keys | Sort-Object) | ForEach-Object { "$_=$($p.TypeCounts[$_])" }) -join ',' }
            $types | Should -BeExactly $f.Types -Because $why
            $allUsers = @()
            if ($p.ContainsKey('AllUsersPolicyExclusions')) { $allUsers = @($p.AllUsersPolicyExclusions | ForEach-Object { (@($_.ExcludedUpns | Sort-Object)) -join '+' }) }
            $allUsers.Count | Should -Be @($f.AllUsers).Count -Because "${why}: the all-users policies"
            ($allUsers -join ',') | Should -BeExactly (@($f.AllUsers) -join ',') -Because "${why}: what each all-users policy excludes"
            (@($p['CoveredUpns'] | Sort-Object) -join ',') | Should -BeExactly (@($f.Covered) -join ',') -Because $why
            (@($p['PossiblyCoveredUpns'] | Sort-Object) -join ',') | Should -BeExactly (@($f.Possible) -join ',') -Because $why
            (@($p['CoveredUpns']) -contains $script:miUpn) | Should -Be $f.InCovered -Because $why
            (@($p['PossiblyCoveredUpns']) -contains $script:miUpn) | Should -Be $f.InPossible -Because $why
            foreach ($key in @('CoveredUpns', 'PossiblyCoveredUpns', 'UnresolvedUpns')) {
                if ($p.ContainsKey($key)) { foreach ($upn in @($p[$key])) { $upn | Should -BeExactly $upn.ToLowerInvariant() -Because "${why}: $key holds lower-case UPNs, as the collector's sets do" } }
            }
            # the per-account keys: the open policies, each as the UPNs it is known not to reach joined with + ('' knows nothing), and whether a read names the account
            $allExcept = @()
            if ($p.ContainsKey('UnresolvedAllExcept')) { $allExcept = @($p.UnresolvedAllExcept | ForEach-Object { $_.Keys | Should -Be @('KnownNotReached'); (@($_.KnownNotReached | Sort-Object)) -join '+' }) }
            $wantAllExcept = @(); if ($f.ContainsKey('AllExcept')) { $wantAllExcept = @($f.AllExcept) }
            $allExcept.Count | Should -Be $wantAllExcept.Count -Because "${why}: the open policies"
            ($allExcept -join ',') | Should -BeExactly ($wantAllExcept -join ',') -Because "${why}: whom each open policy is known not to reach"
            $named = $false; if ($p.ContainsKey('UnresolvedUpns')) { $named = (@($p.UnresolvedUpns) -contains $script:miUpn) }
            $wantNamed = $false; if ($f.ContainsKey('UnresolvedNamedSelf')) { $wantNamed = $true }
            $named | Should -Be $wantNamed -Because "${why}: whether an unfinished read names the account"
        }
        # The two UNKNOWN states are told apart by what they hold beside the failure: nothing read at all, and a policy that reaches everyone read before a later page failed.
        $script:miGrid.Traits['mamUnknownScope']['_IntuneAppProtection'].PolicyCount | Should -Be 0 -Because 'a refused read observed nothing: a zero count that must not be read as an absence'
        @($script:miGrid.Traits['mamUnknownPaging']['_IntuneAppProtection'].AllUsersPolicyExclusions).Count | Should -Be 1 -Because 'a positive that would cover the account if the incomplete read were taken as complete'
    }
    It 'holds the stacks the Intune controls ride on, and the catalogue still says which of them carry Intune' {
        # The base seats book on these stacks; the controls are the stacks that tell a plain source licence from one beside another Intune provider. SPB and SPE_E3 are the sources; EMS
        # carries Intune (beside Business Premium nothing claims it; beside Microsoft 365 E3 070 books it as a duplicate of the suite, which is why it cannot survive there), Teams Rooms Pro
        # carries Intune in its row but is a device licence (owner ruling 2026-11-21: beside Microsoft 365 E3 it keeps nothing for the person, so the seat reads like E3 alone), and Office 365
        # E3 carries none. Whether a card claims or keeps a licence is the scenarios' business; that the catalogue says
        # Intune is in each of these rows is a fact of the data this pin reads, so a catalogue edit that moves it shows up here.
        $keys = @($script:miGrid.Stacks | ForEach-Object { @($_) -join '+' })
        $controls = @('SPB', 'SPB+EMS', 'SPE_E3', 'SPE_E3+EMS', 'Microsoft_Teams_Rooms_Pro+SPE_E3', 'ENTERPRISEPACK')
        $controls.Count | Should -Be 6
        foreach ($k in $controls) { $keys | Should -Contain $k }
        $catalogue = Get-Content -LiteralPath (Join-Path $script:repoRoot 'data\M365SkuData.json') -Raw | ConvertFrom-Json -AsHashtable
        $rows = $catalogue['suiteIncludes']
        foreach ($sku in @('SPB', 'SPE_E3', 'EMS', 'Microsoft_Teams_Rooms_Pro')) { @($rows[$sku]) | Should -Contain 'INTUNE_A' -Because "$sku carries Intune in the catalogue" }
        @($rows['ENTERPRISEPACK']) | Should -Not -Contain 'INTUNE_A' -Because 'Office 365 E3 carries no Intune: the stack on which 255 has no Intune leg'
        @($rows['ENTERPRISEPACK']).Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the row is read'
    }
}

Describe 'SeatSweep.Worker.ps1 -- ConvertTo-SweepIntuneAppProtection builds the collector''s own result from a trait''s plain data (2026-11-03, Lane B, B1)' {
    # The worker script cannot be dot-sourced (it is a script with a parameter block and a body), so the one function is lifted out by its AST and run alone: it reads nothing of the
    # worker's state. What the function must produce is what EntraCollection's Get-IntuneAppProtectionEvidence returns -- the key set, the types and the empty-tenant values are read off
    # a run of that collector (in a child pwsh), so a change to the collector that the worker does not follow fails here.
    BeforeAll {
        $script:cvGrid = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $script:cvUpn = $script:cvGrid.Base.UPN
        $parseTokens = $null
        $parseErrors = $null
        $workerAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:toolsDir 'SeatSweep.Worker.ps1'), [ref]$parseTokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0 -Because 'the worker must parse for its function to be read'
        $defs = @($workerAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'ConvertTo-SweepIntuneAppProtection' }, $true))
        $defs.Count | Should -Be 1 -Because 'non-vacuity: exactly one definition to lift'
        $script:cvConvert = [scriptblock]::Create("param(`$Plain, `$Trait)`n" + $defs[0].Extent.Text + "`nConvertTo-SweepIntuneAppProtection -Plain `$Plain -Trait `$Trait")
        $script:cvTraits = @('mamAbsent', 'mamCovered', 'mamPossible', 'mamUnresolved', 'mamNotCovered', 'mamUnknownScope', 'mamUnknownPaging', 'mamResolvedPartial', 'mamUnresolvedNamed')
        $script:cvContractKeys = @('Family', 'Loaded', 'Complete', 'FailureReason', 'UnreadSources', 'PolicyCount', 'TypeCounts', 'UnsupportedTypes', 'ScopeComplete', 'AllUsersPolicyExclusions', 'PossibleAllUsersExclusions', 'CoveredUpns', 'PossiblyCoveredUpns', 'UnresolvedUpns', 'UnresolvedAllExcept', 'RegistrationsRead')
        function script:Copy-CvPlain {
            # A deep copy of a plain-data table: a refusal case edits the copy, never the grid's own object.
            param($Value)
            if ($Value -is [hashtable]) { $c = @{}; foreach ($k in $Value.Keys) { $c[$k] = Copy-CvPlain $Value[$k] }; return $c }
            if ($Value -is [array]) { return , @(foreach ($i in $Value) { Copy-CvPlain $i }) }
            return $Value
        }
        function script:ConvertTo-CvText {
            # A value as one string: the keys of every table sorted, every scalar tagged with its type.
            param($Value)
            if ($null -eq $Value) { return 'null' }
            if ($Value -is [System.Collections.IDictionary]) { return '{' + ((@($Value.Keys | Sort-Object) | ForEach-Object { "$_" + ':' + (ConvertTo-CvText -Value $Value[$_]) }) -join ',') + '}' }
            if ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string]) { return '[' + ((@($Value) | ForEach-Object { ConvertTo-CvText -Value $_ }) -join ',') + ']' }
            return $Value.GetType().Name + '=' + [string]$Value
        }
    }
    It 'builds every trait of the grid into exactly the collector''s sixteen keys, each of the collector''s type, with UPN sets that ignore case' {
        foreach ($t in $script:cvTraits) {
            $e = & $script:cvConvert $script:cvGrid.Traits[$t]['_IntuneAppProtection'] $t
            $why = "trait $t"
            $e | Should -BeOfType ([hashtable]) -Because $why
            @($e.Keys | Sort-Object) | Should -Be @($script:cvContractKeys | Sort-Object) -Because "${why}: every key always present, no other"
            $e.Family | Should -BeOfType ([string]); $e.Family | Should -BeExactly 'IntuneAppProtection'
            foreach ($flag in @('Loaded', 'Complete', 'ScopeComplete', 'RegistrationsRead')) { ($e[$flag] -is [bool]) | Should -BeTrue -Because "$why : $flag is a real boolean (a string 'True' or a 1 is not)" }
            ($e.FailureReason -is [string]) | Should -BeTrue -Because $why
            ($e.UnreadSources -is [string[]]) | Should -BeTrue -Because "$why : UnreadSources is a [string[]], also when empty"
            ($e.PolicyCount -is [int]) | Should -BeTrue -Because "$why : PolicyCount is an [int]"
            ($e.TypeCounts -is [hashtable]) | Should -BeTrue -Because $why
            foreach ($name in $e.TypeCounts.Keys) { ($e.TypeCounts[$name] -is [int]) | Should -BeTrue -Because "$why : the count of $name" }
            ($e.UnsupportedTypes -is [string[]]) | Should -BeTrue -Because $why
            ($e.AllUsersPolicyExclusions -is [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]) | Should -BeTrue -Because "$why : one HashSet of exclusions per all-users policy, in a List"
            foreach ($set in @($e.AllUsersPolicyExclusions)) { $set.Comparer.Equals('JUDY@CONTOSO.COM', 'judy@contoso.com') | Should -BeTrue -Because "$why : an exclusion set ignores case" }
            ($e.UnresolvedAllExcept -is [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]) | Should -BeTrue -Because "$why : one HashSet of known-not-reached UPNs per open policy, in a List"
            foreach ($set in @($e.UnresolvedAllExcept)) { $set.Comparer.Equals('JUDY@CONTOSO.COM', 'judy@contoso.com') | Should -BeTrue -Because "$why : an open-policy set ignores case" }
            foreach ($key in @('CoveredUpns', 'PossiblyCoveredUpns', 'UnresolvedUpns')) {
                ($e[$key] -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue -Because "$why : $key is a HashSet[string]"
                $e[$key].Comparer.Equals('JUDY@CONTOSO.COM', 'judy@contoso.com') | Should -BeTrue -Because "$why : $key ignores case, as the collector's sets do"
            }
        }
    }
    It 'builds from mamAbsent exactly what the REAL collector returns for an empty tenant: the same sixteen keys, the same types and comparers, the same values (the collector runs in a child pwsh, its Graph reader answering every list with an empty page)' {
        # The collector is the contract. Its result is read by running it, not by reading its source, so a key, a type or a default it changes -- however the code that builds it is
        # arranged -- fails here until the worker follows. Helpers' Invoke-GraphWithRetry is the one function replaced (inside Helpers, which is where Read-GraphListComplete asks for a page).
        $child = @'
param([Parameter(Mandatory)][string]$Root)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $Root 'modules\Helpers.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\EntraCollection.psm1') -Force -DisableNameChecking
& (Get-Module Helpers) { function script:Invoke-GraphWithRetry { return @{ value = @() } } }
$all = @(Get-IntuneAppProtectionEvidence -IdToUpn @{} *>&1)
$e = @($all | Where-Object { $_ -is [hashtable] })[0]
if ($null -eq $e) { throw 'the collector returned no hashtable' }
$types = [ordered]@{}
foreach ($k in @($e.Keys | Sort-Object)) { $types[$k] = $e[$k].GetType().ToString() }
$comparers = [ordered]@{}
foreach ($k in @('CoveredUpns', 'PossiblyCoveredUpns', 'UnresolvedUpns')) { $comparers[$k] = $e[$k].Comparer.GetType().ToString() + '|' + $e[$k].Comparer.Equals('JUDY@CONTOSO.COM', 'judy@contoso.com') }
$values = [ordered]@{
    Family = $e.Family; Loaded = $e.Loaded; Complete = $e.Complete; FailureReason = $e.FailureReason; PolicyCount = $e.PolicyCount; ScopeComplete = $e.ScopeComplete; RegistrationsRead = $e.RegistrationsRead
    Unread = (@($e.UnreadSources) -join ','); Unsupported = (@($e.UnsupportedTypes) -join ','); TypeCounts = $e.TypeCounts.Count
    AllUsers = $e.AllUsersPolicyExclusions.Count; Covered = $e.CoveredUpns.Count; Possible = $e.PossiblyCoveredUpns.Count; Unresolved = $e.UnresolvedUpns.Count; OpenPolicies = $e.UnresolvedAllExcept.Count
}
'RESULT-JSON:' + ([ordered]@{ types = $types; comparers = $comparers; values = $values } | ConvertTo-Json -Compress -Depth 4)
'@
        $childPath = Join-Path $TestDrive 'real-collector.ps1'
        [System.IO.File]::WriteAllText($childPath, $child, [System.Text.Encoding]::ASCII)
        $output = @(& pwsh -NoProfile -File $childPath -Root $script:repoRoot 2>&1 | ForEach-Object { [string]$_ })
        $line = @($output | Where-Object { $_.StartsWith('RESULT-JSON:') } | Select-Object -Last 1)
        $line.Count | Should -Be 1 -Because ('the real collector ran in the child pwsh; what it printed: ' + ($output -join ' / '))
        $real = $line[0].Substring('RESULT-JSON:'.Length) | ConvertFrom-Json
        $built = & $script:cvConvert $script:cvGrid.Traits['mamAbsent']['_IntuneAppProtection'] 'mamAbsent'
        @($real.types.PSObject.Properties).Count | Should -Be 16 -Because 'non-vacuity: the collector''s sixteen keys'
        @($real.types.PSObject.Properties.Name | Sort-Object) | Should -Be @($built.Keys | Sort-Object) -Because 'the worker builds every key the collector returns, and no other'
        foreach ($key in $built.Keys) { $built[$key].GetType().ToString() | Should -BeExactly $real.types.$key -Because "the type of $key" }
        foreach ($key in @('CoveredUpns', 'PossiblyCoveredUpns', 'UnresolvedUpns')) {
            ($built[$key].Comparer.GetType().ToString() + '|' + $built[$key].Comparer.Equals('JUDY@CONTOSO.COM', 'judy@contoso.com')) | Should -BeExactly $real.comparers.$key -Because "the comparer of $key"
        }
        $builtValues = [ordered]@{
            Family = $built.Family; Loaded = $built.Loaded; Complete = $built.Complete; FailureReason = $built.FailureReason; PolicyCount = $built.PolicyCount; ScopeComplete = $built.ScopeComplete; RegistrationsRead = $built.RegistrationsRead
            Unread = (@($built.UnreadSources) -join ','); Unsupported = (@($built.UnsupportedTypes) -join ','); TypeCounts = $built.TypeCounts.Count
            AllUsers = $built.AllUsersPolicyExclusions.Count; Covered = $built.CoveredUpns.Count; Possible = $built.PossiblyCoveredUpns.Count; Unresolved = $built.UnresolvedUpns.Count; OpenPolicies = $built.UnresolvedAllExcept.Count
        }
        foreach ($key in $builtValues.Keys) { [string]$builtValues[$key] | Should -BeExactly ([string]$real.values.$key) -Because "the value of $key for a complete read of a tenant with no policy" }
    }
    It 'carries each state through: the flags, the count, the reason, the lists, the sets and the exclusion sets come out as the trait states them' {
        $upper = $script:cvUpn.ToUpperInvariant()
        $want = @{
            mamAbsent        = @{ Complete = $true;  Reason = '';             Count = 0; Scope = $true;  Regs = $false; Unread = '';                                              Types = '';                            AllUsers = 0; InCovered = $false; InPossible = $false; CoveredN = 0; PossibleN = 0 }
            mamCovered       = @{ Complete = $true;  Reason = '';             Count = 1; Scope = $true;  Regs = $true;  Unread = '';                                              Types = 'iosManagedAppProtection=1';  AllUsers = 1; InCovered = $false; InPossible = $false; CoveredN = 0; PossibleN = 0 }
            mamPossible      = @{ Complete = $true;  Reason = '';             Count = 1; Scope = $true;  Regs = $true;  Unread = '';                                              Types = 'iosManagedAppProtection=1';  AllUsers = 0; InCovered = $false; InPossible = $true;  CoveredN = 1; PossibleN = 1 }
            mamUnresolved    = @{ Complete = $true;  Reason = '';             Count = 1; Scope = $false; Regs = $true;  Unread = '';                                              Types = 'iosManagedAppProtection=1';  AllUsers = 0; InCovered = $false; InPossible = $false; CoveredN = 1; PossibleN = 0; OpenSets = @('') }
            mamNotCovered    = @{ Complete = $true;  Reason = '';             Count = 1; Scope = $true;  Regs = $true;  Unread = '';                                              Types = 'iosManagedAppProtection=1';  AllUsers = 0; InCovered = $false; InPossible = $false; CoveredN = 1; PossibleN = 0 }
            mamUnknownScope  = @{ Complete = $false; Reason = 'MissingScope'; Count = 0; Scope = $false; Regs = $false; Unread = 'managedAppPolicies,windowsManagedAppProtections'; Types = '';                          AllUsers = 0; InCovered = $false; InPossible = $false; CoveredN = 0; PossibleN = 0 }
            mamUnknownPaging = @{ Complete = $false; Reason = 'PagingFailure'; Count = 1; Scope = $false; Regs = $true;  Unread = 'managedAppPolicies';                         Types = 'iosManagedAppProtection=1';  AllUsers = 1; InCovered = $false; InPossible = $false; CoveredN = 0; PossibleN = 0 }
            mamResolvedPartial = @{ Complete = $true; Reason = '';            Count = 1; Scope = $false; Regs = $true;  Unread = '';                                              Types = 'iosManagedAppProtection=1';  AllUsers = 0; InCovered = $false; InPossible = $false; CoveredN = 1; PossibleN = 0; OpenSets = @($script:cvUpn.ToLowerInvariant()) }
            mamUnresolvedNamed = @{ Complete = $true; Reason = '';            Count = 1; Scope = $false; Regs = $true;  Unread = '';                                              Types = 'iosManagedAppProtection=1';  AllUsers = 0; InCovered = $false; InPossible = $false; CoveredN = 1; PossibleN = 0; Named = $true }
        }
        $want.Count | Should -Be 9
        foreach ($t in $script:cvTraits) {
            $w = $want[$t]
            $e = & $script:cvConvert $script:cvGrid.Traits[$t]['_IntuneAppProtection'] $t
            $why = "trait $t"
            $e.Loaded | Should -BeTrue -Because $why
            $e.Complete | Should -Be $w.Complete -Because $why
            $e.FailureReason | Should -BeExactly $w.Reason -Because $why
            $e.PolicyCount | Should -Be $w.Count -Because $why
            $e.ScopeComplete | Should -Be $w.Scope -Because $why
            $e.RegistrationsRead | Should -Be $w.Regs -Because $why
            (@($e.UnreadSources) -join ',') | Should -BeExactly $w.Unread -Because $why
            (@($e.UnsupportedTypes)).Count | Should -Be 0 -Because $why
            ((@($e.TypeCounts.Keys | Sort-Object) | ForEach-Object { "$_=$($e.TypeCounts[$_])" }) -join ',') | Should -BeExactly $w.Types -Because $why
            $e.AllUsersPolicyExclusions.Count | Should -Be $w.AllUsers -Because $why
            foreach ($set in $e.AllUsersPolicyExclusions) { $set.Count | Should -Be 0 -Because "$why : the all-users policy excludes nobody" }
            $e.CoveredUpns.Contains($upper) | Should -Be $w.InCovered -Because "$why : membership ignores case, so the Base UPN in capitals is read"
            $e.PossiblyCoveredUpns.Contains($upper) | Should -Be $w.InPossible -Because $why
            $e.CoveredUpns.Count | Should -Be $w.CoveredN -Because $why
            $e.PossiblyCoveredUpns.Count | Should -Be $w.PossibleN -Because $why
            # the per-account keys: the open policies (one set each, joined with + ; '' knows nothing) and whether a read names the account (membership ignores case)
            $wantSets = @(); if ($w.ContainsKey('OpenSets')) { $wantSets = @($w.OpenSets) }
            $e.UnresolvedAllExcept.Count | Should -Be $wantSets.Count -Because "${why}: the open policies"
            (@($e.UnresolvedAllExcept | ForEach-Object { (@($_ | Sort-Object)) -join '+' }) -join ',') | Should -BeExactly ($wantSets -join ',') -Because "${why}: whom each open policy is known not to reach"
            $wantNamed = $false; if ($w.ContainsKey('Named')) { $wantNamed = $true }
            $e.UnresolvedUpns.Contains($upper) | Should -Be $wantNamed -Because "${why}: whether an unfinished read names the account"
            $e.UnresolvedUpns.Count | Should -Be ([int]$wantNamed) -Because $why
        }
    }
    It 'trims and lower-cases the UPNs it is given, keeps an exclusion set per all-users policy, and ignores case when it is asked about them' {
        $plain = Copy-CvPlain $script:cvGrid.Traits['mamCovered']['_IntuneAppProtection']
        $plain['PolicyCount'] = 2
        $plain['TypeCounts'] = @{ iosManagedAppProtection = 1; androidManagedAppProtection = 1 }
        $plain['CoveredUpns'] = @('  Other.User@Contoso.COM ')
        $plain['PossiblyCoveredUpns'] = @('Maybe.User@contoso.com', 'maybe.user@CONTOSO.com')
        $plain['AllUsersPolicyExclusions'] = @(@{ ExcludedUpns = @() }, @{ ExcludedUpns = @('Left.Out@Contoso.com', ' second@contoso.com') })
        $e = & $script:cvConvert $plain 'probe'
        @($e.CoveredUpns)[0] | Should -BeExactly 'other.user@contoso.com' -Because 'trimmed and lower-cased, as the collector stores them'
        $e.CoveredUpns.Contains('OTHER.USER@CONTOSO.COM') | Should -BeTrue
        $e.PossiblyCoveredUpns.Count | Should -Be 1 -Because 'two spellings of one address are one member of a set that ignores case'
        $e.AllUsersPolicyExclusions.Count | Should -Be 2 -Because 'one set per all-users policy'
        $e.AllUsersPolicyExclusions[0].Count | Should -Be 0 -Because 'the first policy excludes nobody: an empty set, not a missing one'
        @($e.AllUsersPolicyExclusions[1] | Sort-Object) | Should -Be @('left.out@contoso.com', 'second@contoso.com')
        $e.AllUsersPolicyExclusions[1].Contains('LEFT.OUT@CONTOSO.COM') | Should -BeTrue
    }
    It 'builds PossibleAllUsersExclusions typed like AllUsersPolicyExclusions (one case-insensitive set per filtered all-users policy), counts it beside it, and keeps it apart from it' {
        $plain = Copy-CvPlain $script:cvGrid.Traits['mamCovered']['_IntuneAppProtection']
        $plain['PolicyCount'] = 3
        $plain['TypeCounts'] = @{ iosManagedAppProtection = 3 }
        $plain['PossibleAllUsersExclusions'] = @(@{ ExcludedUpns = @() }, @{ ExcludedUpns = @('Left.Out@Contoso.com', ' second@contoso.com') })
        $e = & $script:cvConvert $plain 'probe'
        ($e.PossibleAllUsersExclusions -is [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]) | Should -BeTrue
        $e.PossibleAllUsersExclusions.Count | Should -Be 2
        $e.AllUsersPolicyExclusions.Count | Should -Be 1 -Because 'the trait''s own unfiltered all-users policy is not moved by the new key'
        $e.PossibleAllUsersExclusions[0].Count | Should -Be 0 -Because 'an empty set, not a missing one'
        @($e.PossibleAllUsersExclusions[1] | Sort-Object) | Should -Be @('left.out@contoso.com', 'second@contoso.com')
        $e.PossibleAllUsersExclusions[1].Comparer.Equals('LEFT.OUT@CONTOSO.COM', 'left.out@contoso.com') | Should -BeTrue
        $none = & $script:cvConvert $script:cvGrid.Traits['mamCovered']['_IntuneAppProtection'] 'mamCovered'
        $none.PossibleAllUsersExclusions.Count | Should -Be 0 -Because 'a trait that does not state the key has no filtered all-users policy'
        [void]$e.PossibleAllUsersExclusions[0].Add('intruder@contoso.com')
        $again = & $script:cvConvert $plain 'probe'
        $again.PossibleAllUsersExclusions[0].Count | Should -Be 0 -Because 'a fresh object on every call'
    }
    It 'builds fresh objects on every call and leaves the plain form as it found it, so nothing a scenario does to one seat''s evidence reaches the next seat' {
        $plain = $script:cvGrid.Traits['mamCovered']['_IntuneAppProtection']
        $before = ConvertTo-CvText $plain
        $a = & $script:cvConvert $plain 'mamCovered'
        $b = & $script:cvConvert $plain 'mamCovered'
        [void]$a.CoveredUpns.Add('intruder@contoso.com')
        [void]$a.AllUsersPolicyExclusions[0].Add('intruder@contoso.com')
        $a.AllUsersPolicyExclusions.Add([System.Collections.Generic.HashSet[string]]::new())
        $a.TypeCounts['intruder'] = 9
        $a.PolicyCount = 99
        $b.CoveredUpns.Count | Should -Be 0 -Because 'a set of the first result is not a set of the second'
        $b.AllUsersPolicyExclusions.Count | Should -Be 1
        $b.AllUsersPolicyExclusions[0].Count | Should -Be 0
        $b.TypeCounts.ContainsKey('intruder') | Should -BeFalse
        $b.PolicyCount | Should -Be 1
        (ConvertTo-CvText $plain) | Should -BeExactly $before -Because 'the grid''s own table is read, never changed'
    }
    It 'passes a false through as false on every flag, so the orchestrator''s not-run default (Loaded false, Complete false, FailureReason NotRun) can be stated and is never read back as a run' {
        $e = & $script:cvConvert @{ Loaded = $false; Complete = $false; FailureReason = 'NotRun'; PolicyCount = 0; ScopeComplete = $false; RegistrationsRead = $false } 'notRun'
        $e.Loaded | Should -BeFalse -Because 'a collector that did not run is not Loaded'
        $e.Complete | Should -BeFalse
        $e.ScopeComplete | Should -BeFalse
        $e.RegistrationsRead | Should -BeFalse
        $e.FailureReason | Should -BeExactly 'NotRun'
        $e.PolicyCount | Should -Be 0
        # and a true stays true on the flag that sits beside a false one
        $t = & $script:cvConvert @{ Loaded = $true; Complete = $true; FailureReason = ''; PolicyCount = 0; ScopeComplete = $false; RegistrationsRead = $true } 'mixed'
        $t.Loaded | Should -BeTrue
        $t.Complete | Should -BeTrue
        $t.ScopeComplete | Should -BeFalse
        $t.RegistrationsRead | Should -BeTrue
    }
    It 'refuses <Name>, naming the trait and the field' -ForEach @(
        @{ Name = 'a flag stated as the text True';              Set = @{ Loaded = 'True' };                                              Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection.Loaded must be a real" }
        @{ Name = 'a flag stated as a number';                   Set = @{ Complete = 1 };                                                 Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection.Complete must be a real" }
        @{ Name = 'a flag stated as nothing';                    Set = @{ ScopeComplete = $null };                                        Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection.ScopeComplete must be a real" }
        @{ Name = 'an optional flag stated as text';             Set = @{ RegistrationsRead = 'yes' };                                    Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection.RegistrationsRead must be a real" }
        @{ Name = 'a count stated as text';                      Set = @{ PolicyCount = '1' };                                            Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection.PolicyCount must be a whole number" }
        @{ Name = 'a negative count';                            Set = @{ PolicyCount = -1 };                                             Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection.PolicyCount must be a whole number" }
        @{ Name = 'a count with a fraction';                     Set = @{ PolicyCount = 1.5 };                                            Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection.PolicyCount must be a whole number" }
        @{ Name = 'a failure reason stated as nothing';          Set = @{ FailureReason = $null };                                        Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection.FailureReason must be text" }
        @{ Name = 'a missing required field';                    Set = @{};                                                               Remove = @('Loaded');        Want = "Trait 'mamCovered': _IntuneAppProtection must state 'Loaded'" }
        @{ Name = 'a field the evidence does not have';          Set = @{ Reachable = @() };                                              Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection names 'Reachable'" }
        @{ Name = 'a complete read that states a failure';       Set = @{ FailureReason = 'MissingScope' };                               Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection is Complete but states" }
        @{ Name = 'a complete read with an unread source';       Set = @{ UnreadSources = @('managedAppPolicies') };                      Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection is Complete but states" }
        @{ Name = 'an incomplete read that states no reason';    Set = @{ Complete = $false };                                            Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection is not Complete, so it must state a FailureReason" }
        @{ Name = 'a complete scope on an incomplete read';      Set = @{ Complete = $false; FailureReason = 'PagingFailure'; UnreadSources = @('managedAppPolicies') }; Remove = @(); Want = "Trait 'mamCovered': _IntuneAppProtection.ScopeComplete cannot be true when Complete is false" }
        @{ Name = 'type counts that do not add up';              Set = @{ PolicyCount = 2 };                                              Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection.TypeCounts adds up to 1, but PolicyCount is 2" }
        @{ Name = 'a type count of zero';                        Set = @{ TypeCounts = @{ iosManagedAppProtection = 0 } };                Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection.TypeCounts must map a type name" }
        @{ Name = 'type counts that are not a table';            Set = @{ TypeCounts = @('iosManagedAppProtection') };                    Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection.TypeCounts must be a table" }
        @{ Name = 'more all-users policies than policies';       Set = @{ PolicyCount = 0; TypeCounts = @{} };                            Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection states more all-users policies (1) than policies (0)" }
        @{ Name = 'an unread list stated as text';               Set = @{ Complete = $false; FailureReason = 'Error'; UnreadSources = 'managedAppPolicies' }; Remove = @(); Want = "Trait 'mamCovered': _IntuneAppProtection.UnreadSources must be an array of text" }
        @{ Name = 'a UPN list holding a blank entry';            Set = @{ CoveredUpns = @('a@contoso.com', '  ') };                       Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection.CoveredUpns holds an entry that is not text, or is blank" }
        @{ Name = 'a UPN list holding a number';                 Set = @{ PossiblyCoveredUpns = @(7) };                                   Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection.PossiblyCoveredUpns holds an entry that is not text, or is blank" }
        @{ Name = 'an all-users entry that is not a table';      Set = @{ AllUsersPolicyExclusions = @('a@contoso.com') };                Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection.AllUsersPolicyExclusions holds an entry that is not" }
        @{ Name = 'an all-users entry with another key';         Set = @{ AllUsersPolicyExclusions = @(@{ ExcludedUpns = @(); Name = 'x' }) }; Remove = @();           Want = "Trait 'mamCovered': _IntuneAppProtection.AllUsersPolicyExclusions holds an entry that is not" }
        @{ Name = 'an all-users entry whose exclusions are text'; Set = @{ AllUsersPolicyExclusions = @(@{ ExcludedUpns = 'a@contoso.com' }) }; Remove = @();      Want = "Trait 'mamCovered': _IntuneAppProtection.AllUsersPolicyExclusions.ExcludedUpns must be an array of text" }
        @{ Name = 'a filtered all-users entry that is not a table'; Set = @{ PossibleAllUsersExclusions = @('a@contoso.com') };               Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection.PossibleAllUsersExclusions holds an entry that is not" }
        @{ Name = 'a filtered all-users entry with another key';    Set = @{ PossibleAllUsersExclusions = @(@{ ExcludedUpns = @(); Name = 'x' }) }; Remove = @();           Want = "Trait 'mamCovered': _IntuneAppProtection.PossibleAllUsersExclusions holds an entry that is not" }
        @{ Name = 'a filtered all-users entry whose exclusions are text'; Set = @{ PossibleAllUsersExclusions = @(@{ ExcludedUpns = 'a@contoso.com' }) }; Remove = @(); Want = "Trait 'mamCovered': _IntuneAppProtection.PossibleAllUsersExclusions.ExcludedUpns must be an array of text" }
        @{ Name = 'filtered all-users policies stated as text';     Set = @{ PossibleAllUsersExclusions = 'x' };                               Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection.PossibleAllUsersExclusions must be an array of" }
        @{ Name = 'all-users policies (both kinds) beyond the policy count'; Set = @{ PolicyCount = 1; PossibleAllUsersExclusions = @(@{ ExcludedUpns = @() }) }; Remove = @(); Want = "Trait 'mamCovered': _IntuneAppProtection states more all-users policies (2) than policies (1)" }
        # the per-account keys (owner 2026-11-07)
        @{ Name = 'an unresolved account beside a complete scope';  Set = @{ UnresolvedUpns = @('a@contoso.com') };                  Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection states unresolved accounts or policies, so ScopeComplete must be false" }
        @{ Name = 'an open policy beside a complete scope';         Set = @{ UnresolvedAllExcept = @(@{ KnownNotReached = @() }) };  Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection states unresolved accounts or policies, so ScopeComplete must be false" }
        @{ Name = 'an open-policy entry that is not a table';       Set = @{ ScopeComplete = $false; UnresolvedAllExcept = @('a@contoso.com') }; Remove = @();      Want = "Trait 'mamCovered': _IntuneAppProtection.UnresolvedAllExcept holds an entry that is not" }
        @{ Name = 'an open-policy entry with another key';          Set = @{ ScopeComplete = $false; UnresolvedAllExcept = @(@{ KnownNotReached = @(); Name = 'x' }) }; Remove = @(); Want = "Trait 'mamCovered': _IntuneAppProtection.UnresolvedAllExcept holds an entry that is not" }
        @{ Name = 'an open-policy entry whose list is text';        Set = @{ ScopeComplete = $false; UnresolvedAllExcept = @(@{ KnownNotReached = 'a@contoso.com' }) }; Remove = @(); Want = "Trait 'mamCovered': _IntuneAppProtection.UnresolvedAllExcept.KnownNotReached must be an array of text" }
        @{ Name = 'open policies stated as text';                   Set = @{ ScopeComplete = $false; UnresolvedAllExcept = 'x' };    Remove = @();                Want = "Trait 'mamCovered': _IntuneAppProtection.UnresolvedAllExcept must be an array of" }
        @{ Name = 'an unresolved-account list holding a blank';     Set = @{ ScopeComplete = $false; UnresolvedUpns = @('a@contoso.com', ' ') }; Remove = @();      Want = "Trait 'mamCovered': _IntuneAppProtection.UnresolvedUpns holds an entry that is not text, or is blank" }
    ) {
        $plain = Copy-CvPlain $script:cvGrid.Traits['mamCovered']['_IntuneAppProtection']
        foreach ($k in $Set.Keys) { $plain[$k] = $Set[$k] }
        foreach ($k in $Remove) { $plain.Remove($k) }
        $message = $null
        try { & $script:cvConvert $plain 'mamCovered' | Out-Null } catch { $message = "$($_.Exception.Message)" }
        $message | Should -Not -BeNullOrEmpty -Because "$Name must be refused, not swept as something it is not"
        $message | Should -BeLike "$Want*" -Because $Name
    }
    It 'accepts the unrefused forms the grid needs and refuses a table that is not a table' {
        # the controls of the refusal table: the same copy with nothing changed converts, and the minimal form (the five required fields) converts to an empty-handed result
        $plain = Copy-CvPlain $script:cvGrid.Traits['mamCovered']['_IntuneAppProtection']
        { & $script:cvConvert $plain 'mamCovered' | Out-Null } | Should -Not -Throw
        $minimal = @{ Loaded = $true; Complete = $true; FailureReason = ''; PolicyCount = 0; ScopeComplete = $true }
        $e = & $script:cvConvert $minimal 'minimal'
        $e.CoveredUpns.Count | Should -Be 0; $e.PossiblyCoveredUpns.Count | Should -Be 0; $e.AllUsersPolicyExclusions.Count | Should -Be 0
        $e.RegistrationsRead | Should -BeFalse -Because 'read 4 is not attempted on a tenant with no policy, so the optional flag stands for false'
        { & $script:cvConvert 'not a table' 'x' | Out-Null } | Should -Throw
    }
}

Describe 'SeatSweep.Worker.ps1 -- the Intune evidence is put on the tenant in one place, from the converter, when a trait stated it (2026-11-03, Lane B, B1)' {
    BeforeAll {
        $parseTokens = $null
        $parseErrors = $null
        $script:wwAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:toolsDir 'SeatSweep.Worker.ps1'), [ref]$parseTokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0 -Because 'the worker must parse for its calls to be read'
    }
    It 'assigns the tenant key exactly once, from ConvertTo-SweepIntuneAppProtection, behind the test that a trait stated evidence, after the tenant data and before the scenarios run' {
        $assignments = @($script:wwAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq "`$tenant['IntuneAppProtection']" }, $true))
        $assignments.Count | Should -Be 1 -Because 'one place puts the evidence on a tenant; two would be two ways to build it, none would be a trait that does nothing'
        $calls = @($script:wwAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'ConvertTo-SweepIntuneAppProtection' }, $true))
        $calls.Count | Should -Be 1 -Because 'the converter is called once, by the assignment'
        $calls[0].Extent.StartOffset | Should -BeGreaterOrEqual $assignments[0].Right.Extent.StartOffset -Because 'the assigned value IS the converter''s result'
        $calls[0].Extent.EndOffset | Should -BeLessOrEqual $assignments[0].Right.Extent.EndOffset
        @($calls[0].CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] } | ForEach-Object { $_.ParameterName }) | Should -Be @('Plain', 'Trait')
        # The guard: the nearest enclosing if tests that the shape's traits stated evidence, so a seat without one has no key at all (and not a not-run default, a null or an empty table).
        $guard = $assignments[0].Parent
        while ($null -ne $guard -and $guard -isnot [System.Management.Automation.Language.IfStatementAst]) { $guard = $guard.Parent }
        $guard | Should -Not -BeNullOrEmpty -Because 'the assignment is guarded'
        $guard.Clauses[0].Item1.Extent.Text | Should -BeExactly '$null -ne $built.IntuneAppProtection'
        # The place: after the block that applies a trait's tenant data, before the scenarios run, in the same per-seat body.
        $tenantData = @($script:wwAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.IfStatementAst] -and $node.Clauses[0].Item1.Extent.Text -like '*$built.TenantData.Count*' }, $true))
        $tenantData.Count | Should -Be 1 -Because 'non-vacuity: exactly one block applies a seat''s tenant data'
        $guard.Extent.StartOffset | Should -BeGreaterThan $tenantData[0].Extent.EndOffset
        [object]::ReferenceEquals($guard.Parent, $tenantData[0].Parent) | Should -BeTrue -Because 'the guarded assignment sits in the same per-seat body as the tenant data'
        $scenarioRuns = @($script:wwAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Invoke-Scenarios' }, $true))
        $scenarioRuns.Count | Should -Be 1
        $scenarioRuns[0].Extent.StartOffset | Should -BeGreaterThan $guard.Extent.EndOffset -Because 'the scenarios read the key'
    }
    It 'reserves the tenant key to the op: a trait''s _Tenant may not set IntuneAppProtection (the list the other refusals read)' {
        $reserved = @($script:wwAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$tenantOpReservedKeys' -and $node.Operator -eq [System.Management.Automation.Language.TokenKind]::Equals -and $node.Right.Extent.Text.StartsWith('@(') }, $true))
        $reserved.Count | Should -Be 1 -Because 'non-vacuity: the list is found'
        $names = @($reserved[0].Right.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { $_.Value })
        $names | Should -Contain 'IntuneAppProtection' -Because 'the worker builds the key itself, from the op'
        foreach ($older in @('SkuData', 'TenantFamily', 'AvailableData', 'Lookups', 'UserDisabledPlansMap', 'UserLicenseOffTokensMap')) { $names | Should -Contain $older -Because 'append-only: an older reservation stays' }
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the worker puts a trait''s Intune app-protection evidence on its own seat''s tenant in the collector''s shape, and a seat without one has no such key (2026-11-03, Lane B, B1)' {
    # A probe scenario in a scratch tree writes what it finds under the tenant key into the category the run records (the worker's JSON carries no tenant field): the type of each of
    # the thirteen keys, then the values. The REAL grid: the fourteen shapes, their two base seats and an audit-log seat that carries tenant data of its own, on Microsoft 365 E3.
    BeforeAll {
        $script:mpSweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $script:mpTree = Join-Path $TestDrive 'mam-probe-tree'
        New-Item -ItemType Directory -Path $script:mpTree -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'modules') -Destination (Join-Path $script:mpTree 'modules') -Recurse
        Copy-Item -Path (Join-Path $script:repoRoot 'scenarios') -Destination (Join-Path $script:mpTree 'scenarios') -Recurse
        New-Item -ItemType Directory -Path (Join-Path $script:mpTree 'data') -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuData.json') -Destination (Join-Path $script:mpTree 'data')
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuPricing.csv') -Destination (Join-Path $script:mpTree 'data')
        $probe = @'
@{
    Tag        = 'ZZ_MAM_PROBE'
    Category   = 'Sweep Probe'
    Tier       = 3
    Confidence = 'Review'
    Priority   = 999
    Evaluate   = {
        param($ctx, $priorResults, $tenant)
        if (-not $tenant.ContainsKey('IntuneAppProtection')) { $seen = 'absent' }
        else {
            $e = $tenant['IntuneAppProtection']
            $order = @('Family', 'Loaded', 'Complete', 'FailureReason', 'UnreadSources', 'PolicyCount', 'TypeCounts', 'UnsupportedTypes', 'ScopeComplete', 'AllUsersPolicyExclusions', 'PossibleAllUsersExclusions', 'CoveredUpns', 'PossiblyCoveredUpns', 'UnresolvedUpns', 'UnresolvedAllExcept', 'RegistrationsRead')
            $types = @(foreach ($k in $order) { $v = $e[$k]; $k + '=' + $(if ($null -eq $v) { 'null' } else { $v.GetType().ToString() }) }) -join ';'
            $upper = $ctx.UPN.ToUpperInvariant()
            $sets = @(@($e.AllUsersPolicyExclusions) | ForEach-Object { (@($_) | Sort-Object) -join '+' }) -join ','
            $openSets = @(@($e.UnresolvedAllExcept) | ForEach-Object { (@($_) | Sort-Object) -join '+' }) -join ','
            $possibleSets = @(@($e.PossibleAllUsersExclusions) | ForEach-Object { (@($_) | Sort-Object) -join '+' }) -join ','
            $values = @(
                'Keys=' + @($e.Keys).Count
                'Loaded=' + $e.Loaded
                'Complete=' + $e.Complete
                'Reason=' + $e.FailureReason
                'Count=' + $e.PolicyCount
                'Scope=' + $e.ScopeComplete
                'Regs=' + $e.RegistrationsRead
                'Unread=' + (@($e.UnreadSources) -join ',')
                'Unsup=' + (@($e.UnsupportedTypes) -join ',')
                'Types=' + ((@($e.TypeCounts.Keys | Sort-Object) | ForEach-Object { $_ + ':' + $e.TypeCounts[$_] }) -join ',')
                'AllUsers=' + $e.AllUsersPolicyExclusions.Count + ':' + $sets
                'PossibleAll=' + $e.PossibleAllUsersExclusions.Count + ':' + $possibleSets
                'Covered=' + $e.CoveredUpns.Count + ':' + $e.CoveredUpns.Contains($upper)
                'Possible=' + $e.PossiblyCoveredUpns.Count + ':' + $e.PossiblyCoveredUpns.Contains($upper)
                'Unres=' + $e.UnresolvedUpns.Count + ':' + $e.UnresolvedUpns.Contains($upper)
                'AllExcept=' + $e.UnresolvedAllExcept.Count + ':' + $openSets
            ) -join ';'
            $seen = 'types:' + $types + '|values:' + $values
        }
        $rec = [Recommendation]::new()
        $rec.Category = 'probe:' + $seen
        $rec.Text = 'Sweep probe: what the worker put on this seat''s tenant under IntuneAppProtection.'
        return $rec
    }
}
'@
        [System.IO.File]::WriteAllText((Join-Path $script:mpTree 'scenarios\999-ZzMamProbe.ps1'), $probe, [System.Text.Encoding]::ASCII)
        $script:mpTraits = @('mamAbsent', 'mamCovered', 'mamPossible', 'mamUnresolved', 'mamNotCovered', 'mamUnknownScope', 'mamUnknownPaging', 'mamResolvedPartial', 'mamUnresolvedNamed')
        $script:mpBases = @('nonGuestActive', 'nonGuestEmailOnly')
        $script:mpWithTrait = @(foreach ($b in $script:mpBases) { foreach ($t in $script:mpTraits) { $b + 'Mam' + $t.Substring(3) } })
        $script:mpWithout = @('nonGuestActive', 'nonGuestEmailOnly', 'nonGuestActiveAlLaunchC')
        $script:mpOut = Join-Path $TestDrive 'mam-probe-out'
        $script:mpDiff = & $script:mpSweep -BaselinePath $script:mpTree -CandidatePath $script:mpTree -Families 'Enterprise' -PstnData $false `
            -Shapes @($script:mpWithTrait + $script:mpWithout) -Stacks 'SPE_E3' -OutputDirectory $script:mpOut -PassThru
        $script:mpRun = Get-Content (Join-Path $script:mpOut 'run-candidate.json') -Raw | ConvertFrom-Json
        $script:mpTypes = [ordered]@{
            Family = 'System.String'; Loaded = 'System.Boolean'; Complete = 'System.Boolean'; FailureReason = 'System.String'; UnreadSources = 'System.String[]'; PolicyCount = 'System.Int32'
            TypeCounts = 'System.Collections.Hashtable'; UnsupportedTypes = 'System.String[]'; ScopeComplete = 'System.Boolean'
            AllUsersPolicyExclusions = 'System.Collections.Generic.List`1[System.Collections.Generic.HashSet`1[System.String]]'
            PossibleAllUsersExclusions = 'System.Collections.Generic.List`1[System.Collections.Generic.HashSet`1[System.String]]'
            CoveredUpns = 'System.Collections.Generic.HashSet`1[System.String]'; PossiblyCoveredUpns = 'System.Collections.Generic.HashSet`1[System.String]'
            UnresolvedUpns = 'System.Collections.Generic.HashSet`1[System.String]'; UnresolvedAllExcept = 'System.Collections.Generic.List`1[System.Collections.Generic.HashSet`1[System.String]]'; RegistrationsRead = 'System.Boolean'
        }
        function script:Get-MpProbe {
            param([string]$Shape)
            $seat = @($script:mpRun.seats | Where-Object { $_.seat -eq "Enterprise/pstn=False/$Shape/SPE_E3" })
            $seat.Count | Should -Be 1 -Because "seat $Shape"
            $rec = @($seat[0].recs | Where-Object { $_.tag -eq 'ZZ_MAM_PROBE' })
            $rec.Count | Should -Be 1 -Because "the probe ran on $Shape"
            return [string]$rec[0].category
        }
    }
    It 'sweeps both sides to a PASS over all twenty-one seats with no scenario error' {
        $script:mpDiff.invariants.verdict | Should -Be 'PASS'
        $script:mpDiff.seatsCompared | Should -Be 21 -Because 'eighteen trait shapes, their two base seats and the audit-log seat'
        $script:mpDiff.seatsDiffering | Should -Be 0
        foreach ($side in @('baseline', 'candidate')) {
            $run = Get-Content (Join-Path $script:mpOut "run-$side.json") -Raw | ConvertFrom-Json
            $run.scenarioErrors | Should -Be 0 -Because $side
        }
    }
    It 'gives <Shape> NO IntuneAppProtection key: a seat without one of the traits is the collector that never ran' -ForEach @(
        @{ Shape = 'nonGuestActive' }, @{ Shape = 'nonGuestEmailOnly' }, @{ Shape = 'nonGuestActiveAlLaunchC' }
    ) {
        Get-MpProbe $Shape | Should -BeExactly 'probe:absent' -Because 'no default, no null and no empty table either: the key is absent, as it is on every tree from before the collector'
    }
    It 'puts the evidence of <Trait> on both of its seats, sixteen keys of the collector''s types, and the facts the trait states' -ForEach @(
        @{ Trait = 'mamAbsent';        Values = 'Keys=16;Loaded=True;Complete=True;Reason=;Count=0;Scope=True;Regs=False;Unread=;Unsup=;Types=;AllUsers=0:;PossibleAll=0:;Covered=0:False;Possible=0:False;Unres=0:False;AllExcept=0:' }
        @{ Trait = 'mamCovered';       Values = 'Keys=16;Loaded=True;Complete=True;Reason=;Count=1;Scope=True;Regs=True;Unread=;Unsup=;Types=iosManagedAppProtection:1;AllUsers=1:;PossibleAll=0:;Covered=0:False;Possible=0:False;Unres=0:False;AllExcept=0:' }
        @{ Trait = 'mamPossible';      Values = 'Keys=16;Loaded=True;Complete=True;Reason=;Count=1;Scope=True;Regs=True;Unread=;Unsup=;Types=iosManagedAppProtection:1;AllUsers=0:;PossibleAll=0:;Covered=1:False;Possible=1:True;Unres=0:False;AllExcept=0:' }
        @{ Trait = 'mamUnresolved';    Values = 'Keys=16;Loaded=True;Complete=True;Reason=;Count=1;Scope=False;Regs=True;Unread=;Unsup=;Types=iosManagedAppProtection:1;AllUsers=0:;PossibleAll=0:;Covered=1:False;Possible=0:False;Unres=0:False;AllExcept=1:' }
        @{ Trait = 'mamNotCovered';    Values = 'Keys=16;Loaded=True;Complete=True;Reason=;Count=1;Scope=True;Regs=True;Unread=;Unsup=;Types=iosManagedAppProtection:1;AllUsers=0:;PossibleAll=0:;Covered=1:False;Possible=0:False;Unres=0:False;AllExcept=0:' }
        @{ Trait = 'mamUnknownScope';  Values = 'Keys=16;Loaded=True;Complete=False;Reason=MissingScope;Count=0;Scope=False;Regs=False;Unread=managedAppPolicies,windowsManagedAppProtections;Unsup=;Types=;AllUsers=0:;PossibleAll=0:;Covered=0:False;Possible=0:False;Unres=0:False;AllExcept=0:' }
        @{ Trait = 'mamResolvedPartial'; Values = 'Keys=16;Loaded=True;Complete=True;Reason=;Count=1;Scope=False;Regs=True;Unread=;Unsup=;Types=iosManagedAppProtection:1;AllUsers=0:;PossibleAll=0:;Covered=1:False;Possible=0:False;Unres=0:False;AllExcept=1:testuser@contoso.com' }
        @{ Trait = 'mamUnresolvedNamed'; Values = 'Keys=16;Loaded=True;Complete=True;Reason=;Count=1;Scope=False;Regs=True;Unread=;Unsup=;Types=iosManagedAppProtection:1;AllUsers=0:;PossibleAll=0:;Covered=1:False;Possible=0:False;Unres=1:True;AllExcept=0:' }
        @{ Trait = 'mamUnknownPaging'; Values = 'Keys=16;Loaded=True;Complete=False;Reason=PagingFailure;Count=1;Scope=False;Regs=True;Unread=managedAppPolicies;Unsup=;Types=iosManagedAppProtection:1;AllUsers=1:;PossibleAll=0:;Covered=0:False;Possible=0:False;Unres=0:False;AllExcept=0:' }
    ) {
        $wantTypes = (@($script:mpTypes.Keys | ForEach-Object { $_ + '=' + $script:mpTypes[$_] })) -join ';'
        foreach ($base in $script:mpBases) {
            $shape = $base + 'Mam' + $Trait.Substring(3)
            Get-MpProbe $shape | Should -BeExactly "probe:types:$wantTypes|values:$Values" -Because "$shape : what the worker built, type by type and value by value"
        }
    }
    It 'refuses <Name>, naming the trait, whichever way the key would otherwise reach the tenant' -ForEach @(
        @{ Name = 'a _Tenant that sets IntuneAppProtection';   Trait = '        zzMamBad = @{ _Tenant = @{ IntuneAppProtection = @{ Loaded = $true } } }';  Want = "Trait 'zzMamBad': _Tenant may not set 'IntuneAppProtection'" }
        @{ Name = 'an op that is not a table of plain data';   Trait = '        zzMamBad = @{ _IntuneAppProtection = $true }';                              Want = "Trait 'zzMamBad': _IntuneAppProtection must be a hashtable" }
        @{ Name = 'evidence that states a flag as text';       Trait = "        zzMamBad = @{ _IntuneAppProtection = @{ Loaded = 'True'; Complete = `$true; FailureReason = ''; PolicyCount = 0; ScopeComplete = `$true } }"; Want = "Trait 'zzMamBad': _IntuneAppProtection.Loaded must be a real" }
    ) {
        $gridText = Get-GridCopyText
        $eol = "`n"
        if ($gridText.Contains("`r`n")) { $eol = "`r`n" }
        $traitsAnchor = "    Traits = @{$eol"
        $shapesAnchor = "    Shapes = @{$eol"
        ($gridText.Split(@($traitsAnchor), [System.StringSplitOptions]::None).Count - 1) | Should -Be 1 -Because 'the grid copy is patched at its Traits list'
        ($gridText.Split(@($shapesAnchor), [System.StringSplitOptions]::None).Count - 1) | Should -Be 1 -Because 'the grid copy is patched at its Shapes list'
        $badGrid = Join-Path $TestDrive ('mam-bad-' + [guid]::NewGuid().ToString('N') + '.psd1')
        [System.IO.File]::WriteAllText($badGrid, $gridText.Replace($traitsAnchor, $traitsAnchor + $Trait + $eol).Replace($shapesAnchor, $shapesAnchor + "        zzMamBadShape = @('zzMamBad')$eol"), [System.Text.Encoding]::ASCII)
        $err = $null
        try {
            & $script:mpSweep -BaselinePath $script:mpTree -CandidatePath $script:mpTree -GridPath $badGrid -Families 'Enterprise' -PstnData $false -Shapes 'zzMamBadShape' -Stacks 'SPE_E3' `
                -OutputDirectory (Join-Path $TestDrive ('mam-bad-out-' + [guid]::NewGuid().ToString('N'))) | Out-Null
        } catch { $err = $_ }
        $err | Should -Not -BeNullOrEmpty -Because $Name
        # The worker's error log wraps the message at the console width; fold those continuations and any colour codes back out before matching.
        $text = ("$err" -replace "\x1b\[[0-9;]*[A-Za-z]", '' -replace '\r?\n\s*\|\s?', ' ' -replace '\s+', ' ')
        $text.Contains($Want) | Should -BeTrue -Because "${Name}: $text"
    }
}

# ============================================================================================
# LANE D (2026-11-03): the seat sweep sees the per-licence assignment-state evidence (the sweep mirror of D2).
# ============================================================================================
Describe 'Seat sweep grid per-licence state traits, shapes and stacks (2026-11-03, Lane D, the per-licence grace window)' {
    # Build-UserContext keeps, per held part number, when THAT licence's own assignment state last changed (ctx.LicenseStateBySku, read against the run's instant ctx.LicenseStateAsOfUtc), and
    # this lane makes the cards of 095, 176 and 178 defer a licence whose own state changed less than the window their check reads ago. The grid reaches it through the worker op _LicenseStates: five traits that
    # put every held licence at one age (a blank date and a future date among them), one that separates the add-ons from the rest, twelve shapes on the two seats the changed arms meet, and
    # the three stacks that hold the add-ons 095 reads and no stack held. A spec that lost its type or a shape that lost a trait would still parse and still sweep, on another seat than the arm
    # needs, so each is pinned exactly.
    BeforeAll {
        $script:lgGrid = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $script:lgTraits = @('licRecent', 'licMid', 'licMature', 'licUnknown', 'licFuture', 'licMixed')
        $script:lgAddOns = @('M365_TEAMS_PREMIUM', 'MCOMEETADV', 'VISIOCLIENT', 'PROJECTPROFESSIONAL', 'PROJECTESSENTIALS', 'VISIOONLINE_PLAN1', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON')
        $script:lgStacks = @($script:lgGrid.Stacks | ForEach-Object { @($_) -join '+' })
    }
    It 'carries the six licence-state traits, each the _LicenseStates op and nothing set on the seat, with the exact spec of each (a number is an age in days, a string is the date text)' {
        $script:lgTraits.Count | Should -Be 6
        @($script:lgGrid.Traits.Keys | Where-Object { $script:lgGrid.Traits[$_].ContainsKey('_LicenseStates') } | Sort-Object) | Should -Be @($script:lgTraits | Sort-Object) -Because 'exactly these six traits carry the op, so no other shape gains a licence-state map'
        $mixed = @{ '*' = 400 }
        foreach ($part in $script:lgAddOns) { $mixed[$part] = 5 }
        $want = [ordered]@{
            licRecent  = @{ '*' = 5 }
            licMid     = @{ '*' = 45 }
            licMature  = @{ '*' = 400 }
            licUnknown = @{ '*' = '' }
            licFuture  = @{ '*' = -3 }
            licMixed   = $mixed
        }
        $want.Count | Should -Be 6
        foreach ($name in $want.Keys) {
            $trait = $script:lgGrid.Traits[$name]
            @($trait.Keys) | Should -Be @('_LicenseStates') -Because "$name is the op and nothing else"
            $table = $trait['_LicenseStates']
            $table | Should -BeOfType ([hashtable]) -Because "$name's table"
            @($table.Keys | Sort-Object) | Should -Be @($want[$name].Keys | Sort-Object) -Because "$name names exactly these part numbers"
            foreach ($key in $want[$name].Keys) {
                $table[$key] | Should -BeOfType $want[$name][$key].GetType() -Because "$name['$key'] keeps its type: a number is an age in days, a string is the lastUpdatedDateTime text ('' is a blank date)"
                $table[$key] | Should -Be $want[$name][$key] -Because "$name['$key']"
            }
        }
    }
    It 'puts each age where the arms'' windows need it: 5 days inside every window, 45 inside the 90-day ones and past the 30-day and 27-day ones, 400 past all of them, and the future date AFTER the run''s instant' {
        # The windows the owner's per-window policy (2026-11-02) gives the lane's arms: 90 days (095's report windows), 30 days (the activation arms) and 27 days (the Power BI arms of 176 and 178).
        $windows = @(27, 30, 90)
        $age = { param($trait) [double]$script:lgGrid.Traits[$trait]['_LicenseStates']['*'] }
        (& $age 'licRecent') | Should -BeLessThan ($windows | Measure-Object -Minimum).Minimum -Because 'licRecent is inside every window'
        (& $age 'licMid') | Should -BeGreaterThan 30 -Because 'licMid is past the 30-day activation window'
        (& $age 'licMid') | Should -BeGreaterThan 27 -Because 'licMid is past the 27-day Power BI window'
        (& $age 'licMid') | Should -BeLessThan 90 -Because 'licMid is inside the 90-day windows'
        (& $age 'licMature') | Should -BeGreaterThan ($windows | Measure-Object -Maximum).Maximum -Because 'licMature is past every window'
        (& $age 'licFuture') | Should -BeLessThan 0 -Because 'a negative age is a date AFTER the run''s instant'
        $script:lgGrid.Traits['licUnknown']['_LicenseStates']['*'] | Should -BeOfType ([string])
        $script:lgGrid.Traits['licUnknown']['_LicenseStates']['*'] | Should -BeExactly '' -Because 'a blank date: the row exists and carries no date'
    }
    It 'builds the twelve licence-state shapes from the two seats the changed arms meet plus the one trait their name ends in, and no other shape names a licence-state trait' {
        $bases = [ordered]@{ nonGuestEmailOnly = @('emailOnly'); nonGuestActivePbiNoEvents = @('active', 'pbiNoEvents') }
        $want = [ordered]@{}
        foreach ($base in $bases.Keys) {
            foreach ($trait in $script:lgTraits) { $want[$base + $trait.Substring(0, 1).ToUpperInvariant() + $trait.Substring(1)] = @($bases[$base]) + $trait }
        }
        $want.Count | Should -Be 12
        foreach ($name in $want.Keys) {
            $script:lgGrid.Shapes.ContainsKey($name) | Should -BeTrue -Because "the grid carries shape $name"
            @($script:lgGrid.Shapes[$name]) | Should -Be @($want[$name]) -Because "$name is its base seat plus the trait its name ends in, in that order"
        }
        foreach ($base in $bases.Keys) { @($script:lgGrid.Shapes[$base]) | Should -Be @($bases[$base]) -Because "$base is the plain twin and stays as it was" }
        $carriers = @($script:lgGrid.Shapes.Keys | Where-Object { @($script:lgGrid.Shapes[$_] | Where-Object { $_ -in $script:lgTraits }).Count -gt 0 } | Sort-Object)
        $carriers | Should -Be @($want.Keys | Sort-Object) -Because 'no other shape carries a licence-state trait, so every other seat sweeps as before'
    }
    It 'holds Microsoft 365 E3 beside Audio Conferencing, Project Plan 3 and Project Online Essentials: three priced part numbers that no other stack holds' {
        $want = @('SPE_E3+MCOMEETADV', 'SPE_E3+PROJECTPROFESSIONAL', 'SPE_E3+PROJECTESSENTIALS')
        $want.Count | Should -Be 3
        foreach ($key in $want) { @($script:lgStacks | Where-Object { $_ -ceq $key }).Count | Should -Be 1 -Because "stack $key is in the grid, once" }
        $prices = @{}
        foreach ($row in (Import-Csv -LiteralPath (Join-Path $script:repoRoot 'data\M365SkuPricing.csv'))) { $prices[[string]$row.SkuPartNumber] = [string]$row.MonthlyPriceEUR }
        foreach ($part in @('MCOMEETADV', 'PROJECTPROFESSIONAL', 'PROJECTESSENTIALS')) {
            $prices.ContainsKey($part) | Should -BeTrue -Because "$part is a priced catalogue part number"
            [decimal]::Parse($prices[$part], [System.Globalization.CultureInfo]::InvariantCulture) | Should -BeGreaterThan 0 -Because "$part is a paid licence"
            @($script:lgStacks | Where-Object { $_ -match "(^|\+)$part(\+|$)" }).Count | Should -Be 1 -Because "only the stack added for $part holds it: before this lane no stack did"
        }
    }
    It 'holds the Premium Per User add-on in four stacks (beside a standalone Pro, beside the full licence, beside both, and beside a Pro-bearing suite), every part number priced and in the catalogue, and licMixed ages the add-on at 5 days and the rest at 400' {
        $want = @('SPE_E3+POWER_BI_PRO+PBI_PREMIUM_PER_USER_ADDON', 'SPE_E3+PBI_PREMIUM_PER_USER+PBI_PREMIUM_PER_USER_ADDON', 'SPE_E3+PBI_PREMIUM_PER_USER+PBI_PREMIUM_PER_USER_ADDON+POWER_BI_PRO', 'SPE_E5+PBI_PREMIUM_PER_USER+PBI_PREMIUM_PER_USER_ADDON')
        $want.Count | Should -Be 4
        foreach ($key in $want) { @($script:lgStacks | Where-Object { $_ -ceq $key }).Count | Should -Be 1 -Because "stack $key is in the grid, once" }
        @($script:lgStacks | Where-Object { $_ -match '(^|\+)PBI_PREMIUM_PER_USER_ADDON(\+|$)' } | Sort-Object) | Should -Be @($want | Sort-Object) -Because 'non-vacuity: these four stacks and no other hold the add-on, so a fifth would need its own pin'
        $names = (Get-Content -LiteralPath (Join-Path $script:repoRoot 'data\M365SkuData.json') -Raw | ConvertFrom-Json).skuFriendlyNames
        $prices = @{}
        foreach ($row in (Import-Csv -LiteralPath (Join-Path $script:repoRoot 'data\M365SkuPricing.csv'))) { $prices[[string]$row.SkuPartNumber] = [string]$row.MonthlyPriceEUR }
        foreach ($part in @('SPE_E3', 'SPE_E5', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON')) {
            $names.PSObject.Properties.Name | Should -Contain $part -Because "$part is a catalogue part number spelling"
            $prices.ContainsKey($part) | Should -BeTrue -Because "$part is priced"
            [decimal]::Parse($prices[$part], [System.Globalization.CultureInfo]::InvariantCulture) | Should -BeGreaterThan 0 -Because "$part is a paid licence"
        }
        $mixed = $script:lgGrid.Traits['licMixed']['_LicenseStates']
        $mixed['PBI_PREMIUM_PER_USER_ADDON'] | Should -BeOfType ([int]) -Because 'the add-on carries an age in days'
        $mixed['PBI_PREMIUM_PER_USER_ADDON'] | Should -Be 5 -Because 'licMixed puts the add-on inside every window'
        $mixed.ContainsKey('POWER_BI_PRO') | Should -BeFalse -Because 'the standalone Pro takes the star age of 400 days: the add-on recent and the Pro mature is the seat 178''s hold-with rule reads'
        $mixed['*'] | Should -Be 400
    }
    It 'names only part numbers that some stack of the grid holds, so a misspelt key cannot quietly cover nothing' {
        $held = @($script:lgGrid.Stacks | ForEach-Object { $_ } | Sort-Object -Unique)
        $named = @($script:lgTraits | ForEach-Object { @($script:lgGrid.Traits[$_]['_LicenseStates'].Keys) } | Where-Object { $_ -ne '*' } | Sort-Object -Unique)
        $named | Should -Be @($script:lgAddOns | Sort-Object) -Because 'non-vacuity: the mixed trait names exactly the eight part numbers of $script:lgAddOns (the Teams Premium, Audio Conferencing, Visio, Project and Premium Per User licences that 095 words as add-ons, and the Premium Per User add-on that 178 holds back); the standalone Pro is read by 176 and 178 too but takes the trait''s ''*'' age of 400 days, so no key names it'
        foreach ($part in $named) { $held | Should -Contain $part -Because "$part is named by a licence-state trait, so a stack must hold it" }
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the worker gives a seat the per-licence state evidence the way Build-UserContext gives it to every user: the rows a trait describes, read by the swept tree''s own Get-LoaLicenseStateEvidence against one instant (2026-11-03, Lane D)' {
    # Build-UserContext fills ctx.LicenseStateBySku (part number -> @{ LastChangeUtc; Quality }) and ctx.LicenseStateAsOfUtc for every user from the licenseAssignmentStates rows. The worker's JSON carries
    # no context field, so what it BUILT is observed the way the audit-log Describe observes the stamping: a probe scenario in a scratch tree writes what it finds on the context into the category the run
    # records. Every date is written as its AGE against the context's own clock, never as an absolute instant: the two workers of a sweep read two different clocks, and an absolute value would make
    # one seat differ between the trees. That is also the property under test -- the ages are exact (the row text is the run's instant less the age, read against that same instant), so the sweep of
    # a tree against itself is a PASS although its two workers' instants differ. The one exception is a date given as TEXT, an absolute instant whose age does depend on the clock: it has a
    # sweep of its own. The REAL grid supplies the twelve shapes and the stacks; a few test-only traits cover what the real ones do not (a date given as text, a lower-case key, two traits
    # merging, a bad spec). The older-tree cases sweep scratch copies of the tree whose Helpers does not export the builder, or whose class does not declare the fields. The parity case runs the
    # REAL Build-UserContext on the same rows in a child pwsh.
    BeforeAll {
        $script:lsSweep = Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1'
        $script:lsAddOns = @('M365_TEAMS_PREMIUM', 'MCOMEETADV', 'VISIOCLIENT', 'PROJECTPROFESSIONAL', 'PROJECTESSENTIALS', 'VISIOONLINE_PLAN1', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON')
        $script:lsStacks = @('SPE_E3+POWER_BI_PRO+PBI_PREMIUM_PER_USER', 'SPE_E3+MCOMEETADV', 'SPE_E3')
        $script:lsLicShapes = @('nonGuestEmailOnlyLicRecent', 'nonGuestEmailOnlyLicMid', 'nonGuestEmailOnlyLicMature', 'nonGuestEmailOnlyLicUnknown', 'nonGuestEmailOnlyLicFuture', 'nonGuestEmailOnlyLicMixed',
            'nonGuestActivePbiNoEventsLicRecent', 'nonGuestActivePbiNoEventsLicMid', 'nonGuestActivePbiNoEventsLicMature', 'nonGuestActivePbiNoEventsLicUnknown', 'nonGuestActivePbiNoEventsLicFuture', 'nonGuestActivePbiNoEventsLicMixed')
        $script:lsProbeText = @'
@{
    Tag        = 'ZZ_LICSTATE_PROBE'
    Category   = 'Sweep Probe'
    Tier       = 3
    Confidence = 'Review'
    Priority   = 999
    Evaluate   = {
        param($ctx, $priorResults, $tenant)
        # What the worker put on the context, as text the run records in the rec's category. Every date is its AGE against the context's own clock, in ticks: an absolute instant
        # would differ between the two workers of a sweep, which read two clocks.
        $mapProperty = $ctx.PSObject.Properties['LicenseStateBySku']
        $clockProperty = $ctx.PSObject.Properties['LicenseStateAsOfUtc']
        $clock = $null
        if ($clockProperty) { $clock = $clockProperty.Value }
        $clockSet = $clock -is [datetime]
        $clockKind = ''
        if ($clockSet) { $clockKind = [string]$clock.Kind }
        $entries = [ordered]@{}
        if ($mapProperty -and $mapProperty.Value -is [System.Collections.IDictionary]) {
            foreach ($key in @($mapProperty.Value.Keys | Sort-Object)) {
                $entry = $mapProperty.Value[$key]
                $ageTicks = $null
                $dateKind = ''
                if ($clockSet -and $entry['LastChangeUtc'] -is [datetime]) {
                    $ageTicks = $clock.Ticks - $entry['LastChangeUtc'].Ticks
                    $dateKind = [string]$entry['LastChangeUtc'].Kind
                }
                $entries[[string]$key] = [ordered]@{ quality = [string]$entry['Quality']; ageTicks = $ageTicks; dateKind = $dateKind; fields = (@($entry.Keys | Sort-Object) -join ',') }
            }
        }
        $seen = [ordered]@{ mapProperty = [bool]$mapProperty; clockProperty = [bool]$clockProperty; clockSet = $clockSet; clockKind = $clockKind; map = $entries }
        $rec = [Recommendation]::new()
        $rec.Category = 'licprobe:' + ($seen | ConvertTo-Json -Depth 6 -Compress)
        $rec.Text = 'Sweep probe: the licence-state evidence on this seat.'
        return $rec
    }
}
'@
        function script:New-LsTree {
            # A copy of the current tree's modules, scenarios and catalogue files plus the probe scenario. -DropExport takes the evidence builder out of Helpers' export list (a tree from before
            # this lane); -DropClassFields takes the two properties out of the copy's [UserContext] (a class from before the fields).
            param([Parameter(Mandatory)][string]$Name, [switch]$DropExport, [switch]$DropClassFields)
            $root = Join-Path $TestDrive $Name
            New-Item -ItemType Directory -Path $root -Force | Out-Null
            foreach ($sub in @('modules', 'scenarios')) { Copy-Item -Path (Join-Path $script:repoRoot $sub) -Destination (Join-Path $root $sub) -Recurse }
            New-Item -ItemType Directory -Path (Join-Path $root 'data') -Force | Out-Null
            foreach ($file in @('M365SkuData.json', 'M365SkuPricing.csv')) { Copy-Item -Path (Join-Path $script:repoRoot "data\$file") -Destination (Join-Path $root 'data') }
            [System.IO.File]::WriteAllText((Join-Path $root 'scenarios\999-ZzLicStateProbe.ps1'), $script:lsProbeText, [System.Text.Encoding]::ASCII)
            if ($DropExport) {
                $helpersPath = Join-Path $root 'modules\Helpers.psm1'
                $text = [System.IO.File]::ReadAllText($helpersPath)
                $exportLine = "(?m)^[ \t]*'Get-LoaLicenseStateEvidence',?[ \t]*\r?\n"
                [regex]::Matches($text, $exportLine).Count | Should -Be 1 -Because 'Helpers exports the builder on a line of its own, which this copy removes'
                [System.IO.File]::WriteAllText($helpersPath, [regex]::Replace($text, $exportLine, ''), [System.Text.UTF8Encoding]::new($false))
            }
            if ($DropClassFields) {
                $classesPath = Join-Path $root 'modules\Classes.psm1'
                $text = [System.IO.File]::ReadAllText($classesPath)
                foreach ($field in @('(?m)^[ \t]*\[hashtable\]\$LicenseStateBySku\b[^\r\n]*\r?\n', '(?m)^[ \t]*\[object\]\$LicenseStateAsOfUtc\b[^\r\n]*\r?\n')) {
                    [regex]::Matches($text, $field).Count | Should -Be 1 -Because "the class declares the field on a line of its own, which this copy removes: $field"
                    $text = [regex]::Replace($text, $field, '')
                }
                [System.IO.File]::WriteAllText($classesPath, $text, [System.Text.UTF8Encoding]::new($false))
            }
            return $root
        }
        function script:Get-LsProbe {
            # The probe's record of one seat of a run, as a hashtable.
            param($Run, [string]$Shape, [string]$Stack)
            $seat = @($Run.seats | Where-Object { $_.seat -eq "Enterprise/pstn=False/$Shape/$Stack" })
            $seat.Count | Should -Be 1 -Because "the run holds seat $Shape on $Stack"
            $rec = @($seat[0].recs | Where-Object { $_.tag -eq 'ZZ_LICSTATE_PROBE' })
            $rec.Count | Should -Be 1 -Because "the probe ran on $Shape on $Stack"
            ([string]$rec[0].category).StartsWith('licprobe:') | Should -BeTrue -Because 'the probe writes its record into the category'
            return (([string]$rec[0].category).Substring('licprobe:'.Length) | ConvertFrom-Json -AsHashtable)
        }
        function script:Get-LsSpecs {
            # The spec each licence-state trait puts on each held part number, restated here so the worker is judged against this table and not against itself: a number is an
            # age in days, '' a blank date. The grid's own table is pinned in the Describe on the grid.
            param([string]$Trait, [string[]]$Held)
            $specs = [ordered]@{}
            foreach ($part in $Held) {
                if ($Trait -eq 'licRecent') { $specs[$part] = 5 }
                elseif ($Trait -eq 'licMid') { $specs[$part] = 45 }
                elseif ($Trait -eq 'licMature') { $specs[$part] = 400 }
                elseif ($Trait -eq 'licUnknown') { $specs[$part] = '' }
                elseif ($Trait -eq 'licFuture') { $specs[$part] = -3 }
                elseif ($Trait -eq 'licMixed') { if ($part -in $script:lsAddOns) { $specs[$part] = 5 } else { $specs[$part] = 400 } }
                else { throw "no spec table for trait $Trait" }
            }
            return $specs
        }
        function script:Get-LsWant {
            # What reading a spec must leave: an age in days is Valid and as old as that, a negative age is a date after the run's instant (Future, not believed), a blank date is Missing.
            param($Specs)
            $want = [ordered]@{}
            foreach ($part in $Specs.Keys) {
                $spec = $Specs[$part]
                if ($spec -is [string]) { $want[$part] = @{ Quality = 'Missing'; AgeDays = $null } }
                elseif ($spec -lt 0) { $want[$part] = @{ Quality = 'Future'; AgeDays = $null } }
                else { $want[$part] = @{ Quality = 'Valid'; AgeDays = [int]$spec } }
            }
            return $want
        }
        function script:Assert-LsEntry {
            # One probe entry against one wanted entry. A dated entry's age is the wanted whole days, to the tick; every entry holds the two keys and no others.
            param($Got, $Want, [string]$What)
            $Got | Should -Not -BeNullOrEmpty -Because "$What has an entry"
            [string]$Got.quality | Should -BeExactly $Want.Quality -Because "$What reads $($Want.Quality)"
            [string]$Got.fields | Should -BeExactly 'LastChangeUtc,Quality' -Because "${What}: an entry holds these two keys and no others"
            if ($null -eq $Want.AgeDays) {
                ($null -eq $Got.ageTicks) | Should -BeTrue -Because "$What carries no usable date"
            } else {
                $Got.ageTicks | Should -BeOfType ([long]) -Because "$What carries a date"
                [long]$Got.ageTicks | Should -Be ([long]$Want.AgeDays * [TimeSpan]::TicksPerDay) -Because "$What is $($Want.AgeDays) days old to the tick: the run's instant less the age, read against that instant"
                [string]$Got.dateKind | Should -BeExactly 'Utc' -Because "${What}: the date is an instant of Kind Utc"
            }
        }

        # The real grid plus test-only traits and shapes: a date given as text (an offset, and text that is no date), a lower-case key that covers one licence only, two traits whose tables merge in either
        # order, and the specs the worker must refuse.
        $gridText = Get-GridCopyText
        $eol = "`n"
        if ($gridText.Contains("`r`n")) { $eol = "`r`n" }
        $extraTraits = @'
        licProbeText = @{ _LicenseStates = @{ '*' = '2020-01-02T03:04:05+02:00'; 'MCOMEETADV' = 'not a date' } }
        licProbeCase = @{ _LicenseStates = @{ 'mcomeetadv' = 7 } }
        licProbeA    = @{ _LicenseStates = @{ '*' = 5; 'SPE_E3' = 400 } }
        licProbeB    = @{ _LicenseStates = @{ '*' = 45 } }
        licBadBool   = @{ _LicenseStates = @{ '*' = $true } }
        licBadNull   = @{ _LicenseStates = @{ 'SPE_E3' = $null } }
        licBadTable  = @{ _LicenseStates = @('SPE_E3') }
        licBadRange  = @{ _LicenseStates = @{ '*' = 1e300 } }
        licBadOp     = @{ _LicenseState = @{ '*' = 5 } }
'@
        $extraShapes = @'
        probeLicText  = @('licProbeText')
        probeLicCase  = @('licProbeCase')
        probeLicAB    = @('licProbeA', 'licProbeB')
        probeLicBA    = @('licProbeB', 'licProbeA')
        probeBadBool  = @('licBadBool')
        probeBadNull  = @('licBadNull')
        probeBadTable = @('licBadTable')
        probeBadRange = @('licBadRange')
        probeBadOp    = @('licBadOp')
'@
        $traitsAnchor = "    Traits = @{$eol"
        $shapesAnchor = "    Shapes = @{$eol"
        ($gridText.Split(@($traitsAnchor), [System.StringSplitOptions]::None).Count - 1) | Should -Be 1 -Because 'the grid copy is patched at its Traits list'
        ($gridText.Split(@($shapesAnchor), [System.StringSplitOptions]::None).Count - 1) | Should -Be 1 -Because 'the grid copy is patched at its Shapes list'
        $gridText = $gridText.Replace($traitsAnchor, $traitsAnchor + ($extraTraits -replace "\r?\n", $eol) + $eol).Replace($shapesAnchor, $shapesAnchor + ($extraShapes -replace "\r?\n", $eol) + $eol)
        $script:lsGrid = Join-Path $TestDrive 'licstate-grid.psd1'
        [System.IO.File]::WriteAllText($script:lsGrid, $gridText, [System.Text.Encoding]::ASCII)

        # The current tree, swept against itself on the twelve licence-state shapes, their two plain twins and three test-only shapes, on three stacks: the mixed Power BI stack, the new Audio
        # Conferencing stack and the suite alone. Every date of these shapes is an AGE, so no seat depends on which worker read it.
        $script:lsTree = New-LsTree -Name 'licstate-tree'
        $script:lsShapes = @($script:lsLicShapes) + @('nonGuestEmailOnly', 'nonGuestActivePbiNoEvents', 'probeLicCase', 'probeLicAB', 'probeLicBA')
        $script:lsOut = Join-Path $TestDrive 'licstate-out'
        $script:lsDiff = & $script:lsSweep -BaselinePath $script:lsTree -CandidatePath $script:lsTree -GridPath $script:lsGrid -Families 'Enterprise' -PstnData $false `
            -Shapes $script:lsShapes -Stacks $script:lsStacks -OutputDirectory $script:lsOut -PassThru
        $script:lsRun = Get-Content (Join-Path $script:lsOut 'run-candidate.json') -Raw | ConvertFrom-Json
        $script:lsBaseRun = Get-Content (Join-Path $script:lsOut 'run-baseline.json') -Raw | ConvertFrom-Json
        # A date given as TEXT is an absolute instant, so its age depends on the clock of the worker that reads it and the two workers of a sweep read two clocks: that shape gets a sweep of its
        # own, and its verdict is not asserted (the probe's category is the one thing that differs between its trees, by design).
        $script:lsTextOut = Join-Path $TestDrive 'licstate-text-out'
        $script:lsTextBefore = [datetime]::UtcNow
        $null = & $script:lsSweep -BaselinePath $script:lsTree -CandidatePath $script:lsTree -GridPath $script:lsGrid -Families 'Enterprise' -PstnData $false `
            -Shapes @('probeLicText') -Stacks $script:lsStacks -OutputDirectory $script:lsTextOut -PassThru
        $script:lsTextAfter = [datetime]::UtcNow
        $script:lsTextRun = Get-Content (Join-Path $script:lsTextOut 'run-candidate.json') -Raw | ConvertFrom-Json
        $script:lsTextBaseRun = Get-Content (Join-Path $script:lsTextOut 'run-baseline.json') -Raw | ConvertFrom-Json
    }
    It 'sweeps the tree against itself to a PASS over every seat with no scenario error, although the two workers read two different instants' {
        $script:lsDiff.invariants.verdict | Should -Be 'PASS'
        $script:lsDiff.seatsCompared | Should -Be ($script:lsShapes.Count * $script:lsStacks.Count)
        $script:lsDiff.seatsDiffering | Should -Be 0 -Because 'a licence''s age is its row''s date read against the SAME instant, so no seat depends on which worker built it'
        foreach ($run in @($script:lsRun, $script:lsBaseRun, $script:lsTextRun, $script:lsTextBaseRun)) { $run.scenarioErrors | Should -Be 0 -Because $run.label }
    }
    It 'reads <Shape> as <Trait> describes, on every stack: one entry per held part number, each quality, each date the run''s instant less the age to the tick' -ForEach @(
        @{ Shape = 'nonGuestEmailOnlyLicRecent';             Trait = 'licRecent' }
        @{ Shape = 'nonGuestEmailOnlyLicMid';                Trait = 'licMid' }
        @{ Shape = 'nonGuestEmailOnlyLicMature';             Trait = 'licMature' }
        @{ Shape = 'nonGuestEmailOnlyLicUnknown';            Trait = 'licUnknown' }
        @{ Shape = 'nonGuestEmailOnlyLicFuture';             Trait = 'licFuture' }
        @{ Shape = 'nonGuestEmailOnlyLicMixed';              Trait = 'licMixed' }
        @{ Shape = 'nonGuestActivePbiNoEventsLicRecent';     Trait = 'licRecent' }
        @{ Shape = 'nonGuestActivePbiNoEventsLicMid';        Trait = 'licMid' }
        @{ Shape = 'nonGuestActivePbiNoEventsLicMature';     Trait = 'licMature' }
        @{ Shape = 'nonGuestActivePbiNoEventsLicUnknown';    Trait = 'licUnknown' }
        @{ Shape = 'nonGuestActivePbiNoEventsLicFuture';     Trait = 'licFuture' }
        @{ Shape = 'nonGuestActivePbiNoEventsLicMixed';      Trait = 'licMixed' }
    ) {
        foreach ($stack in $script:lsStacks) {
            $probe = Get-LsProbe $script:lsRun $Shape $stack
            $want = Get-LsWant (Get-LsSpecs -Trait $Trait -Held @($stack -split '\+'))
            $want.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the stack holds licences'
            @($probe.map.Keys | Sort-Object) | Should -Be @($want.Keys | Sort-Object) -Because "$Shape on ${stack}: one entry per held part number, keyed by the part number"
            foreach ($part in $want.Keys) { Assert-LsEntry -Got $probe.map[$part] -Want $want[$part] -What "$Shape on $stack, $part" }
            $probe.clockSet | Should -BeTrue -Because "$Shape on ${stack}: the seat carries the instant its evidence is read against"
            $probe.clockKind | Should -BeExactly 'Utc' -Because "$Shape on ${stack}: that instant is of Kind Utc"
        }
    }
    It 'keeps the licences of the mixed seat on their own clocks: the add-on is recent and every other held licence is mature, and the same licences on licMature are all mature' {
        $ppu = Get-LsProbe $script:lsRun 'nonGuestActivePbiNoEventsLicMixed' 'SPE_E3+POWER_BI_PRO+PBI_PREMIUM_PER_USER'
        Assert-LsEntry -Got $ppu.map['PBI_PREMIUM_PER_USER'] -Want @{ Quality = 'Valid'; AgeDays = 5 } -What 'the Premium Per User licence'
        Assert-LsEntry -Got $ppu.map['POWER_BI_PRO'] -Want @{ Quality = 'Valid'; AgeDays = 400 } -What 'the Pro licence beside it'
        Assert-LsEntry -Got $ppu.map['SPE_E3'] -Want @{ Quality = 'Valid'; AgeDays = 400 } -What 'the suite beside it'
        $audio = Get-LsProbe $script:lsRun 'nonGuestEmailOnlyLicMixed' 'SPE_E3+MCOMEETADV'
        Assert-LsEntry -Got $audio.map['MCOMEETADV'] -Want @{ Quality = 'Valid'; AgeDays = 5 } -What 'Audio Conferencing'
        Assert-LsEntry -Got $audio.map['SPE_E3'] -Want @{ Quality = 'Valid'; AgeDays = 400 } -What 'the suite beside Audio Conferencing'
        $control = Get-LsProbe $script:lsRun 'nonGuestEmailOnlyLicMature' 'SPE_E3+MCOMEETADV'
        Assert-LsEntry -Got $control.map['MCOMEETADV'] -Want @{ Quality = 'Valid'; AgeDays = 400 } -What 'CONTROL: Audio Conferencing on licMature, which is what the mixed seat''s recent add-on differs from'
    }
    It 'gives <Shape>, which names no _LicenseStates, an EMPTY map and still the run''s clock, on every stack' -ForEach @(
        @{ Shape = 'nonGuestEmailOnly' }
        @{ Shape = 'nonGuestActivePbiNoEvents' }
    ) {
        foreach ($stack in $script:lsStacks) {
            $probe = Get-LsProbe $script:lsRun $Shape $stack
            $probe.mapProperty | Should -BeTrue -Because 'non-vacuity: the class declares the map, so an empty one is the class default and not a missing field'
            @($probe.map.Keys).Count | Should -Be 0 -Because "$Shape on ${stack}: a seat without the trait keeps the empty map, which reads Missing for every licence, today's decision"
            $probe.clockSet | Should -BeTrue -Because "$Shape on ${stack}: the clock is set for every seat, as Build-UserContext sets it for every user"
            $probe.clockKind | Should -BeExactly 'Utc'
        }
    }
    It 'hands a string spec to the builder as written, and reads every seat of a run against ONE instant that is a real UtcNow taken during the run' {
        $textInstant = [datetime]::new(2020, 1, 2, 1, 4, 5, [System.DateTimeKind]::Utc)   # 2020-01-02T03:04:05+02:00 as an instant
        $ages = [System.Collections.Generic.List[long]]::new()
        foreach ($stack in $script:lsStacks) {
            $probe = Get-LsProbe $script:lsTextRun 'probeLicText' $stack
            foreach ($part in @($stack -split '\+')) {
                $entry = $probe.map[$part]
                $entry | Should -Not -BeNullOrEmpty -Because "$part on $stack has an entry"
                if ($part -eq 'MCOMEETADV') {
                    [string]$entry.quality | Should -BeExactly 'Invalid' -Because 'text that is no date makes its row Invalid, and the licence carries no date'
                    ($null -eq $entry.ageTicks) | Should -BeTrue
                } else {
                    [string]$entry.quality | Should -BeExactly 'Valid' -Because "$part on ${stack}: the offset text is a date"
                    $ages.Add([long]$entry.ageTicks)
                }
            }
        }
        $ages.Count | Should -Be 5 -Because 'three stacks hold five licences that carry the text date (MCOMEETADV carries the text that is no date)'
        # The date is the instant the text names, so the age is the run's instant less 2020-01-02T01:04:05Z: it must lie between the instants taken before and after the sweep,
        $low = ($script:lsTextBefore - $textInstant).Ticks
        $high = ($script:lsTextAfter - $textInstant).Ticks
        foreach ($age in $ages) { $age | Should -BeGreaterOrEqual $low -Because 'the run''s instant is not before the sweep started'; $age | Should -BeLessOrEqual $high -Because 'and not after it finished' }
        # and it is one number: a clock read per seat would give every seat its own.
        @($ages | Sort-Object -Unique).Count | Should -Be 1 -Because 'every seat of the run reads its rows against the same instant'
        # CONTROL: the two workers of the sweep read their own clocks, so their ages of the same fixed date differ (which is why this shape has a sweep of its own).
        $baseAge = [long](Get-LsProbe $script:lsTextBaseRun 'probeLicText' 'SPE_E3').map['SPE_E3'].ageTicks
        $baseAge | Should -Not -Be $ages[0] -Because 'non-vacuity: the baseline worker started its own run at its own instant, so the two ages of one fixed date differ'
    }
    It 'matches a table key to the held part number whatever its letter case, and covers only the licences a table names (no star, no entry)' {
        $audio = Get-LsProbe $script:lsRun 'probeLicCase' 'SPE_E3+MCOMEETADV'
        @($audio.map.Keys) | Should -Be @('MCOMEETADV') -Because 'the lower-case key covers the held MCOMEETADV and nothing else: the suite beside it has no row, so no entry'
        Assert-LsEntry -Got $audio.map['MCOMEETADV'] -Want @{ Quality = 'Valid'; AgeDays = 7 } -What 'Audio Conferencing named in lower case'
        foreach ($stack in @('SPE_E3+POWER_BI_PRO+PBI_PREMIUM_PER_USER', 'SPE_E3')) {
            @((Get-LsProbe $script:lsRun 'probeLicCase' $stack).map.Keys).Count | Should -Be 0 -Because "no held licence of $stack is named, so no row is written and the seat keeps the empty map"
        }
    }
    It 'merges the tables of a shape''s traits per key, a later trait winning, and a named part number beats the star' {
        # A = star 5 and the suite 400; B = star 45.
        $ab = Get-LsProbe $script:lsRun 'probeLicAB' 'SPE_E3+MCOMEETADV'
        Assert-LsEntry -Got $ab.map['SPE_E3'] -Want @{ Quality = 'Valid'; AgeDays = 400 } -What 'A then B: the suite, named by A alone, keeps A''s age'
        Assert-LsEntry -Got $ab.map['MCOMEETADV'] -Want @{ Quality = 'Valid'; AgeDays = 45 } -What 'A then B: the star is B''s, the later trait''s'
        $ba = Get-LsProbe $script:lsRun 'probeLicBA' 'SPE_E3+MCOMEETADV'
        Assert-LsEntry -Got $ba.map['SPE_E3'] -Want @{ Quality = 'Valid'; AgeDays = 400 } -What 'B then A: the suite is A''s'
        Assert-LsEntry -Got $ba.map['MCOMEETADV'] -Want @{ Quality = 'Valid'; AgeDays = 5 } -What 'B then A: the star is A''s, the later trait''s'
        $wide = Get-LsProbe $script:lsRun 'probeLicAB' 'SPE_E3+POWER_BI_PRO+PBI_PREMIUM_PER_USER'
        Assert-LsEntry -Got $wide.map['POWER_BI_PRO'] -Want @{ Quality = 'Valid'; AgeDays = 45 } -What 'A then B on the Power BI stack: the star covers a licence neither table names'
        Assert-LsEntry -Got $wide.map['PBI_PREMIUM_PER_USER'] -Want @{ Quality = 'Valid'; AgeDays = 45 } -What 'A then B on the Power BI stack: and the other one'
    }
    It 'records in the run JSON that the tree resolved the evidence itself and how many seats carried a map' {
        # 36 seats of the twelve licence-state shapes (the star covers every held licence), the merge-AB and merge-BA seats on all three stacks (6), and the case seat on the one stack that holds the
        # licence it names: 43. The two plain twins and the other two stacks of the case shape carry the empty map and are not counted. The text shape's own sweep counts its three.
        $expected = ($script:lsLicShapes.Count * $script:lsStacks.Count) + 3 + 3 + 1
        $expected | Should -Be 43
        foreach ($case in @(@{ Run = $script:lsRun; Seats = $expected }, @{ Run = $script:lsBaseRun; Seats = $expected }, @{ Run = $script:lsTextRun; Seats = 3 }, @{ Run = $script:lsTextBaseRun; Seats = 3 })) {
            $runGrid = $case.Run.grid
            $runGrid.PSObject.Properties['licenseStateResolver'] | Should -Not -BeNullOrEmpty -Because 'the run JSON carries the resolver'
            $runGrid.PSObject.Properties['licenseStateSeats'] | Should -Not -BeNullOrEmpty -Because 'and the count'
            $runGrid.licenseStateResolver | Should -BeExactly 'tree' -Because "$($case.Run.label): the swept tree exports the builder"
            [int]$runGrid.licenseStateSeats | Should -Be $case.Seats -Because "$($case.Run.label): the seats that got a non-empty map"
        }
    }
    It 'refuses <Case> with an error that names the trait' -ForEach @(
        @{ Case = 'a spec that is neither a number nor a string (a boolean)'; Shape = 'probeBadBool'; Want = "Trait 'licBadBool': _LicenseStates['*'] must be a number (an age in days) or a string (the lastUpdatedDateTime text), not Boolean" }
        @{ Case = 'a $null spec'; Shape = 'probeBadNull'; Want = "Trait 'licBadNull': _LicenseStates['SPE_E3'] must be a number (an age in days) or a string (the lastUpdatedDateTime text), not `$null" }
        @{ Case = 'a table that is not a hashtable'; Shape = 'probeBadTable'; Want = "Trait 'licBadTable': _LicenseStates must be a hashtable of part number -> spec" }
        @{ Case = 'an age that is no date'; Shape = 'probeBadRange'; Want = "Trait 'licBadRange': _LicenseStates['*'] is an age of 1" }
        @{ Case = 'a misspelt op, as the worker refuses every unknown underscore op'; Shape = 'probeBadOp'; Want = "Unknown worker op '_LicenseState' in trait 'licBadOp'" }
    ) {
        $err = $null
        try {
            & $script:lsSweep -BaselinePath $script:lsTree -CandidatePath $script:lsTree -GridPath $script:lsGrid -Families 'Enterprise' -PstnData $false `
                -Shapes @($Shape) -Stacks @('SPE_E3') -OutputDirectory (Join-Path $TestDrive "licstate-bad-$Shape") | Out-Null
        } catch { $err = $_ }
        $err | Should -Not -BeNullOrEmpty -Because 'the worker stops on the bad trait and the sweep reports it'
        # The worker's error log wraps the message at the console width; fold the continuation lines back before matching.
        ("$err" -replace '\r?\n\s*\|\s?', ' ') | Should -Match ([regex]::Escape($Want))
    }
    It 'sweeps a tree whose Helpers does not export Get-LoaLicenseStateEvidence (a baseline from before this lane) without an error: the resolver is none, no seat carries a map, and the clock is still set because the class declares it' {
        $tree = New-LsTree -Name 'licstate-tree-nofunction' -DropExport
        $out = Join-Path $TestDrive 'licstate-out-nofunction'
        $diff = & $script:lsSweep -BaselinePath $tree -CandidatePath $tree -GridPath $script:lsGrid -Families 'Enterprise' -PstnData $false `
            -Shapes @('nonGuestEmailOnlyLicRecent', 'nonGuestEmailOnlyLicMixed', 'nonGuestEmailOnly') -Stacks @('SPE_E3') -OutputDirectory $out -PassThru
        $diff.invariants.verdict | Should -Be 'PASS'
        $run = Get-Content (Join-Path $out 'run-candidate.json') -Raw | ConvertFrom-Json
        $run.scenarioErrors | Should -Be 0
        $run.grid.licenseStateResolver | Should -BeExactly 'none'
        $run.grid.licenseStateSeats | Should -Be 0
        foreach ($shape in @('nonGuestEmailOnlyLicRecent', 'nonGuestEmailOnlyLicMixed', 'nonGuestEmailOnly')) {
            $probe = Get-LsProbe $run $shape 'SPE_E3'
            $probe.mapProperty | Should -BeTrue -Because 'non-vacuity: this class declares the fields'
            @($probe.map.Keys).Count | Should -Be 0 -Because "${shape}: a tree without the builder gets no map, whatever the trait says"
            $probe.clockSet | Should -BeTrue -Because "${shape}: the clock is set whenever the class declares it"
        }
        # CONTROL: the same shape on the current tree does carry a map, so the empty one above is the missing builder and not the shape.
        @((Get-LsProbe $script:lsRun 'nonGuestEmailOnlyLicRecent' 'SPE_E3').map.Keys).Count | Should -Be 1
    }
    It 'sweeps a tree whose class does not declare the two fields (a baseline from before this lane) without an error and sets nothing, although its Helpers exports the builder' {
        $tree = New-LsTree -Name 'licstate-tree-nofields' -DropClassFields
        $out = Join-Path $TestDrive 'licstate-out-nofields'
        $diff = & $script:lsSweep -BaselinePath $tree -CandidatePath $tree -GridPath $script:lsGrid -Families 'Enterprise' -PstnData $false `
            -Shapes @('nonGuestEmailOnlyLicRecent', 'nonGuestEmailOnlyLicMixed', 'nonGuestEmailOnly') -Stacks @('SPE_E3') -OutputDirectory $out -PassThru
        $diff.invariants.verdict | Should -Be 'PASS'
        $run = Get-Content (Join-Path $out 'run-candidate.json') -Raw | ConvertFrom-Json
        $run.scenarioErrors | Should -Be 0
        $run.grid.licenseStateResolver | Should -BeExactly 'tree' -Because 'the tree exports the builder; its class just has nowhere to put the result'
        $run.grid.licenseStateSeats | Should -Be 0
        @($run.grid.unsupportedTraitKeys).Count | Should -Be 0 -Because '_LicenseStates is a worker op, not a property key, so nothing is recorded as skipped'
        foreach ($shape in @('nonGuestEmailOnlyLicRecent', 'nonGuestEmailOnlyLicMixed', 'nonGuestEmailOnly')) {
            $probe = Get-LsProbe $run $shape 'SPE_E3'
            $probe.mapProperty | Should -BeFalse -Because 'non-vacuity: this class declares neither field'
            $probe.clockProperty | Should -BeFalse
        }
    }
    It 'gives a seat the map the REAL Build-UserContext gives a user holding the same rows, key for key (quality and age), whether the skuIds are the part numbers or tenant ids the inventory maps to them' {
        # The production side runs in a child pwsh (importing Helpers and UserContext here would reload the module state the rest of this file reads). Each case is one swept seat: the rows are
        # derived HERE from the trait's spec and a fixed instant (a number is an age in days, so the row's date is that instant less the age; '' is a blank date), handed to Build-UserContext as
        # licenseAssignmentStates rows with -Now at that instant, and the ages it reports are compared with the ages the worker's seat carries. A date text is passed behind a 'T:' marker: JSON would
        # turn a bare ISO date into a [datetime] on the way in, and the rows must stay TEXT, as Graph sends them.
        $parityNow = [datetime]::new(2031, 5, 5, 12, 0, 0, [System.DateTimeKind]::Utc)
        $cases = [System.Collections.Generic.List[object]]::new()
        $traitOf = @{}
        foreach ($shape in $script:lsLicShapes) { $traitOf[$shape] = 'lic' + ($shape -creplace '^.*Lic', '') }
        foreach ($shape in $script:lsLicShapes) {
            foreach ($stack in $script:lsStacks) {
                $held = @($stack -split '\+')
                $specs = Get-LsSpecs -Trait $traitOf[$shape] -Held $held
                $rows = foreach ($part in $held) {
                    $spec = $specs[$part]
                    $text = ''
                    if ($spec -isnot [string]) { $text = $parityNow.AddDays(-[double]$spec).ToString('o', [System.Globalization.CultureInfo]::InvariantCulture) }
                    [ordered]@{ part = $part; guid = [guid]::NewGuid().ToString(); updated = 'T:' + $text }
                }
                $cases.Add([ordered]@{ id = "$shape|$stack"; rows = @($rows) })
            }
        }
        foreach ($shape in @('nonGuestEmailOnly', 'nonGuestActivePbiNoEvents')) {
            foreach ($stack in $script:lsStacks) { $cases.Add([ordered]@{ id = "$shape|$stack"; parts = @($stack -split '\+'); rows = @() }) }
        }
        $inPath = Join-Path $TestDrive 'licstate-parity-in.json'
        $outPath = Join-Path $TestDrive 'licstate-parity-out.json'
        $childPath = Join-Path $TestDrive 'licstate-parity-child.ps1'
        [System.IO.File]::WriteAllText($inPath, ([ordered]@{ nowTicks = $parityNow.Ticks; cases = @($cases) } | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
        $child = @'
using module '__CLASSES__'
param([Parameter(Mandatory)][string]$InPath, [Parameter(Mandatory)][string]$OutPath, [Parameter(Mandatory)][string]$Repo)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $Repo 'modules\Helpers.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Repo 'modules\GraphCollection.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Repo 'modules\UserContext.psm1') -Force -DisableNameChecking
$skuData = Initialize-SkuData -ScriptRoot $Repo -WarningAction SilentlyContinue
$in = Get-Content -LiteralPath $InPath -Raw | ConvertFrom-Json -AsHashtable
$now = [datetime]::new([long]$in.nowTicks, [System.DateTimeKind]::Utc)
$upn = 'user@contoso.com'
function New-Inventory {
    param([string]$Licenses, $Rows, $IdMap)
    $inventory = @{
        LkpUserObj = @{ $upn = [PSCustomObject]@{ DisplayName = 'Test User'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $true } }
        UserLicenseMap = @{ $upn = $Licenses }
        UserDisabledPlansMap = @{}
        LkpSignIn = @{}; SignInDataLoaded = $true
        LkpMailboxType = @{}; LkpLitigationHold = @{}; LkpArchiveStatus = @{}
        LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
        LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}
        LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
        HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        LkpLicAssignment = @{}
        SkuIdToPartNumber = $IdMap; GroupNameCache = @{}
    }
    if ($Rows.Count -gt 0) { $inventory.LkpLicAssignment[$upn] = $Rows }
    return $inventory
}
function Read-Map {
    param($Ctx)
    $map = [ordered]@{}
    foreach ($key in @($Ctx.LicenseStateBySku.Keys | Sort-Object)) {
        $entry = $Ctx.LicenseStateBySku[$key]
        $age = $null
        if ($entry['LastChangeUtc'] -is [datetime]) { $age = $Ctx.LicenseStateAsOfUtc.Ticks - $entry['LastChangeUtc'].Ticks }
        $map[[string]$key] = [ordered]@{ quality = [string]$entry['Quality']; ageTicks = $age }
    }
    return $map
}
function Get-Context {
    param($Inventory)
    $lookups = @{
        ActiveUser = @{ $upn = [PSCustomObject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' } }
        M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}
        TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{}
    }
    $entra = @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true }
    $exo = @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
    $thresholds = @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
    return (Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $Inventory -EntraData $entra -ExoData $exo -SkuData $skuData -Thresholds $thresholds -Now $now)
}
$out = [System.Collections.Generic.List[object]]::new()
foreach ($case in $in.cases) {
    $parts = @()
    $same = @()
    $mapped = @()
    $idMap = @{}
    foreach ($row in @($case.rows)) {
        $text = ([string]$row.updated).Substring(2)
        $parts += [string]$row.part
        $same += @{ skuId = [string]$row.part; assignedByGroup = $null; state = 'Active'; error = 'None'; lastUpdatedDateTime = $text }
        $mapped += @{ skuId = [string]$row.guid; assignedByGroup = $null; state = 'Active'; error = 'None'; lastUpdatedDateTime = $text }
        $idMap[[string]$row.guid] = [string]$row.part
    }
    if ($parts.Count -eq 0) { $parts = @($case.parts) }
    $licenses = $parts -join '; '
    $sameCtx = Get-Context (New-Inventory -Licenses $licenses -Rows $same -IdMap @{})
    $mappedCtx = Get-Context (New-Inventory -Licenses $licenses -Rows $mapped -IdMap $idMap)
    $out.Add([ordered]@{ id = [string]$case.id; same = (Read-Map $sameCtx); mapped = (Read-Map $mappedCtx) })
}
[System.IO.File]::WriteAllText($OutPath, (@($out) | ConvertTo-Json -Depth 8), [System.Text.UTF8Encoding]::new($false))
'@
        [System.IO.File]::WriteAllText($childPath, $child.Replace('__CLASSES__', ((Join-Path $script:repoRoot 'modules\Classes.psm1') -replace "'", "''")), [System.Text.UTF8Encoding]::new($false))
        $errLog = Join-Path $TestDrive 'licstate-parity-err.log'
        $outLog = Join-Path $TestDrive 'licstate-parity-out.log'
        $proc = Start-Process -FilePath 'pwsh' -ArgumentList @('-NoProfile', '-NonInteractive', '-File', "`"$childPath`"", '-InPath', "`"$inPath`"", '-OutPath', "`"$outPath`"", '-Repo', "`"$($script:repoRoot)`"") `
            -RedirectStandardOutput $outLog -RedirectStandardError $errLog -PassThru -NoNewWindow
        if (-not $proc.WaitForExit(240000)) { try { $proc.Kill($true) } catch { }; throw 'the Build-UserContext child did not finish within 240 s' }
        $proc.ExitCode | Should -Be 0 -Because ('the child ran Build-UserContext: ' + ((Get-Content -LiteralPath $errLog -ErrorAction SilentlyContinue | Select-Object -First 8) -join ' | '))
        $production = @{}
        foreach ($item in @(Get-Content -LiteralPath $outPath -Raw | ConvertFrom-Json -AsHashtable)) { $production[[string]$item.id] = $item }
        $production.Count | Should -Be $cases.Count -Because 'the child answered every case'
        $compared = 0
        $dated = 0
        foreach ($case in $cases) {
            $shape, $stack = $case.id -split '\|'
            $worker = (Get-LsProbe $script:lsRun $shape $stack).map
            foreach ($variant in @('same', 'mapped')) {
                $prod = $production[$case.id][$variant]
                (@($prod.Keys | Sort-Object) -join ',') | Should -BeExactly (@($worker.Keys | Sort-Object) -join ',') -Because "$($case.id), $variant ids: Build-UserContext and the worker key the evidence by the same part numbers"
                foreach ($part in $worker.Keys) {
                    [string]$prod[$part].quality | Should -BeExactly ([string]$worker[$part].quality) -Because "$($case.id) $part ($variant ids): the same quality"
                    if ($null -eq $worker[$part].ageTicks) { ($null -eq $prod[$part].ageTicks) | Should -BeTrue -Because "$($case.id) $part ($variant ids): no date on either side" }
                    else { [long]$prod[$part].ageTicks | Should -Be ([long]$worker[$part].ageTicks) -Because "$($case.id) $part ($variant ids): the same age to the tick"; $dated++ }
                    $compared++
                }
            }
        }
        $compared | Should -BeGreaterThan 100 -Because 'non-vacuity: dozens of entries were compared on both variants'
        $dated | Should -BeGreaterThan 50 -Because 'non-vacuity: most of them carry a date'
        # The plain twins: a user with NO assignment rows gets the empty map from production too.
        @($production['nonGuestEmailOnly|SPE_E3'].same.Keys).Count | Should -Be 0
    }
}

Describe 'SeatSweep.Worker.ps1 -- the Entra governance evidence op _EntraGovernance (Lane C)' {
    BeforeAll {
        # The converter is a plain function of the worker script: lift it off the AST and define it here, so the test runs the worker's own code.
        $workerPath = Join-Path $PSScriptRoot '..\tools\SeatSweep.Worker.ps1'
        $workerErrors = $null
        $workerAst = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $workerPath).Path, [ref]$null, [ref]$workerErrors)
        $script:egwParseErrors = @($workerErrors)
        $script:egwFunction = @($workerAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'ConvertTo-SweepEntraGovernance' }, $true))
        if ($script:egwFunction.Count -eq 1) { . ([scriptblock]::Create($script:egwFunction[0].Extent.Text)) }
        $script:egwGrid = Import-PowerShellDataFile -Path (Join-Path $PSScriptRoot '..\tools\SeatSweep.Grid.psd1') -SkipLimitCheck
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    }
    It 'the worker defines the converter once and parses (non-vacuity)' {
        $script:egwParseErrors.Count | Should -Be 0
        $script:egwFunction.Count | Should -Be 1
    }
    It 'every gov* trait builds the collector''s object and reads as its documented state for the base UPN: <Trait> -> <State>' -ForEach @(
        @{ Trait = 'govAbsent'; State = 'Absent' }
        @{ Trait = 'govPresent'; State = 'Present' }
        @{ Trait = 'govUnknownScope'; State = 'Unknown' }
        @{ Trait = 'govUnknownDiscovery'; State = 'Unknown' }
        @{ Trait = 'govSettled'; State = 'Absent' }
        @{ Trait = 'govNamed'; State = 'Unknown' }) {
        $plain = $script:egwGrid.Traits[$Trait]['_EntraGovernance']
        $evidence = ConvertTo-SweepEntraGovernance -Plain $plain -Trait $Trait
        $evidence.Family | Should -BeExactly 'EntraGovernance'
        $evidence.DependentUpns['PimGroups'].Comparer.Equals('A@X.COM', 'a@x.com') | Should -BeTrue
        $evidence.UnresolvedAllExcept.GetType().Name | Should -Be 'List`1'
        (Get-EntraGovernanceState -Ctx @{ UPN = 'testuser@contoso.com' } -Tenant @{ EntraGovernance = $evidence }).State | Should -Be $State
    }
    It 'ten gov shapes, each the active or dormant base seat (one on a litigation hold) plus one gov trait' {
        $shapes = @($script:egwGrid.Shapes.Keys | Where-Object { $_ -like '*Gov*' })
        $shapes.Count | Should -Be 10
        foreach ($name in $shapes) {
            $traits = @($script:egwGrid.Shapes[$name])
            $traits.Count | Should -BeIn @(2, 3)
            $traits[0] | Should -BeIn @('active', 'dormant')
            if ($traits.Count -eq 3) { $traits[1] | Should -Be 'hold' }
            $traits[-1] | Should -BeLike 'gov*'
        }
    }
    It 'refuses a state no run produces: <Name>' -ForEach @(
        @{ Name = 'complete with a reason'; Plain = @{ Loaded = $true; Complete = $true; FeatureReasons = @{ PimGroups = 'Partial'; Approvers = ''; AccessReviews = ''; AccessPackages = '' } } }
        @{ Name = 'incomplete without a reason'; Plain = @{ Loaded = $true; Complete = $false; FeatureReasons = @{ PimGroups = ''; Approvers = ''; AccessReviews = ''; AccessPackages = '' } } }
        @{ Name = 'a reason that records nothing open'; Plain = @{ Loaded = $true; Complete = $false; FeatureReasons = @{ PimGroups = 'Partial'; Approvers = ''; AccessReviews = ''; AccessPackages = '' } } }
        @{ Name = 'a flag stated as text'; Plain = @{ Loaded = 'True'; Complete = $true; FeatureReasons = @{ PimGroups = ''; Approvers = ''; AccessReviews = ''; AccessPackages = '' } } }
        @{ Name = 'a feature left out'; Plain = @{ Loaded = $true; Complete = $true; FeatureReasons = @{ PimGroups = ''; Approvers = ''; AccessReviews = '' } } }
        @{ Name = 'a field the evidence does not have'; Plain = @{ Loaded = $true; Complete = $true; FeatureReasons = @{ PimGroups = ''; Approvers = ''; AccessReviews = ''; AccessPackages = '' }; PolicyCount = 0 } }) {
        { ConvertTo-SweepEntraGovernance -Plain $Plain -Trait 'zz' } | Should -Throw "*Trait 'zz'*"
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the default grid reaches the cards a calendar stops from booking "unused", beside the measured-zero twin of each (audit finding 28)' {
    # 275, 030, 040, 050 and 135 book the mailbox's removal, conversion or the whole account on "no email activity"; a positive meeting count in the email report
    # row is use of the mailbox, and only a positive does that. The twin with measured zeros keeps its booking, and the grid's existing forward rows (which carry no
    # meeting column) are the missing-header state. Swept over three suites, with the current tree as the candidate (the tests below read its run) and a
    # calendar-blind copy of it as the baseline: the sweep's own differences are then the seats a calendar moves, which a tree swept against itself cannot show.
    BeforeAll {
        $script:cgOut = Join-Path $TestDrive 'calendar-grid'
        $script:cgStacks = @('EXCHANGESTANDARD', 'ENTERPRISEPACK', 'SPE_E3')
        $script:cgGrid = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $script:cgShapes = @($script:cgGrid.Shapes.Keys | Where-Object { $_ -match 'Cal(Zero|Created|Interacted|Blank)$' } | Sort-Object)
        if ($script:cgShapes.Count -ne 19) { throw "expected the nineteen calendar shapes, found $($script:cgShapes.Count): an empty list would sweep the whole grid" }
        # The calendar-blind tree: the same code, except that Get-LoaCalendarUseReading answers two measured zeros for every account.
        $script:cgBlind = Join-Path $TestDrive 'calendar-blind-tree'
        New-Item -ItemType Directory -Path $script:cgBlind -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'modules') -Destination (Join-Path $script:cgBlind 'modules') -Recurse
        Copy-Item -Path (Join-Path $script:repoRoot 'scenarios') -Destination (Join-Path $script:cgBlind 'scenarios') -Recurse
        New-Item -ItemType Directory -Path (Join-Path $script:cgBlind 'data') -Force | Out-Null
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuData.json') -Destination (Join-Path $script:cgBlind 'data')
        Copy-Item -Path (Join-Path $script:repoRoot 'data\M365SkuPricing.csv') -Destination (Join-Path $script:cgBlind 'data')
        $blindPath = Join-Path $script:cgBlind 'modules\Helpers.psm1'
        $blindSrc = [System.IO.File]::ReadAllText($blindPath)
        $blindAnchor = "    `$created = Get-LoaEmailReportCell -Ctx `$Ctx -Column 'Meeting Created Count'"
        $blindAt = $blindSrc.IndexOf($blindAnchor, [StringComparison]::Ordinal)
        if ($blindAt -lt 0 -or $blindSrc.IndexOf($blindAnchor, $blindAt + 1, [StringComparison]::Ordinal) -ge 0) { throw 'the first line of the calendar reading in Helpers.psm1 was not found exactly once: the calendar-blind copy cannot be built' }
        $blindAnswer = "    return @{ Created = @{ State = 'Measured'; Value = [long]0 }; Interacted = @{ State = 'Measured'; Value = [long]0 }; State = 'Measured'; Used = `$false }"
        [System.IO.File]::WriteAllText($blindPath, $blindSrc.Insert($blindAt, "$blindAnswer`r`n"), [System.Text.UTF8Encoding]::new($false))
        $script:cgDiff = & (Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1') -BaselinePath $script:cgBlind -CandidatePath $script:repoRoot -BaselineLabel 'calendar-blind' -CandidateLabel 'current' `
            -Families 'Enterprise' -PstnData $true -Shapes $script:cgShapes -Stacks $script:cgStacks -OutputDirectory $script:cgOut -PassThru
        # Every seat the comparison lists under any heading: the seats that differ between the two trees.
        $script:cgMoved = @(@($script:cgDiff.rows.higher) + @($script:cgDiff.rows.lower) + @($script:cgDiff.rows.complianceHigher) + @($script:cgDiff.rows.complianceLower) +
            @($script:cgDiff.rows.annualChanged) + @($script:cgDiff.rows.tierChanged) + @($script:cgDiff.rows.primaryChanged) + @($script:cgDiff.rows.breakdownChanged) +
            @($script:cgDiff.rows.allTagsChanged) + @($script:cgDiff.recs.added) + @($script:cgDiff.recs.removed) + @($script:cgDiff.recs.changed) | ForEach-Object { [string]$_.seat } | Sort-Object -Unique)
        $script:cgRun = Get-Content (Join-Path $script:cgOut 'run-candidate.json') -Raw | ConvertFrom-Json
        function script:Get-CgSeat { param([string]$Shape, [string]$Stack) @($script:cgRun.seats | Where-Object { $_.shape -eq $Shape -and $_.stack -eq $Stack })[0] }
        function script:Get-CgRec { param($Seat, [string]$Tag) @($Seat.recs | Where-Object { $_.tag -eq $Tag }) }
    }
    It 'sweeps clean: nineteen shapes on three stacks, every seat present, no scenario error' {
        $script:cgShapes.Count | Should -Be 19
        $script:cgDiff.invariants.verdict | Should -Be 'PASS'
        $script:cgDiff.seatsCompared | Should -Be 57
        $script:cgRun.scenarioErrors | Should -Be 0
        # Against the calendar-blind baseline a seat differs where the calendar decides something. That is every seat with a positive count, on every suite;
        # except the standalone-mailbox shape, which only card 275 reads: it differs on the standalone plan alone, where a blank cell withdraws that card too.
        # A measured zero reads the same in both trees.
        $expected = @(@(foreach ($shape in $script:cgShapes) {
            foreach ($stack in $script:cgStacks) {
                $moves = if ($shape -like '*CalZero') { $false }
                         elseif ($shape -like 'exTeamsWeb*') { $stack -eq 'EXCHANGESTANDARD' }
                         else { $true }
                if ($moves) { "Enterprise/pstn=True/$shape/$stack" }
            }
        }) | Sort-Object)
        $expected.Count | Should -Be 33 -Because 'two positives on five shapes over three suites, and two positives and the blank cell of the standalone mailbox on its own plan'
        $script:cgDiff.seatsDiffering | Should -Be 33 -Because 'the calendar moves these seats and no other'
        ($script:cgMoved -join "`n") | Should -BeExactly ($expected -join "`n")
    }
    It 'gives the twins their raw rows: a meeting column per positive, a blank cell, and the counters at zero' {
        $trait = { param($shape) $last = @{}; foreach ($name in @($script:cgGrid.Shapes[$shape])) { foreach ($k in $script:cgGrid.Traits[$name].Keys) { $last[$k] = $script:cgGrid.Traits[$name][$k] } }; $last }
        foreach ($shape in $script:cgShapes) {
            $facts = & $trait $shape
            ($facts.Email.'Send Count', $facts.Email.'Receive Count', $facts.Email.'Read Count') | Should -Be @(0, 0, 0) -Because $shape
            ($facts.EmailSend, $facts.EmailReceive, $facts.EmailRead, $facts.EmailTotal) | Should -Be @(0, 0, 0, 0) -Because "$shape : the counters follow the row"
            $created = $facts.Email.'Meeting Created Count'; $interacted = $facts.Email.'Meeting Interacted Count'
            if ($shape -like '*CalZero') { ($created, $interacted) | Should -Be @(0, 0) -Because $shape }
            if ($shape -like '*CalCreated') { ($created, $interacted) | Should -Be @(9, 0) -Because $shape }
            if ($shape -like '*CalInteracted') { ($created, $interacted) | Should -Be @(0, 35) -Because $shape }
            if ($shape -like '*CalBlank') { $created | Should -BeExactly '' -Because $shape }
        }
    }
    It '275 books the standalone mailbox on measured zeros and stands down on either positive and on a blank cell' {
        $zero = Get-CgSeat 'exTeamsWebCalZero' 'EXCHANGESTANDARD'
        $rec = Get-CgRec $zero 'EXO_SHELFWARE'
        $rec.Count | Should -Be 1
        $rec[0].tier | Should -Be 1
        (ConvertTo-StableDecimal $rec[0].savings) | Should -Be (ConvertTo-StableDecimal $zero.annual)
        (ConvertTo-StableDecimal $zero.rowSav) | Should -Be (ConvertTo-StableDecimal $zero.annual)
        foreach ($shape in 'exTeamsWebCalCreated', 'exTeamsWebCalInteracted', 'exTeamsWebCalBlank') {
            $seat = Get-CgSeat $shape 'EXCHANGESTANDARD'
            (Get-CgRec $seat 'EXO_SHELFWARE').Count | Should -Be 0 -Because $shape
            (ConvertTo-StableDecimal $seat.rowSav) | Should -Be 0 -Because $shape
        }
    }
    # The review card keeps the account, so the Teams-free suite (090) books its own smaller figure beside it (owner decision 2026-12-30), as beside 040's.
    It '030 books the whole account on measured zeros and holds it to a Review card of EUR 0 beside either positive, the row at EUR <Row>: <Stack>' -ForEach @(
        @{ Stack = 'EXCHANGESTANDARD'; Row = 0d; Books = @() }
        @{ Stack = 'ENTERPRISEPACK'; Row = 93.48d; Books = @('TEAMS_UNBUNDLING') }
        @{ Stack = 'SPE_E3'; Row = 38.88d; Books = @('TEAMS_UNBUNDLING') }
    ) {
        $zero = Get-CgSeat 'nonGuestNeverCalZero' $Stack
        $rec = Get-CgRec $zero 'NEVER_SIGNED_IN'
        $rec[0].tier | Should -Be 1
        (ConvertTo-StableDecimal $zero.rowSav) | Should -Be (ConvertTo-StableDecimal $zero.annual)
        foreach ($shape in 'nonGuestNeverCalCreated', 'nonGuestNeverCalInteracted') {
            $seat = Get-CgSeat $shape $Stack
            $card = Get-CgRec $seat 'NEVER_SIGNED_IN'
            $card.Count | Should -Be 1 -Because $shape
            $card[0].tier | Should -Be 2
            $card[0].confidence | Should -Be 'Review'
            (ConvertTo-StableDecimal $card[0].savings) | Should -Be 0 -Because $shape
            (@($seat.recs | Where-Object { [decimal]$_.savings -gt 0 } | ForEach-Object { $_.tag }) -join ',') | Should -Be ($Books -join ',') -Because $shape
            (ConvertTo-StableDecimal $seat.rowSav) | Should -Be $Row -Because $shape
        }
    }
    It '040 books the dormant account on measured zeros and routes either positive to STALE_SIGNIN at EUR 0: <Stack>' -ForEach @(
        @{ Stack = 'EXCHANGESTANDARD' }, @{ Stack = 'ENTERPRISEPACK' }, @{ Stack = 'SPE_E3' }
    ) {
        $zero = Get-CgSeat 'nonGuestDormantCalZero' $Stack
        (Get-CgRec $zero 'DORMANT')[0].tier | Should -Be 1
        (ConvertTo-StableDecimal $zero.rowSav) | Should -Be (ConvertTo-StableDecimal $zero.annual)
        foreach ($shape in 'nonGuestDormantCalCreated', 'nonGuestDormantCalInteracted') {
            $seat = Get-CgSeat $shape $Stack
            (Get-CgRec $seat 'DORMANT').Count | Should -Be 0 -Because $shape
            $card = Get-CgRec $seat 'STALE_SIGNIN'
            $card.Count | Should -Be 1 -Because $shape
            $card[0].tier | Should -Be 2
            (ConvertTo-StableDecimal $card[0].savings) | Should -Be 0
            (ConvertTo-StableDecimal $seat.rowSav) | Should -BeLessThan (ConvertTo-StableDecimal $zero.annual) -Because $shape
        }
    }
    It '050 books the idle account on measured zeros and takes the mail-read exit beside either positive: <Stack>' -ForEach @(
        @{ Stack = 'ENTERPRISEPACK'; Booked = 226.56d }
        @{ Stack = 'SPE_E3'; Booked = 371.64d }
    ) {
        $zero = Get-CgSeat 'nonGuestNoActCalZero' $Stack
        (Get-CgRec $zero 'NO_ACTIVITY')[0].tier | Should -Be 1
        (ConvertTo-StableDecimal $zero.rowSav) | Should -Be $Booked
        foreach ($shape in 'nonGuestNoActCalCreated', 'nonGuestNoActCalInteracted') {
            $seat = Get-CgSeat $shape $Stack
            @($seat.recs | Where-Object { $_.tag -in 'NO_ACTIVITY', 'BACKGROUND_SYNC', 'COLD_STORAGE' }).Count | Should -Be 0 -Because $shape
        }
    }
    It '135 books the forwarding mailbox on measured zeros and holds the conversion at Tier 2, Review, EUR 0 beside either positive, recent and dormant' {
        $zero = Get-CgSeat 'exForwardCalZero' 'EXCHANGESTANDARD'
        (ConvertTo-StableDecimal (Get-CgRec $zero 'FORWARDING_MAILBOX')[0].savings) | Should -Be 42
        $dormant = Get-CgSeat 'exForwardDormantCalZero' 'EXCHANGESTANDARD'
        (Get-CgRec $dormant 'DORMANT')[0].tier | Should -Be 1 -Because '040 books the whole plan first on the dormant arm and nets 135 to 0'
        foreach ($shape in 'exForwardCalCreated', 'exForwardCalInteracted', 'exForwardDormantCalCreated', 'exForwardDormantCalInteracted') {
            $seat = Get-CgSeat $shape 'EXCHANGESTANDARD'
            $card = Get-CgRec $seat 'FORWARDING_MAILBOX'
            $card.Count | Should -Be 1 -Because "$shape : 256 defers on the tag"
            $card[0].tier | Should -Be 2
            $card[0].confidence | Should -Be 'Review'
            (ConvertTo-StableDecimal $card[0].savings) | Should -Be 0
            (ConvertTo-StableDecimal $seat.rowSav) | Should -Be 0 -Because $shape
        }
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the default grid reaches the shared-mailbox conversion of a mailbox with a calendar: the card, tier, figure and claims stay, the text changes (audit finding 28, stage 2)' {
    # 030 and 040 convert a mailbox that receives mail and sends none; a positive meeting count in the email report row does not stop the conversion (a shared mailbox keeps
    # its calendar), it adds the counts and a request to confirm the delegates to the card's text. Swept on the current tree twice (nothing else is compared), over three suites.
    BeforeAll {
        $script:cvOut = Join-Path $TestDrive 'calendar-conversion-grid'
        $script:cvStacks = @('EXCHANGESTANDARD', 'ENTERPRISEPACK', 'SPE_E3')
        $script:cvGrid = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $script:cvShapes = @($script:cvGrid.Shapes.Keys | Where-Object { $_ -match 'CalConv(Zero|Created|Interacted)$' } | Sort-Object)
        if ($script:cvShapes.Count -ne 6) { throw "expected the six conversion shapes, found $($script:cvShapes.Count): an empty list would sweep the whole grid" }
        $script:cvDiff = & (Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1') -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot `
            -Families 'Enterprise' -PstnData $true -Shapes $script:cvShapes -Stacks $script:cvStacks -OutputDirectory $script:cvOut -PassThru
        $script:cvRun = Get-Content (Join-Path $script:cvOut 'run-candidate.json') -Raw | ConvertFrom-Json
        function script:Get-CvSeat { param([string]$Shape, [string]$Stack) @($script:cvRun.seats | Where-Object { $_.shape -eq $Shape -and $_.stack -eq $Stack })[0] }
        function script:Get-CvRec { param($Seat, [string]$Tag) @($Seat.recs | Where-Object { $_.tag -eq $Tag }) }
    }
    It '(control) sweeps clean: six shapes on three stacks, every seat present, no scenario error' {
        $script:cvShapes.Count | Should -Be 6
        $script:cvDiff.invariants.verdict | Should -Be 'PASS'
        $script:cvDiff.seatsCompared | Should -Be 18
        $script:cvDiff.seatsDiffering | Should -Be 0
        $script:cvRun.scenarioErrors | Should -Be 0
    }
    It '(control) gives the twins their raw rows: 150 received, no send, a meeting column per positive and the counters that follow the row' {
        foreach ($shape in $script:cvShapes) {
            $facts = @{}
            foreach ($name in @($script:cvGrid.Shapes[$shape])) { foreach ($k in $script:cvGrid.Traits[$name].Keys) { $facts[$k] = $script:cvGrid.Traits[$name][$k] } }
            ($facts.Email.'Send Count', $facts.Email.'Receive Count', $facts.Email.'Read Count') | Should -Be @(0, 150, 0) -Because $shape
            ($facts.EmailSend, $facts.EmailReceive, $facts.EmailRead, $facts.EmailTotal) | Should -Be @(0, 150, 0, 150) -Because "$shape : the counters follow the row"
            $created = $facts.Email.'Meeting Created Count'; $interacted = $facts.Email.'Meeting Interacted Count'
            if ($shape -like '*CalConvZero') { ($created, $interacted) | Should -Be @(0, 0) -Because $shape }
            if ($shape -like '*CalConvCreated') { ($created, $interacted) | Should -Be @(9, 0) -Because $shape }
            if ($shape -like '*CalConvInteracted') { ($created, $interacted) | Should -Be @(0, 35) -Because $shape }
        }
    }
    It '<Arm>, <Stack>: either positive keeps the conversion card, tier, confidence, figure, claims and row, and changes its text' -ForEach @(
        foreach ($arm in 'Never', 'Dormant') { foreach ($stack in 'EXCHANGESTANDARD', 'ENTERPRISEPACK', 'SPE_E3') { @{ Arm = $arm; Stack = $stack } } }
    ) {
        $zero = Get-CvSeat "nonGuest${Arm}CalConvZero" $Stack
        $zeroCard = Get-CvRec $zero 'SHARED_MBX_CANDIDATE'
        $zeroCard.Count | Should -Be 1 -Because 'the measured-zero twin is the conversion candidate'
        foreach ($shape in "nonGuest${Arm}CalConvCreated", "nonGuest${Arm}CalConvInteracted") {
            $seat = Get-CvSeat $shape $Stack
            $card = Get-CvRec $seat 'SHARED_MBX_CANDIDATE'
            $card.Count | Should -Be 1 -Because $shape
            $card[0].tier | Should -Be $zeroCard[0].tier
            $card[0].confidence | Should -Be $zeroCard[0].confidence
            (ConvertTo-StableDecimal $card[0].savings) | Should -Be (ConvertTo-StableDecimal $zeroCard[0].savings) -Because $shape
            @($card[0].flaggedSkus) -join '+' | Should -Be (@($zeroCard[0].flaggedSkus) -join '+')
            (ConvertTo-StableDecimal $seat.rowSav) | Should -Be (ConvertTo-StableDecimal $zero.rowSav) -Because $shape
            $seat.breakdown | Should -Be $zero.breakdown
            $seat.allTags | Should -Be $zero.allTags
            $card[0].textHash | Should -Not -Be $zeroCard[0].textHash -Because "$shape : the card now names the calendar"
        }
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the default grid reaches the service-name arm of 030: booked without measured activity, reviewed with it' {
    # A service account's name books a never signed in account only where no activity was measured. Swept on the current tree twice (nothing else is compared).
    BeforeAll {
        $script:snOut = Join-Path $TestDrive 'service-name-grid'
        $script:snStacks = @('ENTERPRISEPACK', 'SPE_E3')
        $script:snGrid = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $script:snShapes = @($script:snGrid.Shapes.Keys | Where-Object { $_ -match 'NeverSvc' } | Sort-Object)
        if ($script:snShapes.Count -ne 6) { throw "expected the six service-name shapes, found $($script:snShapes.Count): an empty list would sweep the whole grid" }
        $script:snDiff = & (Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1') -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot `
            -Families 'Enterprise' -PstnData $true -Shapes $script:snShapes -Stacks $script:snStacks -OutputDirectory $script:snOut -PassThru
        $script:snRun = Get-Content (Join-Path $script:snOut 'run-candidate.json') -Raw | ConvertFrom-Json
        function script:Get-SnSeat { param([string]$Shape, [string]$Stack) @($script:snRun.seats | Where-Object { $_.shape -eq $Shape -and $_.stack -eq $Stack })[0] }
    }
    It 'sweeps clean: six shapes on two stacks, every seat present, no scenario error' {
        $script:snDiff.invariants.verdict | Should -Be 'PASS'
        $script:snDiff.seatsCompared | Should -Be 12
        $script:snDiff.seatsDiffering | Should -Be 0
        $script:snRun.scenarioErrors | Should -Be 0
    }
    It '<Shape>, <Stack>: AUTOMATION_ACCOUNT at the whole annual cost' -ForEach @(
        foreach ($shape in 'nonGuestNeverSvcZero', 'nonGuestNeverSvcBlank') { foreach ($stack in 'ENTERPRISEPACK', 'SPE_E3') { @{ Shape = $shape; Stack = $stack } } }
    ) {
        $seat = Get-SnSeat $Shape $Stack
        @($seat.recs | Where-Object { $_.tag -eq 'AUTOMATION_ACCOUNT' }).Count | Should -Be 1
        (ConvertTo-StableDecimal $seat.annual) | Should -BeGreaterThan 0
        (ConvertTo-StableDecimal $seat.rowSav) | Should -Be (ConvertTo-StableDecimal $seat.annual)
    }
    # With a Teams web client as the one use, the Frontline move (080) books its own smaller figure, as it does on an ordinary name. Beside sent mail the
    # Teams-free suite (090) does (owner decision 2026-12-30). Read mail: the card suggests a shared mailbox, so nothing books beside it.
    It '<Shape>, <Stack>: the review card at EUR 0, the row at EUR <Row>' -ForEach @(
        @{ Shape = 'nonGuestNeverSvcSent';     Stack = 'ENTERPRISEPACK'; Row = 93.48d }
        @{ Shape = 'nonGuestNeverSvcSent';     Stack = 'SPE_E3';         Row = 38.88d }
        @{ Shape = 'nonGuestNeverSvcRead';     Stack = 'ENTERPRISEPACK'; Row = 0 }
        @{ Shape = 'nonGuestNeverSvcRead';     Stack = 'SPE_E3';         Row = 0 }
        @{ Shape = 'nonGuestNeverSvcTeamsWeb'; Stack = 'ENTERPRISEPACK'; Row = 221.88d }
        @{ Shape = 'nonGuestNeverSvcTeamsWeb'; Stack = 'SPE_E3';         Row = 366.96d }
    ) {
        $seat = Get-SnSeat $Shape $Stack
        @($seat.recs | Where-Object { $_.tag -eq 'AUTOMATION_ACCOUNT' }).Count | Should -Be 0
        $card = @($seat.recs | Where-Object { $_.tag -eq 'NEVER_SIGNED_IN' })
        $card.Count | Should -Be 1
        $card[0].tier | Should -Be 2
        (ConvertTo-StableDecimal $card[0].savings) | Should -Be 0
        (ConvertTo-StableDecimal $seat.rowSav) | Should -Be $Row
    }
    It 'a mailbox that only receives mail takes the shared-mailbox conversion: <Stack>' -ForEach @(@{ Stack = 'ENTERPRISEPACK' }, @{ Stack = 'SPE_E3' }) {
        $seat = Get-SnSeat 'nonGuestNeverSvcReceives' $Stack
        @($seat.recs | ForEach-Object { $_.tag }) | Should -Contain 'SHARED_MBX_CANDIDATE'
        @($seat.recs | ForEach-Object { $_.tag }) | Should -Not -Contain 'AUTOMATION_ACCOUNT'
        (ConvertTo-StableDecimal $seat.rowSav) | Should -Be (ConvertTo-StableDecimal $seat.annual)
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the default grid reaches cards 030 and 040 beside an automation reading with calendar use and beside a meeting count that cannot be read' {
    # Register items 2 and 5 (2026-12-25; cards 050 and 135 2026-12-30). Swept on the current tree twice (nothing else is compared), on Office 365 E3 and Microsoft 365 E3.
    BeforeAll {
        $script:hcOut = Join-Path $TestDrive 'held-cards-grid'
        $script:hcStacks = @('ENTERPRISEPACK', 'SPE_E3')
        $script:hcGrid = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $script:hcShapes = @($script:hcGrid.Shapes.Keys | Where-Object { $_ -cmatch 'MeetingUnread$|CalConv(Created|Zero)Auto$' } | Sort-Object)
        if ($script:hcShapes.Count -ne 13) { throw "expected the thirteen shapes, found $($script:hcShapes.Count): an empty list would sweep the whole grid" }
        $script:hcDiff = & (Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1') -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot `
            -Families 'Enterprise' -PstnData $true -Shapes $script:hcShapes -Stacks $script:hcStacks -OutputDirectory $script:hcOut -PassThru
        $script:hcRun = Get-Content (Join-Path $script:hcOut 'run-candidate.json') -Raw | ConvertFrom-Json
        function script:Get-HcSeat { param([string]$Shape, [string]$Stack) @($script:hcRun.seats | Where-Object { $_.shape -eq $Shape -and $_.stack -eq $Stack })[0] }
        function script:Get-HcTags { param($Seat) @($Seat.recs | ForEach-Object { $_.tag }) }
    }
    It 'sweeps clean: thirteen shapes on two stacks, every seat present, no scenario error, every trait key applied' {
        $script:hcDiff.invariants.verdict | Should -Be 'PASS'
        $script:hcDiff.seatsCompared | Should -Be 26
        $script:hcDiff.seatsDiffering | Should -Be 0
        $script:hcRun.scenarioErrors | Should -Be 0
        $script:hcRun.grid.PSObject.Properties.Name | Should -Contain 'unsupportedTraitKeys'
        @($script:hcRun.grid.unsupportedTraitKeys | Where-Object { $_ }).Count | Should -Be 0 -Because 'the automation reading is set on the seat, not dropped'
        $script:hcGrid.Traits['niAutomation'].NiSignatureVerdict | Should -BeExactly 'Automation'
        $script:hcGrid.Traits['calConvBlank'].Email.'Meeting Created Count' | Should -BeExactly ''
        $script:hcGrid.Traits['calConvBlank'].Email.'Receive Count' | Should -Be 150
    }
    It '030 beside an automation reading and calendar use offers no conversion and books nothing itself, the row at EUR <Row>: <Stack>' -ForEach @(
        @{ Stack = 'ENTERPRISEPACK'; Row = 93.48d }
        @{ Stack = 'SPE_E3';         Row = 38.88d }
    ) {
        $seat = Get-HcSeat 'nonGuestNeverCalConvCreatedAuto' $Stack
        (Get-HcTags $seat) | Should -Be @('NEVER_SIGNED_IN', 'TEAMS_UNBUNDLING')
        $seat.recs[0].tier | Should -Be 2
        (ConvertTo-StableDecimal $seat.recs[0].savings) | Should -Be 0
        (ConvertTo-StableDecimal $seat.rowSav) | Should -Be $Row -Because 'the Teams-free suite card books its own smaller figure beside the review card, as beside 040'
        (ConvertTo-StableDecimal $seat.annual) | Should -BeGreaterThan 0
    }
    It '040 beside an automation reading and calendar use keeps the stale sign-in card and offers no conversion, the row at EUR <Row>: <Stack>' -ForEach @(
        @{ Stack = 'ENTERPRISEPACK'; Row = 93.48d }
        @{ Stack = 'SPE_E3';         Row = 38.88d }
    ) {
        $seat = Get-HcSeat 'nonGuestDormantCalConvCreatedAuto' $Stack
        (Get-HcTags $seat) | Should -Contain 'STALE_SIGNIN'
        (Get-HcTags $seat) | Should -Not -Contain 'SHARED_MBX_CANDIDATE'
        (Get-HcTags $seat) | Should -Not -Contain 'AUTOMATION_ACCOUNT'
        (Get-HcTags $seat) | Should -Not -Contain 'DORMANT'
        (ConvertTo-StableDecimal $seat.rowSav) | Should -Be $Row -Because 'the Teams-free suite card books its own smaller figure beside the review card'
    }
    It '(control) without calendar use <Shape> books <Tag> at the whole annual cost: <Stack>' -ForEach @(
        foreach ($stack in 'ENTERPRISEPACK', 'SPE_E3') {
            @{ Shape = 'nonGuestNeverCalConvZeroAuto';   Tag = 'AUTOMATION_ACCOUNT';   Stack = $stack }
            @{ Shape = 'nonGuestDormantCalConvZeroAuto'; Tag = 'SHARED_MBX_CANDIDATE'; Stack = $stack }
        }
    ) {
        $seat = Get-HcSeat $Shape $Stack
        (Get-HcTags $seat) | Should -Be @($Tag)
        (ConvertTo-StableDecimal $seat.annual) | Should -BeGreaterThan 0
        (ConvertTo-StableDecimal $seat.rowSav) | Should -Be (ConvertTo-StableDecimal $seat.annual)
    }
    It 'a blank meeting cell holds <Tag> on <Shape> at Tier 2 and EUR 0, and no later card books: <Stack>' -ForEach @(
        foreach ($stack in 'ENTERPRISEPACK', 'SPE_E3') {
            @{ Shape = 'nonGuestNeverMeetingUnread';    Tag = 'NEVER_SIGNED_IN';    Stack = $stack }
            @{ Shape = 'nonGuestDormantMeetingUnread';  Tag = 'DORMANT';            Stack = $stack }
            @{ Shape = 'nonGuestSvcNeverMeetingUnread'; Tag = 'AUTOMATION_ACCOUNT'; Stack = $stack }
        }
    ) {
        $seat = Get-HcSeat $Shape $Stack
        (Get-HcTags $seat) | Should -Be @($Tag)
        $seat.recs[0].tier | Should -Be 2
        (ConvertTo-StableDecimal $seat.recs[0].savings) | Should -Be 0
        (ConvertTo-StableDecimal $seat.rowSav) | Should -Be 0
        (ConvertTo-StableDecimal $seat.annual) | Should -BeGreaterThan 0
    }
    It 'a blank meeting cell holds <Tag> on <Shape> at Tier 2 and EUR 0, the row at EUR <Row>: <Stack>' -ForEach @(
        foreach ($stack in 'ENTERPRISEPACK', 'SPE_E3') {
            @{ Shape = 'nonGuestNoActMeetingUnread';          Tag = 'NO_ACTIVITY';        Stack = $stack; Row = 0d }
            @{ Shape = 'nonGuestOdSyncStaleMeetingUnread';    Tag = 'BACKGROUND_SYNC';    Stack = $stack; Row = 0d }
            # Signed in, the move to Microsoft 365 F3 books its own smaller figure beside the held conversion, as beside a positive meeting count.
            @{ Shape = 'nonGuestForwardMeetingUnread';        Tag = 'FORWARDING_MAILBOX'; Stack = $stack; Row = $(if ($stack -eq 'SPE_E3') { 366.96d } else { 221.88d }) }
            @{ Shape = 'nonGuestDormantForwardMeetingUnread'; Tag = 'FORWARDING_MAILBOX'; Stack = $stack; Row = 0d }
        }
    ) {
        $seat = Get-HcSeat $Shape $Stack
        $card = @($seat.recs | Where-Object { $_.tag -eq $Tag })
        $card.Count | Should -Be 1
        $card[0].tier | Should -Be 2
        (ConvertTo-StableDecimal $card[0].savings) | Should -Be 0
        (ConvertTo-StableDecimal $seat.rowSav) | Should -Be $Row
        (ConvertTo-StableDecimal $seat.annual) | Should -BeGreaterThan 0
    }
    It '(control) a blank meeting cell does not hold the shared-mailbox conversion on <Shape>: <Stack>' -ForEach @(
        foreach ($stack in 'ENTERPRISEPACK', 'SPE_E3') { foreach ($shape in 'nonGuestNeverConvMeetingUnread', 'nonGuestDormantConvMeetingUnread') { @{ Shape = $shape; Stack = $stack } } }
    ) {
        $seat = Get-HcSeat $Shape $Stack
        (Get-HcTags $seat) | Should -Be @('SHARED_MBX_CANDIDATE')
        $seat.recs[0].tier | Should -Be 1
        (ConvertTo-StableDecimal $seat.rowSav) | Should -Be (ConvertTo-StableDecimal $seat.annual)
    }
}

Describe 'Invoke-SeatSweep.ps1 -- the default grid reaches the IMAP gate of 080, 081 and 205 (audit finding 10)' {
    # A Frontline kiosk mailbox has no IMAP access. exWebImap is exMeasuredWeb (the web-only measured mailbox every one of the three cards books on) with IMAP use
    # dated in the email app usage report; exWebImapPlan2Off also switches a standalone Exchange Online Plan 2 off. Swept on the current tree twice (nothing else
    # is compared), with the whole scenario set.
    BeforeAll {
        $script:igOut = Join-Path $TestDrive 'imap-grid'
        $script:igShapes = @('exMeasuredWeb', 'exWebImap', 'exWebImapPlan2Off')
        $script:igStacks = @('STANDARDPACK', 'SPE_E3', 'EXCHANGESTANDARD', 'STANDARDPACK+EXCHANGESTANDARD', 'SPE_E3+EXCHANGESTANDARD', 'STANDARDPACK+EXCHANGEENTERPRISE')
        $script:igGrid = Import-PowerShellDataFile -Path (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $script:igDiff = & (Join-Path $script:toolsDir 'Invoke-SeatSweep.ps1') -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot `
            -Families 'Enterprise' -PstnData $false -Shapes $script:igShapes -Stacks $script:igStacks -OutputDirectory $script:igOut -PassThru
        $script:igRun = Get-Content (Join-Path $script:igOut 'run-candidate.json') -Raw | ConvertFrom-Json
        function script:Get-IgSeat { param([string]$Shape, [string]$Stack) @($script:igRun.seats | Where-Object { $_.shape -eq $Shape -and $_.stack -eq $Stack })[0] }
        function script:Get-IgRec { param($Seat, [string]$Tag) , @($Seat.recs | Where-Object { $_.tag -eq $Tag }) }
        function script:Assert-IgHeld {
            param($Rec, [string]$Because)
            $Rec.Count | Should -Be 1 -Because $Because
            (ConvertTo-StableDecimal $Rec[0].savings) | Should -Be 0 -Because $Because
            $Rec[0].tier | Should -Be 2 -Because $Because
            $Rec[0].confidence | Should -Be 'Review' -Because $Because
        }
    }
    It 'sweeps clean: three shapes on six stacks, every seat present, no scenario error' {
        $script:igDiff.invariants.verdict | Should -Be 'PASS'
        $script:igDiff.seatsCompared | Should -Be 18
        $script:igDiff.seatsDiffering | Should -Be 0
        $script:igRun.scenarioErrors | Should -Be 0
        foreach ($shape in $script:igShapes) { foreach ($stack in $script:igStacks) { (Get-IgSeat $shape $stack) | Should -Not -BeNullOrEmpty -Because "$shape / $stack" } }
    }
    It 'the trait dates IMAP use beside Outlook on the web, and the twin differs in nothing else' {
        $script:igGrid.Traits.imapDated.EmailApp.'IMAP4 App' | Should -BeExactly '2026-11-20'
        $script:igGrid.Traits.imapDated.EmailApp.'Outlook For Web' | Should -BeExactly '2026-11-20'
        @($script:igGrid.Shapes.exWebImap) | Should -Be (@($script:igGrid.Shapes.exMeasuredWeb) + 'imapDated')
        @($script:igGrid.Shapes.exWebImapPlan2Off) | Should -Be (@($script:igGrid.Shapes.exWebImap) + 'disStandaloneP2')
    }
    It '081 books EUR 60.24 on Office 365 E1 without IMAP use and holds the move at EUR 0 with it' {
        $control = Get-IgSeat 'exMeasuredWeb' 'STANDARDPACK'
        (ConvertTo-StableDecimal (Get-IgRec $control 'FRONTLINE_DOWNGRADE')[0].savings) | Should -Be 60.24d
        (ConvertTo-StableDecimal $control.rowSav) | Should -Be 60.24d
        $seat = Get-IgSeat 'exWebImap' 'STANDARDPACK'
        Assert-IgHeld (Get-IgRec $seat 'FRONTLINE_DOWNGRADE') 'IMAP use and no other full Exchange plan'
        $seat.recs.Count | Should -Be 1
        (ConvertTo-StableDecimal $seat.rowSav) | Should -Be 0
    }
    It '080 books EUR 366.96 on Microsoft 365 E3 without IMAP use and holds the Frontline move with it; the move to Office 365 E1, which keeps IMAP, steps in' {
        $control = Get-IgSeat 'exMeasuredWeb' 'SPE_E3'
        (ConvertTo-StableDecimal (Get-IgRec $control 'FRONTLINE')[0].savings) | Should -Be 366.96d
        (ConvertTo-StableDecimal $control.rowSav) | Should -Be 366.96d
        $seat = Get-IgSeat 'exWebImap' 'SPE_E3'
        (Get-IgRec $seat 'FRONTLINE').Count | Should -Be 0
        Assert-IgHeld (Get-IgRec $seat 'FRONTLINE_BLOCKED') 'IMAP use and no other full Exchange plan'
        @($seat.recs | Where-Object { (ConvertTo-StableDecimal $_.savings) -gt 0 } | ForEach-Object { $_.tag }) | Should -Be @('E3_TO_E1') -Because 'Office 365 E1 carries Exchange Online Plan 1'
        (ConvertTo-StableDecimal $seat.rowSav) | Should -Be 371.64d
    }
    It '205 books EUR 21.24 on the standalone Plan 1 without IMAP use and writes no Kiosk card with it' {
        $control = Get-IgSeat 'exMeasuredWeb' 'EXCHANGESTANDARD'
        (ConvertTo-StableDecimal (Get-IgRec $control 'EXO_KIOSK')[0].savings) | Should -Be 21.24d
        $seat = Get-IgSeat 'exWebImap' 'EXCHANGESTANDARD'
        (Get-IgRec $seat 'EXO_KIOSK').Count | Should -Be 0
        (ConvertTo-StableDecimal $seat.rowSav) | Should -Be 0
    }
    It 'beside a Plan 2 that stays, 081 books the same EUR 60.24 with and without IMAP use, and holds once that plan is switched off' {
        foreach ($shape in 'exMeasuredWeb', 'exWebImap') {
            $seat = Get-IgSeat $shape 'STANDARDPACK+EXCHANGEENTERPRISE'
            $rec = Get-IgRec $seat 'FRONTLINE_DOWNGRADE'
            $rec.Count | Should -Be 1 -Because $shape
            (ConvertTo-StableDecimal $rec[0].savings) | Should -Be 60.24d -Because "$shape : the difference between Office 365 E1 and F3, the plan that stays is not priced"
            $rec[0].confidence | Should -Be 'Medium' -Because $shape
            (ConvertTo-StableDecimal $seat.rowSav) | Should -Be 60.24d -Because $shape
        }
        $off = Get-IgSeat 'exWebImapPlan2Off' 'STANDARDPACK+EXCHANGEENTERPRISE'
        Assert-IgHeld (Get-IgRec $off 'FRONTLINE_DOWNGRADE') 'the Plan 2 that would keep IMAP is switched off'
        (ConvertTo-StableDecimal $off.rowSav) | Should -Be 0
    }
    It 'a standalone Plan 1 the duplicate card takes keeps nothing: <Stack> holds <Tag> and the row books the duplicate<Also>' -ForEach @(
        @{ Stack = 'STANDARDPACK+EXCHANGESTANDARD'; Tag = 'FRONTLINE_DOWNGRADE'; Row = '42.00';  Also = '' }
        @{ Stack = 'SPE_E3+EXCHANGESTANDARD';       Tag = 'FRONTLINE_BLOCKED';   Row = '413.64'; Also = ' and the move to Office 365 E1' }
    ) {
        $seat = Get-IgSeat 'exWebImap' $Stack
        $duplicate = Get-IgRec $seat 'DUPLICATE'
        $duplicate.Count | Should -Be 1
        $duplicate[0].flaggedSkus | Should -BeExactly 'EXCHANGESTANDARD'
        (ConvertTo-StableDecimal $duplicate[0].savings) | Should -Be 42d
        Assert-IgHeld (Get-IgRec $seat $Tag) 'the Plan 1 is put forward for removal'
        (Get-IgRec $seat 'FRONTLINE').Count | Should -Be 0
        (ConvertTo-StableDecimal $seat.rowSav) | Should -Be ([decimal]::Parse($Row, [cultureinfo]::InvariantCulture))
    }
}

Describe 'C6 sparse policy controls' {
    BeforeAll {
        $script:scopeGrid = Import-PowerShellDataFile (Join-Path $script:toolsDir 'SeatSweep.Grid.psd1') -SkipLimitCheck
        $script:cases = Get-SweepScopeMatrix $script:scopeGrid
        $script:preScope = 'affb4784ad9e90f88ef4a4a014f2f1eca61c566c49ae1c0d5e3da2d99b4c998d'
        $script:preSafeguard = 'bea5b1eb7869fdae997d24e825b98636a6ee16edd0f6c175442d3414a5a958e7'
        function New-PolicyReport($Shape, $Id, $Before, $After, [switch]$Legacy) {
            $grid = @{unsupportedTraitKeys=@()}
            if ($Legacy) { $grid.unsupportedTraitKeys=@('scope.CaScopeEvidence') }
            $stack = 'SPE_E3'
            $marker = ''
            if ($Shape -eq 'scope-025-In') { $marker='EntraCAGeneral' }
            if ($Shape -eq 'scope-Standard-High') {
                $marker='AdminRoles;AdminRolesHighPriv'
                $stack='EXCHANGESTANDARD+OFFICESUBSCRIPTION'
            }
            $pair = @{shape=$Shape;stack=$stack;shared=@('','',$false,$false,$true,$true,$marker);baseline=$Before;candidate=$After}
            $meta = @{baseline=@{scopeFingerprint=$Id; grid=$grid}; candidate=@{grid=@{filtered=$true;scopeSeats=1}}}
            @{invariants=@{verdict='PASS'};meta=$meta;scopeCensus=@($pair)} | ConvertTo-Json -Depth 12 | ConvertFrom-Json
        }
    }
    It 'binds each report to the normalized tree inputs independently of order or label' {
        $seat = New-SwSeat -RowSav 0
        $left = New-SwRun -Label 'first' -Seats @($seat) -Files @{a='1';b='2'} -Scenarios $script:swScenarios
        $right = New-SwRun -Label 'second' -Seats @($seat) -Files @{b='2';a='1'} -Scenarios $script:swScenarios
        $diff = Compare-Sw -Baseline $left -Candidate $right
        $diff.meta.baseline.scopeFingerprint | Should -BeExactly '55c420c0f44ea4c6c84414bc15c0a2923ce2b03ae1e907fbcf20d131d735faff'
        $diff.meta.candidate.scopeFingerprint | Should -BeExactly $diff.meta.baseline.scopeFingerprint
        $right.files.b='3'
        (Compare-Sw -Baseline $left -Candidate $right).meta.candidate.scopeFingerprint | Should -Not -Be $diff.meta.baseline.scopeFingerprint
    }
    It 'checks both prices and states on a legacy inclusion and rejects a corrupted <_>' -ForEach @(
        'baseline','candidate','states','unknownReference','wrongSchema','missingFingerprint'
    ) {
        $retain = @{priority=20;tag='SHARED_MAILBOX_RETAIN';tier=2;confidence='High';savings=0;compliance=0;claim='';target='';targetMetadata=@{}}
        $card = @{priority=25;tag='NON_HUMAN_PREMIUM';tier=2;confidence='High';savings=393.24;compliance=0;claim='SPE_E3';target='';targetMetadata=@{}}
        $before = @{savings=393.24;compliance=0;cards=@($retain,$card);states=@()}
        $net = $card.Clone()
        $net.savings=316.32
        $net.confidence='Review'
        $after = @{savings=316.32;compliance=0;cards=@($retain,$net);states=@('Unknown','NotCovered','NotCovered','NotCovered')}
        $diff = New-PolicyReport 'scope-025-In' $script:preScope $before $after -Legacy
        (Get-SeatSweepGate $diff).errors | Should -BeNullOrEmpty
        switch ($_) {
            baseline { $diff.scopeCensus[0].baseline.savings=316.32 }
            candidate { $diff.scopeCensus[0].candidate.savings=393.24 }
            states { $diff.scopeCensus[0].baseline.states=$after.states }
            unknownReference { $diff.meta.baseline.scopeFingerprint='b'*64 }
            wrongSchema { $diff.meta.baseline.grid.unsupportedTraitKeys=@() }
            missingFingerprint { $diff.meta.baseline.scopeFingerprint='' }
        }
        (Get-SeatSweepGate $diff).failed | Should -BeTrue
    }
    It 'distinguishes legacy revisions on the same protected bundle' {
        $hygiene = @{priority=271;tag='NEVER_ACTIVATED';tier=2;confidence='Review';savings=0;compliance=0;claim='';target='';targetMetadata=@{}}
        $bundle = @{priority=278;tag='BUNDLE_OPPORTUNITY';tier=2;confidence='High';savings=83.16;compliance=0;claim='';target='';targetMetadata=@{}}
        $before = @{savings=83.16;compliance=0;cards=@($hygiene,$bundle);states=@()}
        $held = $bundle.Clone()
        $held.savings=0
        $held.confidence='Review'
        $after = @{savings=0;compliance=0;cards=@($hygiene,$held);states=@('NotCovered')*4}
        $diff = New-PolicyReport 'scope-Standard-High' $script:preSafeguard $before $after -Legacy
        $result = Get-SeatSweepGate $diff
        $result.errors | Should -BeNullOrEmpty
        ($result.notices -join ' ') | Should -Match 'override.*f15148d.*scope-Standard-High'
        ($result.notices -join ' ') | Should -Not -Match 'ShortOut|ShortRiskOut'
        $diff.meta.baseline.scopeFingerprint=$script:preScope
        (Get-SeatSweepGate $diff).failed | Should -BeTrue
        $diff.scopeCensus[0].baseline.savings=0
        $diff.scopeCensus[0].baseline.cards[1]=$held
        (Get-SeatSweepGate $diff).errors | Should -BeNullOrEmpty
        $diff.meta.baseline.scopeFingerprint=$script:preSafeguard
        (Get-SeatSweepGate $diff).failed | Should -BeTrue
    }
    It 'rejects a target-only substitution on the <Side> of <Priority>' -ForEach @(
        @{Priority=50;Side='baseline'},@{Priority=50;Side='candidate'},
        @{Priority=80;Side='baseline'},@{Priority=80;Side='candidate'}
    ) {
        $card = @{priority=$Priority;tag='NO_ACTIVITY';tier=1;confidence='Medium';savings=371.64;compliance=0;claim='';target='STANDARDPACK';targetMetadata=@{RightSizeTargetSku='STANDARDPACK'}}
        if ($Priority -eq 80) {
            $card.tag='FRONTLINE_RESCUE'; $card.tier=2; $card.claim='SPE_E3'
            $card.targetMetadata=@{PlanTargetSku='STANDARDPACK';ExchangeTargetSkus=@('STANDARDPACK')}
        }
        $arm = @{cards=@($card);savings=371.64;compliance=0;states=@('NotCovered')*4}
        $diff = New-PolicyReport "scope-0$Priority-Clear" ('a'*64) $arm $arm
        (Get-SeatSweepGate $diff).errors | Should -BeNullOrEmpty
        $diff.scopeCensus[0].$Side.cards[0].target='SPE_E3'
        (Get-SeatSweepGate $diff).errors | Should -Match "$Side card 0 target"
    }
    It 'detects <Fault> on the <Side> without a change to the primary plan or price' -ForEach @(
        @{Fault='substitution';Side='candidate'}, @{Fault='omission';Side='baseline'},
        @{Fault='extra purchase';Side='baseline'}, @{Fault='scalar';Side='candidate'},
        @{Fault='empty swap';Side='candidate'}, @{Fault='swap';Side='baseline'},
        @{Fault='relabel';Side='candidate'}, @{Fault='missing record';Side='baseline'}
    ) {
        $targets = @{ExchangeTargetSkus=@('STANDARDPACK');PlanTargetSku='STANDARDPACK'}
        $card = @{priority=80;tag='FRONTLINE_RESCUE';tier=2;confidence='Medium';savings=371.64;compliance=0;claim='SPE_E3'
            target='STANDARDPACK';targetMetadata=$targets}
        $arm = @{cards=@($card);savings=371.64;compliance=0;states=@('NotCovered')*4}
        $diff = New-PolicyReport 'scope-080-Clear' ('a'*64) $arm $arm
        $clean = Get-SeatSweepGate $diff
        $clean.errors | Should -BeNullOrEmpty
        ($clean.notices -join ' ') | Should -Not -Match 'override'
        $actual = $diff.scopeCensus[0].$Side.cards[0]
        $metadata = $actual.targetMetadata
        switch ($Fault) {
            substitution { $metadata.ExchangeTargetSkus[0]='EXCHANGEDESKLESS' }
            omission { $metadata.PSObject.Properties.Remove('ExchangeTargetSkus') }
            'extra purchase' { $metadata.ExchangeTargetSkus += 'EXCHANGEARCHIVE_ADDON' }
            scalar { $metadata.ExchangeTargetSkus='STANDARDPACK' }
            'empty swap' { $metadata | Add-Member SwapTargetSku '' }
            swap { $metadata | Add-Member SwapTargetSku 'SPE_E3' }
            relabel {
                $metadata.PSObject.Properties.Remove('PlanTargetSku')
                $metadata | Add-Member RightSizeTargetSku 'STANDARDPACK'
            }
            'missing record' { $actual.PSObject.Properties.Remove('targetMetadata') }
        }
        (Get-SeatSweepGate $diff).errors | Should -Match "$Side card 0 .*targetMetadata"
    }
    It 'rejects loss of the P1 replacement while the E1 plan and savings stay unchanged' {
        $targets = @{PlanTargetSku='STANDARDPACK';ExchangeTargetSkus=@('STANDARDPACK','AAD_PREMIUM')}
        $card = @{priority=80;tag='FRONTLINE_RESCUE';tier=2;confidence='Medium';savings=294.72;compliance=0
            claim='SPE_E3';target='STANDARDPACK';targetMetadata=$targets}
        $arm = @{cards=@($card);savings=294.72;compliance=0;states=@('Covered','NotCovered','NotCovered','NotCovered')}
        $diff = New-PolicyReport 'scope-080-Confirmed' ('a'*64) $arm $arm
        $diff.scopeCensus[0].shared[0]='Require MFA for all users'
        (Get-SeatSweepGate $diff).errors | Should -BeNullOrEmpty
        $diff.scopeCensus[0].candidate.cards[0].targetMetadata.ExchangeTargetSkus=@('STANDARDPACK')
        (Get-SeatSweepGate $diff).errors | Should -Match 'candidate card 0 targetMetadata ExchangeTargetSkus'
    }
    It 'captures simultaneous producer targets with an ordered purchase list and preserves key presence' {
        $worker = Join-Path $script:toolsDir 'SeatSweep.Worker.ps1'
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($worker,[ref]$null,[ref]$null)
        $definition = $ast.Find({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-SweepScopeTargetRecord'
        },$true)
        $definition | Should -Not -BeNullOrEmpty
        . ([scriptblock]::Create($definition.Extent.Text))
        $meta = @{ExchangeTargetSkus=@('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON');SwapTargetSku='SPE_E3'
            PlanTargetSku='STANDARDPACK';RightSizeTargetSku='';FlaggedSkus=@('OTHER')}
        $result = Get-SweepScopeTargetRecord $meta
        $result.Count | Should -Be 4
        $result.ExchangeTargetSkus | Should -BeExactly @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON')
        $result.SwapTargetSku | Should -BeExactly 'SPE_E3'
        $result.PlanTargetSku | Should -BeExactly 'STANDARDPACK'
        $result.Contains('RightSizeTargetSku') | Should -BeTrue
        $result.RightSizeTargetSku | Should -BeExactly ''
        (Get-SweepScopeTargetRecord @{}).Count | Should -Be 0
    }
    It 'pins the field-capable guest baseline and only the 17 declared changes' -Tag H5 {
        $book=Get-Content "$script:toolsDir/SeatSweep.Scope.json" -Raw | ConvertFrom-Json -AsHashtable
        $reference=$book.references['6d3f393ea33728ee85655aeb8f80806942bae9fd889b48d4b950f619ec68b8d9']
        $reference.commit | Should -BeExactly 'c5c98589192f85f2d766a661928ec66ff6d08a0e'
        $reference.legacy | Should -BeFalse
        $names=@('In','LowRoleIn','LowRoleOut','LowShortIn','MixedConfirmed','MixedIn','MixedRisk','MixedRiskOut',
            'MixedScoped','MixedScopedRisk','MixedUnavailable','RoleIn','RoleOut','ScopedIn','ShortIn','Unavailable' |
            ForEach-Object { "scope-125-$_" }) + 'scope-Offset-ScopedIn'
        @($reference.overrides.Keys | Sort-Object) | Should -BeExactly @($names | Sort-Object)
        foreach ($name in $names) {
            $entry=$book.controls[$name]
            $entry.states[0] | Should -BeExactly Unknown
            $entry.shared[0] | Should -BeExactly ''
            $old=$reference.overrides[$name]
            $offset=$name -eq 'scope-Offset-ScopedIn'
            $old.savings | Should -Be $(if ($offset) {393.24} else {434.04})
            $guest=@($old.cards | Where-Object { $_[1] -eq 'GUEST_REVIEW' })
            $guest.Count | Should -Be 1
            $guest[0][4] | Should -Be $(if ($offset) {76.92} else {434.04})
            # Rebuild each full historical record before mutating the current forecast.
            $legacy=$old | ConvertTo-Json -Compress -Depth 10 | ConvertFrom-Json -AsHashtable
            if ($offset) {
                $legacy.cards[1][3]='High'
                $legacy.cards[1][4]=393.24
                $legacy.cards[2][4]=0.0
            } elseif ($name -eq 'scope-125-MixedRiskOut') {
                $legacy.cards[0][3]='High'
            }
            ($entry.legacy | ConvertTo-Json -Compress -Depth 10) | Should -BeExactly ($legacy | ConvertTo-Json -Compress -Depth 10) -Because $name
            # Reconstruct the current record from its old value. No unrelated
            # claim, charge, tier, target or confidence change is allowed.
            $old.savings=if ($offset) {316.32} else {357.12}
            $guest[0][4]=if ($offset) {0.0} else {357.12}
            ($entry.current | ConvertTo-Json -Compress -Depth 10) | Should -BeExactly ($old | ConvertTo-Json -Compress -Depth 10) -Because $name
        }
    }
    It 'rejects a guest comparison with <_>' -Tag H5 -ForEach 'unknown legacy','wrong target','missing control','one cent','reversed','wrong baseline' {
        $id='6d3f393ea33728ee85655aeb8f80806942bae9fd889b48d4b950f619ec68b8d9'
        $card=@{priority=125;tag='GUEST_REVIEW';tier=2;confidence='Review';savings=434.04;compliance=0;claim='';target='';targetMetadata=@{}}
        $before=@{cards=@($card);savings=434.04;compliance=0;states=@('Unknown','NotCovered','NotCovered','NotCovered')}
        $after=$before.Clone()
        $after.cards=@($card.Clone())
        $after.savings=$after.cards[0].savings=357.12
        $diff=New-PolicyReport 'scope-125-In' $id $before $after
        $pair=$diff.scopeCensus[0]
        $pair.shared[6]='EntraCAGeneral'
        (Get-SeatSweepGate $diff).errors | Should -BeNullOrEmpty
        switch ($_) {
            'unknown legacy' {
                $diff.meta.baseline.scopeFingerprint='b'*64
                $diff.meta.baseline.grid.unsupportedTraitKeys=@('scope.CaScopeEvidence')
                $pair.baseline.states=@()
                $errorText='Unrecognized legacy'
            }
            'wrong target' { $pair.candidate.cards[0].target='STANDARDPACK'; $errorText='candidate card 0 target' }
            'missing control' { $diff.scopeCensus=@(); $errorText='Expected 1 Conditional Access controls' }
            'one cent' { $pair.candidate.cards[0].savings=357.13; $errorText='candidate card 0 savings' }
            'reversed' { $pair.baseline,$pair.candidate=$pair.candidate,$pair.baseline; $errorText='baseline savings' }
            'wrong baseline' { $diff.meta.baseline.scopeFingerprint='c'*64; $errorText='baseline savings' }
        }
        ((Get-SeatSweepGate $diff).errors -join ' ') | Should -Match $errorText
    }
    It 'allows a separately forecast field-capable reference only in the approved direction' {
        $card = @{priority=50;tag='NO_ACTIVITY';tier=1;confidence='Medium';savings=371.64;compliance=0;claim='';target='STANDARDPACK';targetMetadata=@{RightSizeTargetSku='STANDARDPACK'}}
        $arm = @{cards=@($card);savings=371.64;compliance=0;states=@('NotCovered')*4}
        $diff = New-PolicyReport 'scope-050-Clear' ('a'*64) $arm $arm
        $pair = $diff.scopeCensus[0]
        $pair.baseline.savings=371.65
        $pair.baseline.cards[0].savings=371.65
        (Get-SeatSweepGate $diff).failed | Should -BeTrue
        # A hypothetical one-cent change in a local forecast. No product price changes.
        Mock Get-SweepScopeForecast -ModuleName SeatSweep.Compare {
            $old = @{savings=371.65;compliance=0;cards=@(,@(50,'NO_ACTIVITY',1,'Medium',371.65,0,'','STANDARDPACK',@{RightSizeTargetSku='STANDARDPACK'}))}
            $ref = @{commit='1234567890';legacy=$false; overrides=@{'scope-050-Clear'=$old}}
            $now = @{savings=371.64;compliance=0;cards=@(,@(50,'NO_ACTIVITY',1,'Medium',371.64,0,'','STANDARDPACK',@{RightSizeTargetSku='STANDARDPACK'}))}
            $row = @{stack='SPE_E3';shared=@('','',$false,$false,$true,$true,'');states=@('NotCovered')*4;current=$now}
            @{references=@{('a'*64)=$ref};controls=@{'scope-050-Clear'=$row}}
        }
        $result = Get-SeatSweepGate $diff
        $result.errors | Should -BeNullOrEmpty
        ($result.notices -join ' ') | Should -Match 'override.*1234567.*scope-050-Clear'
        $pair.baseline,$pair.candidate=$pair.candidate,$pair.baseline
        (Get-SeatSweepGate $diff).failed | Should -BeTrue
        $pair.baseline=$pair.candidate
        (Get-SeatSweepGate $diff).errors | Should -Match 'candidate savings'
    }
    It 'keeps a second target visible even if the primary plan is unchanged' {
        Mock Get-SweepScopeForecast -ModuleName SeatSweep.Compare {
            $targets = @{PlanTargetSku='STANDARDPACK';SwapTargetSku='EXCHANGESTANDARD'}
            $now = @{savings=0;compliance=0;cards=@(,@(90,'SWAP',2,'Review',0,0,'','STANDARDPACK',$targets))}
            $row = @{stack='SPE_E3';shared=@('','',$false,$false,$true,$true,'');states=@('NotCovered')*4;current=$now}
            @{references=@{};controls=@{'scope-swap'=$row}}
        }
        $card = @{priority=90;tag='SWAP';tier=2;confidence='Review';savings=0;compliance=0;claim='';target='STANDARDPACK'
            targetMetadata=@{SwapTargetSku='EXCHANGESTANDARD';PlanTargetSku='STANDARDPACK'}}
        $arm = @{cards=@($card);savings=0;compliance=0;states=@('NotCovered')*4}
        $diff = New-PolicyReport 'scope-swap' ('a'*64) $arm $arm
        (Get-SeatSweepGate $diff).errors | Should -BeNullOrEmpty
        $diff.scopeCensus[0].candidate.cards[0].targetMetadata.SwapTargetSku='EXCHANGEDESKLESS'
        (Get-SeatSweepGate $diff).errors | Should -Match 'candidate card 0 targetMetadata SwapTargetSku'
    }
    It 'reports zero policy controls on a filtered core run' {
        $run = New-SwRun -Label 'core' -Seats @((New-SwSeat -RowSav 0)) -Files $script:swFiles -Scenarios $script:swScenarios
        $diff = Compare-Sw -Baseline $run -Candidate $run
        $diff.meta.candidate.grid = @{ filtered=$true; scopeSeats=0 }
        Format-SeatSweepMarkdown $diff | Should -Match '0 Conditional Access controls .*filtered'
        (Get-SeatSweepGate $diff).failed | Should -BeFalse
    }
    It 'checks the approved ledger for <_> on a reloaded control' -ForEach @(
        'cent','compliance','confidence','claim','extra','missing','state','tier','producer','baseline','shared','metadata','duplicate','emptyAmount','emptyCardAmount','lostGrid','noReference','missingTarget'
    ) {
        $cards=@(
            @{priority=20;tag='SHARED_MAILBOX_RETAIN';tier=2;confidence='High';savings=0;compliance=0;claim='';target='';targetMetadata=@{}}
            @{priority=25;tag='NON_HUMAN_PREMIUM';tier=2;confidence='High';savings=393.24;compliance=0;claim='SPE_E3';target='';targetMetadata=@{}}
        )
        $arm=@{cards=$cards;savings=393.24;compliance=0;states=@('NotCovered')*4}
        $pair=@{shape='scope-025-Clear';stack='SPE_E3';candidate=$arm;baseline=$arm;shared=@('','',$false,$false,$true,$true,'')}
        $report=@{invariants=@{verdict='PASS'};meta=@{baseline=@{scopeFingerprint='a'*64};candidate=@{grid=@{filtered=$true;scopeSeats=1}}};scopeCensus=@($pair)}
        $diff=$report | ConvertTo-Json -Depth 12 | ConvertFrom-Json
        (Get-SeatSweepGate $diff).errors | Should -BeNullOrEmpty
        $pair=$diff.scopeCensus[0]
        $c=$pair.candidate
        switch ($_) {
            cent { $c.savings=393.23 }
            compliance { $c.cards[0].compliance=0.01 }
            confidence { $c.cards[1].confidence='Medium' }
            claim { $c.cards[1].claim='' }
            extra { $c.cards += $c.cards[0] }
            missing { $c.cards=@($c.cards[1]) }
            state { $c.states[0]='Unknown' }
            tier { $c.cards[0].tier=1 }
            producer { $c.cards[1].priority=125 }
            baseline { $pair.baseline.cards[1].savings=393.25 }
            shared { $pair.shared[2]=$true }
            metadata { $diff.meta.candidate.grid.scopeSeats=0 }
            duplicate { $diff.scopeCensus += $pair }
            emptyAmount { $c.compliance='' }
            emptyCardAmount { $c.cards[0].savings='' }
            lostGrid { $diff.meta.candidate.grid.filtered=$false }
            noReference { $diff.meta.baseline.scopeFingerprint='' }
            missingTarget { $c.cards[0].PSObject.Properties.Remove('target') }
        }
        $gate=Get-SeatSweepGate $diff
        $gate.failed | Should -BeTrue
        $gate.verdict | Should -Be 'FAIL'
    }
    It 'pairs both directions with a measured negative for every priced route' {
        foreach ($route in '025','050','080','110','125','200','255','256','260') {
            foreach ($mode in 'Clear','In','Out','RiskIn','RiskOut','Unavailable','ScopedIn','ScopedOut','ScopedRiskIn','ScopedRiskOut','ConfirmedRisk','ConfirmedScopedRisk') {
                $script:cases.ContainsKey("scope-$route-$mode") | Should -BeTrue -Because "$route $mode"
            }
        }
    }
    It 'crosses every priced route with role-only, mixed, risk and low privilege twins' {
        foreach ($route in '025','050','080','200','255','256','260','110','125') {
            foreach ($mode in 'RoleIn','RoleOut','RoleRiskIn','RoleRiskOut','ShortIn','ShortOut','LowShortOut','ShortRiskOut','LowShortRiskOut','MixedOut','MixedRiskOut') {
                $script:cases.ContainsKey("scope-$route-$mode") | Should -BeTrue -Because "$route $mode"
            }
        }
        foreach ($mode in 'Pim','Governance','ShortRiskOut','LowShortRiskOut') {
            $script:cases.ContainsKey("scope-StepUp-$mode") | Should -BeTrue
        }
    }
    It 'keeps the role, guest, compliance and claimant pairs in the sparse census' {
        $script:cases.Count | Should -Be 396
        foreach ($route in '110','125') {
            foreach ($state in 'Short','Role','Holder','LowShort','LowRole','LowHolder') {
                foreach ($direction in 'In','Out','RiskIn','RiskOut') {
                    $script:cases.ContainsKey("scope-$route-$state$direction") | Should -BeTrue
                }
            }
        }
        foreach ($route in 'Basic','Standard','StepUp') {
            foreach ($state in 'Clear','High','Low','ShortOut','LowShortOut') {
                $script:cases.ContainsKey("scope-$route-$state") | Should -BeTrue
            }
        }
    }
    It 'rejects a missing or duplicated census in a stored report' {
        $diff=@{meta=@{candidate=@{grid=@{scopeSeats=2}}}; scopeCensus=@()}
        (Get-SeatSweepGate $diff).failed | Should -BeTrue
        $diff.scopeCensus=@(@{shape='duplicate'},@{shape='duplicate'})
        (Get-SeatSweepGate $diff).failed | Should -BeTrue
    }
    It 'keeps core-only filters separate and respects an explicit policy shape plus stack' {
        $only=Get-SweepScopeMatrix $script:scopeGrid @('scope-025-ScopedIn') @('SPE_E3')
        $only.Count | Should -Be 1
        (Get-SweepScopeMatrix $script:scopeGrid -Families Enterprise).Count | Should -Be 0
        (Get-SweepScopeMatrix $script:scopeGrid -Shapes scope-025-ScopedIn -Pstn @($false)).Count | Should -Be 0
        @($script:cases.Keys -like 'scope-200-*').Count | Should -Be 40
        $script:cases['scope-200-Pim'].Traits | Should -Contain pimGap
        $script:cases['scope-200-Governance'].Traits | Should -Contain govUnknownDiscovery
    }
    It 'preserves the matched unpriced suite on both O3 controls' {
        $script:cases['scope-Boundary-ScopedIn'].Stack | Should -BeExactly 'O365_BUSINESS_PREMIUM+M365EDU_A3_FACULTY'
        $script:cases['scope-Unpriced-ScopedIn'].Stack | Should -BeExactly 'AAD_PREMIUM_P2+M365EDU_A3_FACULTY'
    }
}

Describe 'C6 evidence overlay' {
    BeforeAll {
        $tokens=$errors=$null
        $ast=[Management.Automation.Language.Parser]::ParseFile("$script:toolsDir/SeatSweep.Worker.ps1",[ref]$tokens,[ref]$errors)
        $fn=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Initialize-SweepScopeEvidence'},$true)
        . ([scriptblock]::Create($fn.Extent.Text))
        $script:grid6=Import-PowerShellDataFile "$script:toolsDir/SeatSweep.Grid.psd1" -SkipLimitCheck
    }
    It 'never infers the number of confirmed policies from a compound label' {
        $ctx=[UserContext]::new()
        $ctx.CaPolicies='First; Second'
        { Initialize-SweepScopeEvidence $ctx @{} } | Should -Throw '*single policy*'
    }
    It 'adds only the view, preserving every shared property including earlier missing markers' {
        foreach ($case in (Get-SweepScopeMatrix $script:grid6).Values) {
            $ctx=[UserContext]::new()
            $ctx.MissingDataSources=@('Earlier')
            $tenant=$script:grid6.Tenant.Clone()
            $overlay=$null
            foreach ($trait in $case.Traits) {
                $bag=$script:grid6.Traits[$trait]
                foreach ($k in $bag.Keys) {
                    if ($k -eq '_Scope') { $overlay=$bag[$k] }
                    elseif ($k -eq '_Tenant') { foreach ($name in $bag[$k].Keys) { $tenant[$name]=$bag[$k][$name] } }
                    elseif ($k -eq '_ScopeMarkers') { $ctx.MissingDataSources+=$bag[$k] }
                    elseif ($k -eq 'MissingDataSources') { $ctx.MissingDataSources+=$bag[$k] }
                    elseif (-not $k.StartsWith('_')) { $ctx.$k=$bag[$k] }
                }
            }
            $before=ConvertTo-Json @($ctx,$tenant) -Depth 10 -Compress
            Initialize-SweepScopeEvidence $ctx $overlay
            $ctx.CaScopeEvidence.Source | Should -Be Mapped
            $ctx.CaScopeEvidence=$null
            (ConvertTo-Json @($ctx,$tenant) -Depth 10 -Compress) | Should -BeExactly $before
        }
    }
}

Describe 'C6 census transfer' {
    It 'reports exact decimal movements after reloading the worker JSON' {
        $case=@{ 'scope-025-In'=@{Family='Enterprise'; Stack='SPE_E3'; Traits=@('unknownGeneral')} }
        $arms=foreach ($amount in 393.24,316.32) {
            $s=New-SwSeat -Shape scope-025-In -RowSav $amount
            $s | Add-Member scope @{shared=@('same'); states=@('Unknown','NotCovered','NotCovered','NotCovered')}
            New-SwRun -Seats @($s) | ConvertTo-Json -Depth 8 | ConvertFrom-Json
        }
        $report=Compare-SeatSweepRuns $arms[0] $arms[1] -ScopeCases $case
        $report.scopeCensus[0].savingsDelta | Should -Be (-76.92d)
    }
    It 'rejects a missing policy observation instead of issuing a verdict' {
        $case=@{ 'scope-025-In'=@{Family='Enterprise'; Stack='SPE_E3'} }
        { Compare-SeatSweepRuns -Baseline (New-SwRun) -Candidate (New-SwRun) -ScopeCases $case } | Should -Throw '*Missing scope seat*'
    }
}

Describe 'C6 worker witnesses' {
    BeforeAll {
        $grid=Import-PowerShellDataFile "$script:toolsDir/SeatSweep.Grid.psd1" -SkipLimitCheck
        $script:witnesses=Get-SweepScopeMatrix $grid
        $path=Join-Path $TestDrive scope
        # The same tree isolates transfer. The directional tests run the real
        # mapper on separate Git and working copies.
        $null=& "$script:toolsDir/Invoke-SeatSweep.ps1" -BaselinePath $script:repoRoot -CandidatePath $script:repoRoot `
            -Shapes @($script:witnesses.Keys) -OutputDirectory $path -WorkersPerTree 2 -PassThru
        $script:report6=Get-Content "$path/seat-sweep.json" -Raw | ConvertFrom-Json
        $script:baseline6=Get-Content "$path/run-baseline.json" -Raw | ConvertFrom-Json
        $script:candidate6=Get-Content "$path/run-candidate.json" -Raw | ConvertFrom-Json
        $script:observed6=@{}
        foreach ($pair in $script:report6.scopeCensus) { $script:observed6.Add($pair.shape,$pair) }
        function script:Get-ScopeCard($Name,$Tag) {
            $cards=@($script:observed6["scope-$Name"].candidate.cards | Where-Object tag -eq $Tag)
            $cards.Count | Should -Be 1 -Because "$Name $Tag"
            $cards[0]
        }
    }
    It 'writes every unchanged seat with its actual states to the CI artifact' {
        (Get-SeatSweepGate $script:report6).failed | Should -BeFalse
        $script:report6.seatsCompared | Should -Be 396
        $script:observed6.Count | Should -Be 396
        $script:report6.seatsDiffering | Should -Be 0
        $script:candidate6.grid.unsupportedTraitKeys | Should -BeNullOrEmpty
        foreach ($shape in $script:witnesses.Keys) {
            $pair=$script:observed6[$shape]
            $pair.candidate.states.Count | Should -Be 4
            $pair.baseline.states | Should -Be $pair.candidate.states
            $pair.stack | Should -BeExactly $script:witnesses[$shape].Stack
        }
        $script:observed6['scope-025-ScopedIn'].candidate.states | Should -Be @('Unknown','Unknown','NotCovered','NotCovered')
        $script:observed6['scope-200-ScopedRiskIn'].candidate.states | Should -Be @('NotCovered','NotCovered','Unknown','Unknown')
        $script:observed6['scope-200-ConfirmedScopedRisk'].candidate.states | Should -Be @('NotCovered','NotCovered','Covered','Covered')
        $script:observed6['scope-050-MixedUnavailable'].shared[6] | Should -BeExactly 'AdminRoles;EntraCARoles;EntraRiskCARoles;EntraCA'
        $script:observed6['scope-050-MixedUnavailable'].shared[4] | Should -BeFalse
    }
    It 'rejects a skipped candidate view and unequal control fields' {
        $s=$script:candidate6.seats[0].scope
        $saved=$s.states
        try {
            $s.states=@()
            { Compare-SeatSweepRuns $script:baseline6 $script:candidate6 -ScopeCases $script:witnesses } | Should -Throw '*Missing candidate evidence*'
            $s.states=$saved
            $s.shared[0]='changed'
            { Compare-SeatSweepRuns $script:baseline6 $script:candidate6 -ScopeCases $script:witnesses } | Should -Throw '*Unequal scope inputs*'
        } finally { $s.states=$saved; $s.shared[0]=$script:baseline6.seats[0].scope.shared[0] }
    }
    It 'reaches E1 and rescue with real target metadata' {
        foreach ($direction in 'ScopedIn','ScopedOut') {
            $amount=if ($direction -eq 'ScopedIn') { 371.64 } else { 294.72 }
            foreach ($tag in 'NO_ACTIVITY','FRONTLINE_RESCUE') {
                $route=if ($tag -eq 'NO_ACTIVITY') { '050' } else { '080' }
                $card=Get-ScopeCard "$route-$direction" $tag
                $card.target | Should -BeExactly 'STANDARDPACK'
                $card.savings | Should -Be $amount
                $card.confidence | Should -Be Review
            }
        }
    }
    It 'transfers Exchange purchase lists independently from the primary target on both arms' {
        foreach ($side in 'baseline','candidate') {
            $rescue = $script:observed6['scope-080-Clear'].$side.cards[0]
            $rescue.targetMetadata.PlanTargetSku | Should -BeExactly 'STANDARDPACK'
            $rescue.targetMetadata.ExchangeTargetSkus | Should -BeExactly @('STANDARDPACK')
            $kiosk = @($script:observed6['scope-Standard-Clear'].$side.cards | Where-Object priority -eq 205)
            $kiosk.Count | Should -Be 1
            $kiosk[0].target | Should -BeExactly ''
            $kiosk[0].targetMetadata.ExchangeTargetSkus | Should -BeExactly @('EXCHANGEDESKLESS')
        }
    }
    It 'distinguishes the O3 boundary, unpriced source and guest offset' {
        $card=Get-ScopeCard Boundary-ScopedIn NON_HUMAN_PREMIUM
        $card.savings | Should -Be 70.08
        $card.claim | Should -BeExactly O365_BUSINESS_PREMIUM
        $card.confidence | Should -Be Review
        (Get-ScopeCard Unpriced-ScopedIn NON_HUMAN_PREMIUM).savings | Should -Be 0
        (Get-ScopeCard Offset-ScopedIn GUEST_REVIEW).savings | Should -Be 0
        (Get-ScopeCard Offset-ScopedIn NON_HUMAN_PREMIUM).savings | Should -Be 316.32
        $script:observed6['scope-Offset-ScopedIn'].candidate.savings | Should -Be 316.32
        (Get-ScopeCard 025-ScopedIn NON_HUMAN_PREMIUM).savings | Should -Be 316.32
    }
    It 'retains O4 charges and protects the independent survivors and later claims' {
        (Get-ScopeCard 125-RoleOut GUEST_REVIEW).savings | Should -Be 357.12
        (Get-ScopeCard 125-ShortOut GUEST_REVIEW).savings | Should -Be 357.12
        (Get-ScopeCard 110-ShortOut CA_COMPLIANCE).compliance | Should -Be 76.92
        (Get-ScopeCard 110-ShortOut CA_COMPLIANCE).confidence | Should -Be Review
        (Get-ScopeCard 255-LowShortOut E3_TO_E1).savings | Should -Be 294.72
        (Get-ScopeCard 255-LowShortOut E3_TO_E1).confidence | Should -Be Review
        (Get-ScopeCard StepUp-LowShortOut E3_TO_E1).savings | Should -Be 371.64
        (Get-ScopeCard StepUp-LowShortOut E3_TO_E1).confidence | Should -Be Medium
        (Get-ScopeCard StepUp-High ENTRA_BUNDLE).savings | Should -Be 58.08
        (Get-ScopeCard Basic-High BUNDLE_OPPORTUNITY).savings | Should -Be 27.72
        (Get-ScopeCard Standard-High BUNDLE_OPPORTUNITY).savings | Should -Be 0
        (Get-ScopeCard Standard-Low APPS_ARBITRAGE).savings | Should -Be 55.44
    }
    It 'separates suppressed, held, and priced outcomes' {
        (Get-ScopeCard 256-ScopedOut EXO_ONLY_DOWNGRADE).savings | Should -Be 277.44
        (Get-ScopeCard 200-Pim ENTRA_P2_DOWNGRADE).savings | Should -Be 32.76
        (Get-ScopeCard 200-Governance ENTRA_P2_DOWNGRADE).savings | Should -Be 0
        (Get-ScopeCard 260-ScopedIn BIZ_PREMIUM_WASTE).savings | Should -Be 76.32
        @($script:observed6['scope-260-ScopedOut'].candidate.cards | Where-Object tag -eq BIZ_PREMIUM_WASTE).Count | Should -Be 0
        @($script:observed6['scope-200-ScopedRiskOut'].candidate.cards | Where-Object tag -eq ENTRA_P2_DOWNGRADE).Count | Should -Be 0
    }
}
