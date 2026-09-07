#Requires -Version 7.0
<#
.SYNOPSIS
    The per-tree half of the seat sweep: runs the FULL scenario set of ONE tree over the grid
    and writes every seat's outcome as JSON. Invoked only by tools/Invoke-SeatSweep.ps1.
.DESCRIPTION
    This file carries no `using module` line on purpose. [UserContext] and [Recommendation]
    must come from the SWEPT tree's modules/Classes.psm1, and `using module` resolves at parse
    time with a literal path -- so the orchestrator writes a two-line wrapper per tree
    (`using module '<tree>\modules\Classes.psm1'` then a call to this script) and runs it in
    its own pwsh. A child per tree is also what keeps two trees' classes apart: `using module`
    pins a class for the session.

    Per seat, in the audit's own order: the tree's Invoke-Scenarios (priority order, prior
    results, tenant context) -> Get-PrimaryCategory -> Build-UserRow. The seat is built the way
    tests/Scenarios.Tests.ps1 builds one -- New-BaseUserContext's fields, Set-CtxEffectiveFromRows's
    SuiteIncludes expansion, Merge-UserCapabilities -- from the grid's Base and traits.

    Alongside the seats the run records what the comparator needs to attribute a change: the
    scenario catalogue with the tags each file can emit (top-level Tag plus every rec-level .Tag
    literal, scanned with tests/ScenarioTagScanner.psm1), and a content SHA-256 (CR LF folded to
    LF) per scenario, module and catalogue file of the swept tree.
.PARAMETER JobPath
    A JSON job the orchestrator wrote: Root (the tree), GridPath, OutPath, Label, ScannerPath,
    and the optional subset filters Families / PstnData / Shapes / Stacks.
.OUTPUTS
    None to the pipeline. The JSON run at the job's OutPath; progress lines on stdout.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$JobPath
)

# This script's own scope only: the engine's functions and the scenario scriptblocks run in the
# modules' session state, so this cannot make a scenario stricter than the audit runs it (the
# orchestrator M365-LOA-v08.ps1 sets no strict mode). Version 2 is what the review prototypes ran.
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

$job = [System.IO.File]::ReadAllText($JobPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
$Root = [string]$job.Root
$GridPath = [string]$job.GridPath
$OutPath = [string]$job.OutPath
$Label = [string]$job.Label
$ScannerPath = [string]$job.ScannerPath
# Unary comma on every array return: a function unrolls a one-element array into a scalar,
# and a scalar has no .Count under strict mode.
function Get-JobList { param($Value) if ($null -eq $Value) { return , @() } return , @($Value | Where-Object { $null -ne $_ }) }
$filterFamilies = Get-JobList $job.Families
$filterPstn = Get-JobList $job.PstnData
$filterShapes = Get-JobList $job.Shapes
$filterStacks = Get-JobList $job.Stacks

if (-not (Test-Path (Join-Path $Root 'modules\Classes.psm1'))) { throw "Not a sweepable tree (no modules\Classes.psm1): $Root" }
if (-not (Test-Path $ScannerPath)) { throw "ScenarioTagScanner.psm1 not found at $ScannerPath" }

Import-Module (Join-Path $Root 'modules\Classes.psm1') -Force
Import-Module (Join-Path $Root 'modules\Helpers.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\ScenarioEngine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\OutputWriter.psm1') -Force -DisableNameChecking
Import-Module $ScannerPath -Force
# The comparator's file hash: one definition for the worker that records a hash and the diff
# that compares it (the worker always comes from the invoking repository's tools/).
Import-Module (Join-Path $PSScriptRoot 'SeatSweep.Compare.psm1') -Force

$skuData = Initialize-SkuData -ScriptRoot $Root
$allScenarios = @(Import-Scenarios -Path (Join-Path $Root 'scenarios'))
if ($allScenarios.Count -eq 0) { throw "No scenario loaded from $Root\scenarios" }
Reset-ScenarioErrorTotal

$grid = Import-PowerShellDataFile -Path $GridPath

# -- subset filters: a name that is not in the grid is a typo, never a silent empty sweep --
function Select-GridItems {
    param([string]$What, [string[]]$All, [string[]]$Wanted)
    if ($Wanted.Count -eq 0) { return , $All }
    $missing = @($Wanted | Where-Object { $_ -notin $All })
    if ($missing.Count -gt 0) { throw "$What not in the grid: $($missing -join ', ')" }
    return , @($All | Where-Object { $_ -in $Wanted })
}
$families = Select-GridItems -What 'Families' -All @($grid.Families) -Wanted $filterFamilies
$shapeNames = @($grid.Shapes.Keys)
[array]::Sort($shapeNames, [StringComparer]::Ordinal)
$shapes = Select-GridItems -What 'Shapes' -All $shapeNames -Wanted $filterShapes
$stackKeys = @($grid.Stacks | ForEach-Object { @($_) -join '+' })
$stackWanted = Select-GridItems -What 'Stacks' -All $stackKeys -Wanted $filterStacks
$stacks = @($grid.Stacks | Where-Object { (@($_) -join '+') -in $stackWanted })
$pstnStates = @($grid.PstnData | ForEach-Object { [bool]$_ })
if ($filterPstn.Count -gt 0) {
    $wantedPstn = @($filterPstn | ForEach-Object { [bool]$_ })
    $pstnStates = @($pstnStates | Where-Object { $_ -in $wantedPstn })
    if ($pstnStates.Count -eq 0) { throw 'PstnData filter selects no state of the grid' }
}

# -- the scenario catalogue with the tags each file can emit --
$scenarioInfo = [System.Collections.Generic.List[object]]::new()
foreach ($def in $allScenarios) {
    $file = [string]$def['_SourceFile']
    $emits = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $lines = [System.IO.File]::ReadAllLines((Join-Path (Join-Path $Root 'scenarios') $file))
    foreach ($l in $lines) { foreach ($cand in (Get-ScenarioTagCandidatesInLine -Line $l)) { [void]$emits.Add($cand) } }
    $top = Get-ScenarioTopLevelTag -Lines $lines
    if ($top) { [void]$emits.Add($top) }
    [void]$emits.Add([string]$def.Tag)
    $emitList = @($emits); [array]::Sort($emitList, [StringComparer]::Ordinal)
    $scenarioInfo.Add([ordered]@{ file = $file; tag = [string]$def.Tag; priority = [int]$def.Priority; tier = [int]$def.Tier; emits = $emitList })
}

# -- file hashes of what the sweep depends on --
# Content hashes, CR LF folded to LF (Get-SweepFileHash): the comparator attributes every change
# to the files whose hash moved and softens the outside-touched FAIL to an advisory when a
# module or catalogue file did, so a tree that differs from the other in line endings alone (a
# copy made by an editor, a Python write or an archive extracted without conversion) must not
# read as every file modified. It did, under -BaselinePath, on the PR #262 review rounds.
$files = [ordered]@{}
$hashOf = { param([string]$p) Get-SweepFileHash -Path $p }
foreach ($f in (Get-ChildItem -Path (Join-Path $Root 'scenarios') -Filter '*.ps1' | Sort-Object Name)) { $files["scenarios/$($f.Name)"] = & $hashOf $f.FullName }
foreach ($f in (Get-ChildItem -Path (Join-Path $Root 'modules') -Filter '*.psm1' | Sort-Object Name)) { $files["modules/$($f.Name)"] = & $hashOf $f.FullName }
foreach ($n in @('M365SkuData.json', 'M365SkuPricing.csv')) { $p = Join-Path $Root $n; if (Test-Path $p) { $files[$n] = & $hashOf $p } }

# -- seat builders --
function New-SweepTenant {
    param([string]$Family, [bool]$WithPstn)
    $t = @{}
    foreach ($k in $grid.Tenant.Keys) {
        $v = $grid.Tenant[$k]
        if ($v -is [System.Collections.IDictionary]) { $v = $v.Clone() } elseif ($v -is [array]) { $v = @($v) }
        $t[$k] = $v
    }
    $t.SkuData = $skuData
    $t.TenantFamily = $Family
    $t.Lookups = @{ Activations = @{} }
    if ($WithPstn) {
        $t.AvailableData = @($t.AvailableData) + 'PstnData'
        foreach ($k in $grid.TenantWithPstn.Keys) {
            $v = $grid.TenantWithPstn[$k]
            if ($v -is [System.Collections.IDictionary]) { $v = $v.Clone() }
            $t[$k] = $v
        }
    }
    return $t
}

# Trait keys naming a [UserContext] property THIS tree's class does not declare. A grid is
# written for the current class, and a baseline tree may predate a field (the b2bInvited
# trait's IsB2BInvitedGuest against v0.9.220): the property is left at its class default
# there -- the seat as that tree knew it -- and the key is recorded in the run JSON and
# printed, never thrown (a throw would abort the whole baseline run) and never silent (the
# orchestrator and the markdown name it). A misspelled key cannot hide behind this on the
# candidate side: tests/SeatSweep.Tests.ps1 pins every trait key against the current class.
$unsupportedTraitKeys = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
function New-SweepContext {
    param([string[]]$Skus, [string]$Shape)
    $ctx = [UserContext]::new()
    foreach ($k in $grid.Base.Keys) { $ctx.$k = $grid.Base[$k] }
    $drop = [System.Collections.Generic.List[string]]::new()
    $mac = $false
    foreach ($traitName in @($grid.Shapes[$Shape])) {
        $bag = $grid.Traits[$traitName]
        foreach ($k in $bag.Keys) {
            if ($k -eq '_DropTokens') { foreach ($tok in @($bag[$k])) { $drop.Add([string]$tok) } }
            elseif ($k -eq '_MacActivation') { $mac = [bool]$bag[$k] }
            elseif ($k.StartsWith('_')) { throw "Unknown worker op '$k' in trait '$traitName'" }
            elseif ($null -eq $ctx.PSObject.Properties[$k]) { [void]$unsupportedTraitKeys.Add("$traitName.$k") }
            else { $ctx.$k = $bag[$k] }
        }
    }
    $ctx.SkuList = $Skus
    $monthly = [decimal]0
    foreach ($s in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $s) }
    $ctx.MonthlyCost = [math]::Round($monthly, 2)
    $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
    $ctx.LicenseFriendly = ($Skus -join '+')
    $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $si = $skuData.SuiteIncludes
    foreach ($sku in $Skus) {
        [void]$ctx.EffectiveSkuSet.Add($sku)
        if ($si.ContainsKey($sku)) { foreach ($inc in $si[$sku]) { [void]$ctx.EffectiveSkuSet.Add($inc) } }
    }
    foreach ($tok in $drop) { [void]$ctx.EffectiveSkuSet.Remove($tok) }
    # Capabilities come from the held SKUs' profiles, disabled plans or not -- exactly as the
    # audit builds them (UserContext.psm1: Merge-UserCapabilities -SkuList; disabled plans are
    # applied to EffectiveSkuSet only). A scenario that must see a disabled plan reads
    # EffectiveSkuSet, and a sweep that masked Capabilities here would not be the audit.
    $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
    $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
    return @{ Ctx = $ctx; MacActivation = $mac }
}

function Get-SweepTextHash {
    param([string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes([string]$Text))
        return ([System.BitConverter]::ToString($bytes).Replace('-', '').Substring(0, 12)).ToLowerInvariant()
    } finally { $sha.Dispose() }
}

# -- the sweep --
$seatCount = $families.Count * $pstnStates.Count * $shapes.Count * $stacks.Count
Write-Host "[$Label] $Root : $($families.Count) families x $($pstnStates.Count) pstn x $($shapes.Count) shapes x $($stacks.Count) stacks = $seatCount seats, $($allScenarios.Count) scenarios"
$seats = [System.Collections.Generic.List[object]]::new()
$done = 0
foreach ($family in $families) {
    foreach ($withPstn in $pstnStates) {
        foreach ($shape in $shapes) {
            foreach ($stack in $stacks) {
                $skus = [string[]]@($stack)
                $built = New-SweepContext -Skus $skus -Shape $shape
                $ctx = $built.Ctx
                $tenant = New-SweepTenant -Family $family -WithPstn $withPstn
                if ($built.MacActivation) {
                    $tenant.Lookups = @{ Activations = @{ ($ctx.UPN) = @([PSCustomObject]@{
                        'Product Type' = 'Microsoft 365 Apps for enterprise'; Windows = 0; Mac = 1; iOS = 1; Android = 0 }) } }
                }
                $recs = @(Invoke-Scenarios -Scenarios $allScenarios -Context $ctx -TenantContext $tenant)
                $primary = Get-PrimaryCategory -Results $recs
                $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory $primary
                $recList = [System.Collections.Generic.List[object]]::new()
                foreach ($r in $recs) {
                    $flagged = ''
                    if ($r.Metadata -and $r.Metadata.ContainsKey('FlaggedSkus')) { $flagged = (@($r.Metadata.FlaggedSkus) | Sort-Object) -join ',' }
                    # hasHatch is the guard's own admission test (the KEY is present, whatever its
                    # value); hatch carries the value for the diff.
                    $hasHatch = [bool]($r.Metadata -and $r.Metadata.ContainsKey('NoActRightsizeSave'))
                    $hatch = ''
                    if ($hasHatch) { $hatch = [string]$r.Metadata.NoActRightsizeSave }
                    $recList.Add([ordered]@{
                        tag = [string]$r.Tag; tier = [int]$r.Tier; savings = [decimal]$r.Savings; confidence = [string]$r.Confidence
                        priority = [int]$r.Priority; flaggedSkus = $flagged; hatch = $hatch; hasHatch = $hasHatch
                        complianceCost = [decimal]$r.ComplianceCost
                        category = [string]$r.Category; textHash = (Get-SweepTextHash -Text ([string]$r.Text))
                    })
                }
                $seats.Add([ordered]@{
                    seat = "$family/pstn=$withPstn/$shape/$($skus -join '+')"
                    family = $family; pstn = $withPstn; shape = $shape; stack = ($skus -join '+')
                    annual = [decimal]$ctx.AnnualCost
                    rowSav = [decimal]$row.'Estimated Annual Savings (EUR)'
                    rowComp = [decimal]$row.'Estimated Compliance Cost (EUR)'
                    breakdown = [string]$row.'Savings Breakdown'
                    allTags = [string]$row.'All Tags'
                    primary = [string]$primary
                    tier = [string]$row.'Assessment Tier'
                    recs = $recList.ToArray()
                })
                $done++
                if (($done % 500) -eq 0) { Write-Host "[$Label] $done / $seatCount seats ($([int]$stopwatch.Elapsed.TotalSeconds) s)" }
            }
        }
    }
}

$run = [ordered]@{
    schema = 1
    label = $Label
    root = $Root
    generatedUtc = [DateTime]::UtcNow.ToString('o')
    elapsedSeconds = [math]::Round($stopwatch.Elapsed.TotalSeconds, 2)
    scenarioErrors = [int](Get-ScenarioErrorTotal)
    grid = [ordered]@{
        path = $GridPath; families = $families; pstn = $pstnStates; shapes = $shapes.Count; stacks = $stacks.Count; seats = $seats.Count
        filtered = (($filterFamilies.Count + $filterPstn.Count + $filterShapes.Count + $filterStacks.Count) -gt 0)
        unsupportedTraitKeys = @(@($unsupportedTraitKeys) | Sort-Object)
    }
    scenarios = $scenarioInfo.ToArray()
    files = $files
    seats = $seats.ToArray()
}
$json = $run | ConvertTo-Json -Depth 8 -Compress
[System.IO.File]::WriteAllText($OutPath, $json, $utf8NoBom)
if ($unsupportedTraitKeys.Count -gt 0) { Write-Host "[$Label] trait keys this tree's [UserContext] does not declare, skipped (property left at its class default): $((@($unsupportedTraitKeys) | Sort-Object) -join ', ')" }
Write-Host "[$Label] wrote $($seats.Count) seats to $OutPath in $([math]::Round($stopwatch.Elapsed.TotalSeconds, 1)) s (scenario errors: $(Get-ScenarioErrorTotal))"
