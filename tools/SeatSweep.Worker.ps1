#Requires -Version 7.2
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
    SuiteIncludes expansion, Merge-UserCapabilities -- from the grid's Base and traits, and the
    held SKUs the catalogue does not understand (UnknownSkus / HasUnknownSku) come from the swept
    tree's own Get-LoaUnknownSkus, else its Test-SkuUnderstood, else its Test-SkuKnown
    (grid.unknownSkuResolver). A trait's
    switched-off service plans go through the swept tree's own SkuInventory helpers into the
    seat's UserDisabledPlansMap entry, its UserLicenseOffTokensMap entry (on a tree that has the
    per-licence helper) and EffectiveSkuSet (the tree's Get-LoaEffectiveSkuSet where it has one),
    as the audit builds them; on such a seat the two entitlement flags follow the set. A trait's tenant
    data (_Tenant keys, _TenantData tokens) goes onto that seat's own tenant, every value deep-copied,
    so a scenario that reads per-user data from the tenant -- 150's Cloud PC usage, 175-178's Power
    BI activity log -- sees it on that seat and on no other. The audit-log fields are then stamped on
    the seat's context by the swept tree's own Set-AuditLogContextFields, from the AuditLog* keys a
    trait put on that tenant, as the orchestrator stamps every user (a tree from before the function
    leaves the fields at their class default). Every seat's tenant carries the swept tree's own
    audit-log confirmation list, as the orchestrator threads it, unless a trait names its own.
    The per-licence assignment-state evidence is given the way Build-UserContext gives it to every
    user: each seat's LicenseStateAsOfUtc is the run's one instant, and a seat whose traits name
    `_LicenseStates` gets a LicenseStateBySku map that the swept tree's own Get-LoaLicenseStateEvidence
    builds from licenseAssignmentStates rows the worker writes for the seat's held licences (a tree
    from before the function sets nothing). A seat whose shape names none keeps the empty map.

    A trait's Intune app-protection evidence (the op _IntuneAppProtection, plain data: a data file cannot hold a HashSet) is built into the hashtable
    EntraCollection's Get-IntuneAppProtectionEvidence returns -- the same keys, the same types, UPN sets that ignore case -- and put on that seat's tenant as
    IntuneAppProtection. A seat whose traits state none has NO such key, which is how every scenario reads a collector that never ran.

    Alongside the seats the run records what the comparator needs to attribute a change: the
    scenario catalogue with the tags each file can emit (top-level Tag plus every rec-level .Tag
    literal, scanned with tests/ScenarioTagScanner.psm1), and a content SHA-256 (CR LF folded to
    LF) per scenario, module and catalogue file of the swept tree.
.PARAMETER JobPath
    A JSON job the orchestrator wrote: Root (the tree), GridPath, OutPath, Label, ScannerPath,
    the optional subset filters Families / PstnData / Shapes / Stacks, and the optional slice
    SliceIndex / SliceCount (Invoke-SeatSweep -WorkersPerTree): the worker then evaluates only the
    seats whose position in the grid's enumeration order is SliceIndex modulo SliceCount, and the
    orchestrator interleaves the slices back into that order (Merge-SeatSweepSlices).
.OUTPUTS
    None to the pipeline. The JSON run at the job's OutPath; progress lines on stdout.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$JobPath
)

# This script's own scope only: the engine's functions and the scenario scriptblocks run in the
# modules' session state, so this cannot make a scenario stricter than the audit runs it (the
# orchestrator Invoke-M365LOA.ps1 sets no strict mode). Version 2 is what the review prototypes ran.
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
# The orchestrator reads this worker's stderr log back into its own error message. Rendered with
# colour codes (some hosts emit them even into a redirected log), a wrapped line's continuation
# no longer starts with the error view's "|" gutter, so the message cannot be read back in one
# piece -- tests/SeatSweep.Tests.ps1 matched it only where no codes were written (2026-10-02).
# $PSStyle exists from PowerShell 7.2, the version this script declares.
$PSStyle.OutputRendering = 'PlainText'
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
# The slice (absent from a job written before -WorkersPerTree: the whole grid, as before). Every N-th seat of the grid's own
# enumeration order rather than a block of it, so the expensive shapes spread evenly over the workers. A seat is evaluated
# exactly as in a whole-grid run: nothing a scenario reads depends on the seats before it (each seat builds its own context
# and tenant), which tests/SeatSweep.Tests.ps1 checks by comparing a sliced run with a whole one.
$sliceCount = 1; $sliceIndex = 0
if ($null -ne $job.PSObject.Properties['SliceCount'] -and $null -ne $job.SliceCount) { $sliceCount = [int]$job.SliceCount }
if ($null -ne $job.PSObject.Properties['SliceIndex'] -and $null -ne $job.SliceIndex) { $sliceIndex = [int]$job.SliceIndex }
if ($sliceCount -lt 1 -or $sliceIndex -lt 0 -or $sliceIndex -ge $sliceCount) { throw "Invalid slice: index $sliceIndex of $sliceCount (0 <= index < count)" }

if (-not (Test-Path (Join-Path $Root 'modules\Classes.psm1'))) { throw "Not a sweepable tree (no modules\Classes.psm1): $Root" }
if (-not (Test-Path $ScannerPath)) { throw "ScenarioTagScanner.psm1 not found at $ScannerPath" }

Import-Module (Join-Path $Root 'modules\Classes.psm1') -Force
Import-Module (Join-Path $Root 'modules\Helpers.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\ScenarioEngine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\OutputWriter.psm1') -Force -DisableNameChecking
# The audit imports the Power BI collector before any scenario runs, and 176-178 call its helpers
# (Resolve-PbiViewerEligibility, Get-PbiSharedConsumptionFacts, Get-PbiMapEntryValue): without it
# every Power BI verdict past "no events" throws. A tree from before the collector has none of
# those scenarios either.
$pbiCollectorPath = Join-Path $Root 'modules\PbiActivityCollection.psm1'
if (Test-Path $pbiCollectorPath) { Import-Module $pbiCollectorPath -Force -DisableNameChecking }
# The audit-log confirmation list (AuditLogCollection's Get-AuditLogConfirmedFamilies), which the orchestrator threads into every
# TenantContext as AuditLogConfirmedFamilies. Only that one function is imported from the collector. A tree from before the list
# (PR #366) has none: its seats carry no such key, which every reader takes as "no family confirmed", as that tree's audit did.
$treeConfirmedFamilies = $null
$auditLogCollectorPath = Join-Path $Root 'modules\AuditLogCollection.psm1'
if (Test-Path $auditLogCollectorPath) {
    Import-Module $auditLogCollectorPath -Function 'Get-AuditLogConfirmedFamilies' -Force -DisableNameChecking
    if (Get-Command -Name 'Get-AuditLogConfirmedFamilies' -CommandType Function -ErrorAction SilentlyContinue) {
        $treeConfirmedFamilies = [string[]]@(Get-AuditLogConfirmedFamilies)
    }
}
Import-Module $ScannerPath -Force
# The comparator's file hash: one definition for the worker that records a hash and the diff
# that compares it (the worker always comes from the invoking repository's tools/).
Import-Module (Join-Path $PSScriptRoot 'SeatSweep.Compare.psm1') -Force

$skuData = Initialize-SkuData -ScriptRoot $Root
$allScenarios = @(Import-Scenarios -Path (Join-Path $Root 'scenarios'))
if ($allScenarios.Count -eq 0) { throw "No scenario loaded from $Root\scenarios" }
Reset-ScenarioErrorTotal

# -SkipLimitCheck: the grid is past the data-file size cap Import-PowerShellDataFile applies by default, so it
# loads only with the switch (the grid header, THE SIZE LIMIT). The switch lifts the cap only; the file is still
# read as data and never run.
$grid = Import-PowerShellDataFile -Path $GridPath -SkipLimitCheck

# -- disabled plans: resolved by the SWEPT tree's own code --
# A trait's _DisabledPlans names a Microsoft service plan switched off on a held licence, the way
# Graph reports it, and the grid's ServicePlans table lists the plans each licence carries. The
# per-user set the scenarios read (TenantContext.UserDisabledPlansMap) and the EffectiveSkuSet
# filter come from that through SkuInventory.psm1's Get-LoaPlanNameToStringIdMap and
# Get-LoaUserDisabledPlanSet -- module-private, so they are called through the module's own scope
# -- which is what lets a sweep see a change to the plan-name map at all: seeding the scenario
# tokens here would measure the grid, not the tree. A tree from before those helpers built the
# set inline in Get-TenantSkuInventory; SeatSweep.Compare.psm1 carries that inline code for it,
# and the run records which of the two resolved the seats (grid.disabledPlanResolver).
$skuInventoryModule = $null
$treeHasPlanHelpers = $false
$skuInventoryPath = Join-Path $Root 'modules\SkuInventory.psm1'
if (Test-Path $skuInventoryPath) {
    $skuInventoryModule = Import-Module $skuInventoryPath -Force -DisableNameChecking -PassThru
    $treeHasPlanHelpers = [bool](& $skuInventoryModule {
        ($null -ne (Get-Command -Name 'Get-LoaPlanNameToStringIdMap' -CommandType Function -ErrorAction SilentlyContinue)) -and
        ($null -ne (Get-Command -Name 'Get-LoaUserDisabledPlanSet' -CommandType Function -ErrorAction SilentlyContinue))
    })
}
$disabledPlanResolver = 'worker-copy'
if ($treeHasPlanHelpers) { $disabledPlanResolver = 'tree' }
# The per-licence map 070 reads (2026-10-02) comes from the tree's own helper too. A tree from
# before it builds none -- its scenarios read only the flat set, exactly as that tree's audit does.
$treeHasLicenseOffHelper = $false
if ($null -ne $skuInventoryModule) {
    $treeHasLicenseOffHelper = [bool](& $skuInventoryModule { $null -ne (Get-Command -Name 'Get-LoaUserLicenseOffTokenMap' -CommandType Function -ErrorAction SilentlyContinue) })
}
$licenseOffMapResolver = 'none'
if ($treeHasLicenseOffHelper) { $licenseOffMapResolver = 'tree' }
# EffectiveSkuSet likewise (2026-10-03): the tree's Get-LoaEffectiveSkuSet when it has one, so a
# change to how the set is built is measured; a tree from before it gets the inline flat filter
# its Build-UserContext ran. The run records which (grid.effectiveSetResolver).
$treeHasEffectiveSetHelper = $null -ne (Get-Command -Name 'Get-LoaEffectiveSkuSet' -CommandType Function -ErrorAction SilentlyContinue)
$effectiveSetResolver = 'worker-copy'
if ($treeHasEffectiveSetHelper) { $effectiveSetResolver = 'tree' }
$gridServicePlans = @{}
if ($grid.ContainsKey('ServicePlans')) { $gridServicePlans = $grid.ServicePlans }
$gridPlanNames = [System.Collections.Generic.List[string]]::new()
foreach ($lic in (@($gridServicePlans.Keys) | Sort-Object)) { foreach ($pn in @($gridServicePlans[$lic])) { $gridPlanNames.Add([string]$pn) } }
# Statement form throughout: an if-EXPRESSION assignment would enumerate a returned HashSet.
if ($treeHasPlanHelpers) {
    $planNameToStringId = & $skuInventoryModule { param($Names, $Suites) Get-LoaPlanNameToStringIdMap -ServicePlanNames $Names -SuiteIncludes $Suites } $gridPlanNames.ToArray() $skuData.SuiteIncludes
} else {
    $planNameToStringId = Get-SweepLegacyPlanNameToStringIdMap -ServicePlanNames $gridPlanNames.ToArray() -SuiteIncludes $skuData.SuiteIncludes
}
$disabledPlanSeats = 0
$licenseOffMapSeats = 0
$tenantDataSeats = 0

function Get-SweepSeatAssignment {
    # One seat in Graph's shape: one assignment per held licence (skuId = its partnumber, the
    # sweep has no GUIDs) with the plans the shape switches off on it, and each held licence's
    # plan list from the grid's ServicePlans (ServicePlanId = the plan's name). A plan the table
    # does not list on that licence throws: Graph could never report it switched off there.
    # $null when no held licence has a plan switched off.
    param([string[]]$Skus, [hashtable]$DisabledByLicence)
    if ($DisabledByLicence.Count -eq 0) { return $null }
    $assigned = [System.Collections.Generic.List[object]]::new()
    $skuIdToServicePlans = @{}
    $skuIdToPartNumber = @{}
    $anyOff = $false
    foreach ($sku in $Skus) {
        $carried = @()
        if ($gridServicePlans.ContainsKey($sku)) { $carried = @($gridServicePlans[$sku]) }
        $skuIdToServicePlans[$sku] = @(foreach ($pn in $carried) { [PSCustomObject]@{ ServicePlanId = [string]$pn; ServicePlanName = [string]$pn } })
        $skuIdToPartNumber[$sku] = $sku
        $off = @()
        if ($DisabledByLicence.ContainsKey($sku)) { $off = @($DisabledByLicence[$sku]) }
        foreach ($pn in $off) {
            if ($carried -notcontains $pn) { throw "Grid: '$pn' is switched off on '$sku', but ServicePlans does not list it on that licence" }
        }
        if ($off.Count -gt 0) { $anyOff = $true }
        $assigned.Add(@{ skuId = $sku; disabledPlans = $off })
    }
    if (-not $anyOff) { return $null }
    return @{ Assigned = $assigned.ToArray(); Plans = $skuIdToServicePlans; Parts = $skuIdToPartNumber }
}

function Get-SweepSeatDisabledPlans {
    # The seat's per-user disabled set.
    param([hashtable]$Seat)
    if ($treeHasPlanHelpers) {
        # The partnumber IS the skuId here, and the catalogue rows are the tree's own; the tree's
        # helper decides which tokens enter (since 2026-10-02: an explicitly aliased token -- the
        # archive, and Power BI Pro since 2026-10-06 -- only while no held licence still provides
        # it, every other token whenever its plan is off).
        $set = & $skuInventoryModule { param($Assigned, $Plans, $Map, $Parts, $Suites) Get-LoaUserDisabledPlanSet -AssignedLicenses $Assigned -SkuIdToServicePlans $Plans -PlanNameToStringId $Map -SkuIdToPartNumber $Parts -SuiteIncludes $Suites } $Seat.Assigned $Seat.Plans $planNameToStringId $Seat.Parts $skuData.SuiteIncludes
    } else {
        $set = Get-SweepLegacyDisabledPlanSet -AssignedLicenses $Seat.Assigned -SkuIdToServicePlans $Seat.Plans -PlanNameToStringId $planNameToStringId
    }
    return , $set
}

function Get-SweepSeatLicenseOffTokens {
    # The seat's per-licence map (part number -> what that licence does not provide live), or
    # $null on a tree from before the helper.
    param([hashtable]$Seat)
    if (-not $treeHasLicenseOffHelper) { return $null }
    return (& $skuInventoryModule { param($Assigned, $Plans, $Map, $Parts, $Suites) Get-LoaUserLicenseOffTokenMap -AssignedLicenses $Assigned -SkuIdToServicePlans $Plans -PlanNameToStringId $Map -SkuIdToPartNumber $Parts -SuiteIncludes $Suites } $Seat.Assigned $Seat.Plans $planNameToStringId $Seat.Parts $skuData.SuiteIncludes)
}

# -- subset filters: a name that is not in the grid is a typo, never a silent empty sweep --
function Select-GridItems {
    param([string]$What, [string[]]$All, [string[]]$Wanted)
    if ($Wanted.Count -eq 0) { return , $All }
    $missing = @($Wanted | Where-Object { $_ -notin $All })
    if ($missing.Count -gt 0) { throw "$What not in the grid: $($missing -join ', ')" }
    return , @($All | Where-Object { $_ -in $Wanted })
}
$families = Select-GridItems -What 'Families' -All @($grid.Families) -Wanted $filterFamilies
$scopeCases = Get-SweepScopeMatrix $grid $filterShapes $filterStacks $filterFamilies $filterPstn
$shapeNames = @($grid.Shapes.Keys) + @($scopeCases.Keys)
foreach ($key in $scopeCases.Keys) { $grid.Shapes.Add($key,$scopeCases[$key].Traits) }
[array]::Sort($shapeNames, [StringComparer]::Ordinal)
$shapes = Select-GridItems -What 'Shapes' -All $shapeNames -Wanted $filterShapes
$coreShapes = @($shapes | Where-Object { -not $scopeCases.ContainsKey($_) })
$scopeShapes = @($shapes | Where-Object { $scopeCases.ContainsKey($_) })
$stackKeys = @($grid.Stacks | ForEach-Object { @($_) -join '+' })
if ($scopeCases.Count -and $filterStacks.Count) {
    $stackKeys += @($scopeCases.Values | ForEach-Object { $_.Stack })
}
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
# The two catalogue files live in data\ (the root-folder move, PR #381); Test-SweepTree in the launcher has already refused
# a tree without them there. The hash KEY is the bare file name, the key the comparator has always read.
foreach ($n in @('M365SkuData.json', 'M365SkuPricing.csv')) {
    $p = Join-Path $Root "data\$n"
    if (Test-Path $p) { $files[$n] = & $hashOf $p }
}

# -- seat builders --
function Copy-SweepTenantValue {
    # One grid value as one seat's own copy: a hashtable (its comparer kept) and an array are
    # copied level by level, a scalar is returned as it is. The grid's own object never reaches a
    # scenario, so whatever a seat's scenarios do to their tenant cannot reach the next seat -- a
    # one-level Clone() would still hand every seat the same per-user profile inside the map.
    # Restricted-language data holds no other collection type ([ordered] is refused there).
    param($Value)
    if ($Value -is [hashtable]) {
        $copy = $Value.Clone()
        foreach ($key in @($Value.Keys)) { $copy[$key] = Copy-SweepTenantValue -Value $Value[$key] }
        return $copy
    }
    # Unary comma: a function unrolls an array it returns, and an empty or one-element array
    # would not come back as an array at all.
    if ($Value -is [array]) { return , @(foreach ($item in $Value) { Copy-SweepTenantValue -Value $item }) }
    return $Value
}

function New-SweepTenant {
    param([string]$Family, [bool]$WithPstn)
    $t = @{}
    foreach ($k in $grid.Tenant.Keys) { $t[$k] = Copy-SweepTenantValue -Value $grid.Tenant[$k] }
    $t.SkuData = $skuData
    $t.TenantFamily = $Family
    $t.Lookups = @{ Activations = @{} }
    # The audit of a tree with the per-licence helper always hands the scenarios the map (empty
    # for a user with nothing off); a tree without it never does.
    if ($treeHasLicenseOffHelper) { $t.UserLicenseOffTokensMap = @{} }
    # The orchestrator's [string[]]@(Get-AuditLogConfirmedFamilies), a fresh copy per seat; a trait's _Tenant that names its own
    # list replaces it on that seat.
    if ($null -ne $treeConfirmedFamilies) { $t.AuditLogConfirmedFamilies = [string[]]@($treeConfirmedFamilies) }
    if ($WithPstn) {
        $t.AvailableData = @($t.AvailableData) + 'PstnData'
        foreach ($k in $grid.TenantWithPstn.Keys) { $t[$k] = Copy-SweepTenantValue -Value $grid.TenantWithPstn[$k] }
    }
    return $t
}

function ConvertTo-SweepIntuneAppProtection {
    # The Intune app-protection evidence of one seat's tenant (Lane B, B1), built from a trait's PLAIN-DATA form (the worker op _IntuneAppProtection): the hashtable
    # EntraCollection's Get-IntuneAppProtectionEvidence returns, with the same keys and the same types -- real booleans, an [int] count, [string[]] lists, a
    # [List[HashSet[string]]] of the exclusion sets of the all-users policies and two [HashSet[string]] of UPNs that ignore case -- none of which a data file can hold
    # (restricted-language data has no HashSet). Whoever reads the evidence decides "completely enumerated" through Test-EvidenceEnumerationComplete and a membership
    # test on those sets, so it must meet the object a real run hands it: the shape is built here and checked here. A form that states a flag as text, a count as text,
    # an unknown field or a state that contradicts itself (a failure reason on a complete read) is refused, naming the trait and the field, and never swept as something it
    # is not. Every call builds fresh objects, so nothing a scenario does to one seat's evidence reaches the next seat. The function reads nothing of the worker's state:
    # tests/SeatSweep.Tests.ps1 lifts it off the AST and runs it alone.
    #   Required   Loaded, Complete, ScopeComplete [bool]; FailureReason [string]; PolicyCount [int]
    #   Optional   RegistrationsRead [bool] (false); UnreadSources, UnsupportedTypes, CoveredUpns, PossiblyCoveredUpns, UnresolvedUpns [array of string] (empty);
    #              TypeCounts [table of type name -> [int] count] (empty); AllUsersPolicyExclusions [array of @{ ExcludedUpns = @(UPNs) }] (none), one table per assigned
    #              policy that reaches every user whose exclusions were all read; PossibleAllUsersExclusions [array of @{ ExcludedUpns = @(UPNs) }] (none), the same
    #              table for a policy whose all-users target is FILTERED (possible coverage, not certain); UnresolvedAllExcept [array of @{ KnownNotReached = @(UPNs) }] (none), one table per
    #              policy whose reach an unfinished read left open for every account except those. The sets hold lower-case UPNs, as the collector's do.
    param(
        [Parameter(Mandatory)][hashtable]$Plain,
        [Parameter(Mandatory)][string]$Trait
    )
    $fields = @('Loaded', 'Complete', 'FailureReason', 'PolicyCount', 'ScopeComplete', 'RegistrationsRead', 'UnreadSources', 'TypeCounts', 'UnsupportedTypes',
                'AllUsersPolicyExclusions', 'PossibleAllUsersExclusions', 'CoveredUpns', 'PossiblyCoveredUpns', 'UnresolvedUpns', 'UnresolvedAllExcept')
    foreach ($key in $Plain.Keys) {
        if ($key -notin $fields) { throw "Trait '$Trait': _IntuneAppProtection names '$key', which is not a field of the evidence (the fields: $($fields -join ', '))" }
    }
    foreach ($key in @('Loaded', 'Complete', 'FailureReason', 'PolicyCount', 'ScopeComplete')) {
        if (-not $Plain.ContainsKey($key)) { throw "Trait '$Trait': _IntuneAppProtection must state '$key'" }
    }
    foreach ($key in @('Loaded', 'Complete', 'ScopeComplete', 'RegistrationsRead')) {
        if ($Plain.ContainsKey($key) -and $Plain[$key] -isnot [bool]) { throw "Trait '$Trait': _IntuneAppProtection.$key must be a real `$true or `$false" }
    }
    if ($Plain['FailureReason'] -isnot [string]) { throw "Trait '$Trait': _IntuneAppProtection.FailureReason must be text ('' when the read was complete)" }
    if ($Plain['PolicyCount'] -isnot [int] -or $Plain['PolicyCount'] -lt 0) { throw "Trait '$Trait': _IntuneAppProtection.PolicyCount must be a whole number, 0 or more" }
    $addStrings = {
        # One optional field that is an array of non-blank strings, trimmed (and lower-cased for a UPN), added to a collection.
        param($Value, $Into, [string]$Field, [bool]$Lower)
        if ($null -eq $Value) { return }
        if ($Value -isnot [array]) { throw "Trait '$Trait': _IntuneAppProtection.$Field must be an array of text" }
        foreach ($item in $Value) {
            if ($item -isnot [string] -or [string]::IsNullOrWhiteSpace($item)) { throw "Trait '$Trait': _IntuneAppProtection.$Field holds an entry that is not text, or is blank" }
            $text = $item.Trim()
            if ($Lower) { $text = $text.ToLowerInvariant() }
            [void]$Into.Add($text)
        }
    }
    $unread = [System.Collections.Generic.List[string]]::new()
    $unsupported = [System.Collections.Generic.List[string]]::new()
    & $addStrings $Plain['UnreadSources'] $unread 'UnreadSources' $false
    & $addStrings $Plain['UnsupportedTypes'] $unsupported 'UnsupportedTypes' $false
    # The two sets of UPNs the readers test an account against: case-insensitive, as the collector builds them.
    $covered = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $possible = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    & $addStrings $Plain['CoveredUpns'] $covered 'CoveredUpns' $true
    & $addStrings $Plain['PossiblyCoveredUpns'] $possible 'PossiblyCoveredUpns' $true
    $unresolved = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    & $addStrings $Plain['UnresolvedUpns'] $unresolved 'UnresolvedUpns' $true
    $typeCounts = @{}
    $typeTotal = 0
    if ($null -ne $Plain['TypeCounts']) {
        if ($Plain['TypeCounts'] -isnot [hashtable]) { throw "Trait '$Trait': _IntuneAppProtection.TypeCounts must be a table of type name to count" }
        foreach ($typeName in $Plain['TypeCounts'].Keys) {
            $count = $Plain['TypeCounts'][$typeName]
            if ($typeName -isnot [string] -or [string]::IsNullOrWhiteSpace($typeName) -or $count -isnot [int] -or $count -lt 1) {
                throw "Trait '$Trait': _IntuneAppProtection.TypeCounts must map a type name to a whole number of 1 or more"
            }
            $typeCounts[$typeName] = $count
            $typeTotal += $count
        }
    }
    # One entry per assigned policy that reaches every user, each holding the UPNs of that policy's exclusion groups (an empty set when it excludes nobody).
    # PossibleAllUsersExclusions has the same form: one entry per policy whose all-users target is filtered.
    $addExclusionTables = {
        param($Value, $Into, [string]$Field)
        if ($null -eq $Value) { return }
        if ($Value -isnot [array]) { throw "Trait '$Trait': _IntuneAppProtection.$Field must be an array of @{ ExcludedUpns = @(...) }" }
        foreach ($policy in $Value) {
            if ($policy -isnot [hashtable] -or $policy.Count -ne 1 -or -not $policy.ContainsKey('ExcludedUpns')) {
                throw "Trait '$Trait': _IntuneAppProtection.$Field holds an entry that is not @{ ExcludedUpns = @(...) } and nothing else"
            }
            $excluded = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            & $addStrings $policy['ExcludedUpns'] $excluded "$Field.ExcludedUpns" $true
            $Into.Add($excluded)
        }
    }
    $allUsers = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
    & $addExclusionTables $Plain['AllUsersPolicyExclusions'] $allUsers 'AllUsersPolicyExclusions'
    $possibleAllUsers = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
    & $addExclusionTables $Plain['PossibleAllUsersExclusions'] $possibleAllUsers 'PossibleAllUsersExclusions'
    # One entry per policy whose reach an unfinished read left open for every account except the ones in the entry (an empty set when nothing is known).
    $unresolvedAll = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
    if ($null -ne $Plain['UnresolvedAllExcept']) {
        if ($Plain['UnresolvedAllExcept'] -isnot [array]) { throw "Trait '$Trait': _IntuneAppProtection.UnresolvedAllExcept must be an array of @{ KnownNotReached = @(...) }" }
        foreach ($policy in $Plain['UnresolvedAllExcept']) {
            if ($policy -isnot [hashtable] -or $policy.Count -ne 1 -or -not $policy.ContainsKey('KnownNotReached')) {
                throw "Trait '$Trait': _IntuneAppProtection.UnresolvedAllExcept holds an entry that is not @{ KnownNotReached = @(...) } and nothing else"
            }
            $known = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            & $addStrings $policy['KnownNotReached'] $known 'UnresolvedAllExcept.KnownNotReached' $true
            $unresolvedAll.Add($known)
        }
    }
    # The collector's own invariants, so a trait cannot state a state no run produces: a complete read has no failure reason, no unread list and no unsupported type; an
    # incomplete one names why; the type counts add up to the policies observed; an all-users policy is one of those policies.
    if ($Plain['Complete'] -and ($Plain['FailureReason'] -ne '' -or $unread.Count -gt 0 -or $unsupported.Count -gt 0)) {
        throw "Trait '$Trait': _IntuneAppProtection is Complete but states a failure reason, an unread list or an unsupported type"
    }
    if (-not $Plain['Complete'] -and [string]::IsNullOrWhiteSpace($Plain['FailureReason'])) { throw "Trait '$Trait': _IntuneAppProtection is not Complete, so it must state a FailureReason" }
    if ($typeTotal -ne $Plain['PolicyCount']) { throw "Trait '$Trait': _IntuneAppProtection.TypeCounts adds up to $typeTotal, but PolicyCount is $($Plain['PolicyCount'])" }
    if (($allUsers.Count + $possibleAllUsers.Count) -gt $Plain['PolicyCount']) { throw "Trait '$Trait': _IntuneAppProtection states more all-users policies ($($allUsers.Count + $possibleAllUsers.Count)) than policies ($($Plain['PolicyCount']))" }
    # The collector never reports a complete scope on a failed enumeration (ScopeComplete = scope read AND Complete).
    if ($Plain['ScopeComplete'] -and -not $Plain['Complete']) { throw "Trait '$Trait': _IntuneAppProtection.ScopeComplete cannot be true when Complete is false" }
    # A read that left an account's reach open is a read that did not finish: the collector reports a complete scope only when nothing is left open.
    if ($Plain['ScopeComplete'] -and ($unresolved.Count -gt 0 -or $unresolvedAll.Count -gt 0)) { throw "Trait '$Trait': _IntuneAppProtection states unresolved accounts or policies, so ScopeComplete must be false" }
    $registrationsRead = $false
    if ($Plain.ContainsKey('RegistrationsRead')) { $registrationsRead = $Plain['RegistrationsRead'] }
    return @{
        Family                   = 'IntuneAppProtection'
        Loaded                   = [bool]$Plain['Loaded']
        Complete                 = [bool]$Plain['Complete']
        FailureReason            = [string]$Plain['FailureReason']
        UnreadSources            = [string[]]$unread.ToArray()
        PolicyCount              = [int]$Plain['PolicyCount']
        TypeCounts               = $typeCounts
        UnsupportedTypes         = [string[]]$unsupported.ToArray()
        ScopeComplete            = [bool]$Plain['ScopeComplete']
        AllUsersPolicyExclusions = $allUsers
        PossibleAllUsersExclusions = $possibleAllUsers
        CoveredUpns              = $covered
        PossiblyCoveredUpns      = $possible
        UnresolvedUpns           = $unresolved
        UnresolvedAllExcept      = $unresolvedAll
        RegistrationsRead        = [bool]$registrationsRead
    }
}

function ConvertTo-SweepEntraGovernance {
    # The Entra governance evidence of one seat's tenant (Lane C), built from a trait's PLAIN-DATA form (the worker op _EntraGovernance): the hashtable
    # EntraCollection's Get-EntraGovernanceEvidence returns, with the same keys and the same types -- real booleans, [string[]] lists, case-insensitive UPN sets
    # per feature, a List of @{ Feature; Except } entries. Required: Loaded, Complete and FeatureReasons (each of the four features -> '' or its reason).
    # Optional: DependentUpns and UnresolvedUpns (feature -> UPNs), UnresolvedAllExcept (@( @{ Feature; Except = @(UPNs) } )), GroupDiscoveryComplete. A form
    # no run produces is refused: a complete read with a reason, an incomplete one without, a feature with a reason that recorded nothing open.
    param([Parameter(Mandatory)][hashtable]$Plain, [Parameter(Mandatory)][string]$Trait)
    $features = @('PimGroups', 'Approvers', 'AccessReviews', 'AccessPackages')
    $fields = @('Loaded', 'Complete', 'FeatureReasons', 'DependentUpns', 'UnresolvedUpns', 'UnresolvedAllExcept', 'GroupDiscoveryComplete')
    foreach ($key in $Plain.Keys) { if ($key -notin $fields) { throw "Trait '$Trait': _EntraGovernance names '$key', which is not a field of the evidence (the fields: $($fields -join ', '))" } }
    foreach ($key in 'Loaded', 'Complete', 'FeatureReasons') { if (-not $Plain.ContainsKey($key)) { throw "Trait '$Trait': _EntraGovernance must state '$key'" } }
    foreach ($key in 'Loaded', 'Complete', 'GroupDiscoveryComplete') {
        if ($Plain.ContainsKey($key) -and $Plain[$key] -isnot [bool]) { throw "Trait '$Trait': _EntraGovernance.$key must be a real `$true or `$false" }
    }
    if ($Plain['FeatureReasons'] -isnot [hashtable]) { throw "Trait '$Trait': _EntraGovernance.FeatureReasons must be a table of feature -> reason" }
    $reasons = @{}
    foreach ($feature in $features) {
        if (-not $Plain['FeatureReasons'].ContainsKey($feature) -or $Plain['FeatureReasons'][$feature] -isnot [string]) { throw "Trait '$Trait': _EntraGovernance.FeatureReasons must state '$feature' as text ('' when it was read completely)" }
        $reasons[$feature] = $Plain['FeatureReasons'][$feature]
    }
    $toSets = {
        param([string]$Field)
        $sets = @{}
        foreach ($feature in $features) { $sets[$feature] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
        if ($Plain.ContainsKey($Field)) {
            if ($Plain[$Field] -isnot [hashtable]) { throw "Trait '$Trait': _EntraGovernance.$Field must be a table of feature -> UPNs" }
            foreach ($feature in $Plain[$Field].Keys) {
                if ($feature -notin $features) { throw "Trait '$Trait': _EntraGovernance.$Field names '$feature', which is not a feature" }
                foreach ($upn in @($Plain[$Field][$feature])) {
                    if ($upn -isnot [string] -or [string]::IsNullOrWhiteSpace($upn)) { throw "Trait '$Trait': _EntraGovernance.$Field.$feature holds an entry that is not text, or is blank" }
                    [void]$sets[$feature].Add($upn.Trim().ToLowerInvariant())
                }
            }
        }
        return $sets
    }
    $dependents = & $toSets 'DependentUpns'
    $named = & $toSets 'UnresolvedUpns'
    $allExcept = [System.Collections.Generic.List[hashtable]]::new()
    if ($Plain.ContainsKey('UnresolvedAllExcept')) {
        if ($Plain['UnresolvedAllExcept'] -isnot [array]) { throw "Trait '$Trait': _EntraGovernance.UnresolvedAllExcept must be an array of @{ Feature = ...; Except = @(...) }" }
        foreach ($entry in $Plain['UnresolvedAllExcept']) {
            if ($entry -isnot [hashtable] -or @($entry.Keys | Where-Object { $_ -notin @('Feature', 'Except') }).Count -gt 0 -or $entry['Feature'] -notin $features) {
                throw "Trait '$Trait': _EntraGovernance.UnresolvedAllExcept holds an entry that is not @{ Feature = <a feature>; Except = @(...) }"
            }
            $except = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($upn in @($entry['Except'])) { if ($upn -is [string] -and $upn.Trim() -ne '') { [void]$except.Add($upn.Trim().ToLowerInvariant()) } }
            $allExcept.Add(@{ Feature = [string]$entry['Feature']; Except = $except })
        }
    }
    $unread = [string[]]@($features | Where-Object { $reasons[$_] -ne '' })
    if ($Plain['Complete'] -and $unread.Count -gt 0) { throw "Trait '$Trait': _EntraGovernance is Complete but states a feature reason" }
    if (-not $Plain['Complete'] -and $unread.Count -eq 0) { throw "Trait '$Trait': _EntraGovernance is not Complete, so a feature must state its reason" }
    foreach ($feature in $unread) {
        $accounted = ($named[$feature].Count -gt 0) -or (@($allExcept | Where-Object { $_.Feature -eq $feature }).Count -gt 0)
        if (-not $accounted) { throw "Trait '$Trait': _EntraGovernance.$feature is not complete but records nothing open (the collector always does)" }
    }
    $discovery = ($reasons['PimGroups'] -eq '')
    if ($Plain.ContainsKey('GroupDiscoveryComplete')) { $discovery = [bool]$Plain['GroupDiscoveryComplete'] }
    $failure = ''
    if ($unread.Count -gt 0) { $failure = $reasons[$unread[0]] }
    return @{
        Family                 = 'EntraGovernance'
        Loaded                 = [bool]$Plain['Loaded']
        Complete               = [bool]$Plain['Complete']
        FailureReason          = $failure
        UnreadSources          = $unread
        FeatureReasons         = $reasons
        GroupDiscoveryComplete = $discovery
        CandidateGroupCount    = 0
        PimGroupCount          = 0
        DependentUpns          = $dependents
        UnresolvedUpns         = $named
        UnresolvedAllExcept    = $allExcept
    }
}

# What a trait's _Tenant may not set and its _TenantData may not add. The worker builds these per
# seat from the swept tree's catalogue (SkuData), an axis (TenantFamily; the PstnData state's keys
# and token) or another op (Lookups: _MacActivation; the two disabled-plan maps: _DisabledPlans; IntuneAppProtection: _IntuneAppProtection),
# and AvailableData only ever grows, through _TenantData -- a _Tenant value would REPLACE the
# grid's tokens and quietly turn every data-gated scenario off on that seat.
$tenantOpReservedKeys = @('SkuData', 'TenantFamily', 'AvailableData', 'Lookups', 'UserDisabledPlansMap', 'UserLicenseOffTokensMap', 'IntuneAppProtection', 'EntraGovernance')
if ($grid.ContainsKey('TenantWithPstn')) { $tenantOpReservedKeys += @($grid.TenantWithPstn.Keys) }
$tenantOpReservedTokens = @('PstnData')

# Build-UserContext derives HasCpcEnterprise from the held SKUs through this helper; a tree from
# before it (PR #135) leaves the class default, as the worker cannot reproduce that tree's own
# inline test.
$treeHasCpcEnterpriseTest = $null -ne (Get-Command -Name 'Test-CpcEnterpriseSku' -CommandType Function -ErrorAction SilentlyContinue)

# The orchestrator stamps the fifteen audit-log fields of every user through Helpers' Set-AuditLogContextFields (PR #365), once, after
# Build-UserContext and before the scenarios run (Invoke-M365LOA.ps1, "Purview audit-log evidence"). The worker calls the SWEPT tree's own
# copy for each seat, from the tenant data a trait put on the seat, so a change to the stamping is measured and a consumer of the fields
# sees what the audit would hand it. A tree from before the function (a baseline from an older release) has none: the fields keep their
# class default (unread, '') and the seat is the seat that tree built. A seat whose traits carry no audit-log tenant data has no
# AuditLogLoaded key on its tenant, and the function stamps nothing, so every seat without such a trait is unchanged.
$treeHasAuditLogStamp = $null -ne (Get-Command -Name 'Set-AuditLogContextFields' -CommandType Function -ErrorAction SilentlyContinue)
# Likewise the telephone evidence of the export's last column (audit finding 32); a tree from before it has neither the function nor the field.
$treeHasPhoneStamp = $null -ne (Get-Command -Name 'Get-LoaTelephoneActivityEvidence' -CommandType Function -ErrorAction SilentlyContinue)
$treeHasCopilotStamp = $null -ne (Get-Command -Name 'Get-LoaCopilotPlanEvidence' -CommandType Function -ErrorAction SilentlyContinue)

# Build-UserContext splits the held licences' price (UserContext.psm1, "Per-user cost"): a TENANT-LEVEL part number
# contributes to no per-user figure, a Dynamics 365 app licence goes to UnassessedAnnualCost instead of AnnualCost, and
# every other price is summed as before. The worker applies the swept tree's OWN two predicates, so a baseline from
# before them sums every price exactly as that tree's Build-UserContext did; the run records which
# (grid.costSplitResolver: 'tree' or 'none'). A grid seat carries no subscription objects, so the catalogue's
# tenantLevelSkus list alone decides for it (Test-SkuIsTenantLevel reads the SkuData Initialize-SkuData loaded above).
$treeHasCostSplit = ($null -ne (Get-Command -Name 'Test-SkuIsTenantLevel' -CommandType Function -ErrorAction SilentlyContinue)) -and
                    ($null -ne (Get-Command -Name 'Test-SkuIsUnassessedApp' -CommandType Function -ErrorAction SilentlyContinue))
$costSplitResolver = 'none'
if ($treeHasCostSplit) { $costSplitResolver = 'tree' }

# Build-UserContext keeps, beside the account-wide LastLicenseChange, the instant EACH held licence's own assignment state last changed
# (UserContext.psm1, "Per-licence state evidence"): ctx.LicenseStateBySku, built by Helpers' Get-LoaLicenseStateEvidence from the user's
# licenseAssignmentStates rows (the LkpLicAssignment rows its licence-assignment block already walks; part number -> @{ LastChangeUtc; Quality }),
# and ctx.LicenseStateAsOfUtc, the instant it was read against (its -Now), for EVERY user. The cards that defer a licence whose own state
# changed lately (095, 176 and 178 in this lane) read the pair through Get-LicenseGraceForSku. The worker gives a seat the same two fields the same way: the SWEPT tree's own
# builder turns the rows a trait's _LicenseStates describes (New-SweepContext) into the map, so a change to how a row is read is measured by
# a sweep and the seat's evidence is production's by construction, not a copy of it. A baseline from before the function has none, and its
# class may declare neither field: such a seat is the seat that tree built, with nothing set. The run records which
# (grid.licenseStateResolver: 'tree' or 'none') and how many seats carried a non-empty map (grid.licenseStateSeats).
# ONE instant for the whole run, Kind Utc: the orchestrator takes `$now = [datetime]::UtcNow` once, before its user loop, and hands that same
# -Now to every Build-UserContext. Every seat here reads its rows against the run's one instant, so two seats with one spec read alike and an
# age in days is exact to the tick (the row text is that instant less the age). The two workers of a sweep take their own instants.
$treeHasLicenseStateEvidence = $null -ne (Get-Command -Name 'Get-LoaLicenseStateEvidence' -CommandType Function -ErrorAction SilentlyContinue)
$licenseStateResolver = 'none'
if ($treeHasLicenseStateEvidence) { $licenseStateResolver = 'tree' }
$licenseStateSeats = 0
$sweepAsOfUtc = [datetime]::UtcNow

# Build-UserContext derives UnknownSkus / HasUnknownSku from the held SKUs through ONE helper. 070
# reads the flag (DUPLICATE_REVIEW beside an unknown licence) and the CSV carries it as 'Has
# Unknown SKU', so a seat left at the class default (false) can never reach 070's hedge. 010 does
# not: it decides paid-or-free from the price rule (Test-SkuRecognisedFree), so its cards are the
# same with or without the flag. The helper is the swept tree's own, the newest the tree has:
# Get-LoaUnknownSkus (understood by the catalogue AND not recognised free: an unpriced trial is
# free by the owner's ruling of 2026-10-09, so it is not unknown) -> resolver 'tree'; else
# Test-SkuUnderstood (a price, suite or capability row for the part number) -> 'understood'; else
# Test-SkuKnown (named OR priced, the rule before that helper) -> 'known'; else the class default
# stands -> 'none'. The run records which (grid.unknownSkuResolver). The worker calls the two
# per-SKU tests by name with the part number as the one positional argument, and Get-LoaUnknownSkus
# with the held list, so each reads the catalogue the tree's own Helpers module loaded
# (Initialize-SkuData above).
$unknownSkuTestName = $null
$unknownSkuResolver = 'none'
if ($null -ne (Get-Command -Name 'Get-LoaUnknownSkus' -CommandType Function -ErrorAction SilentlyContinue)) {
    $unknownSkuResolver = 'tree'
} elseif ($null -ne (Get-Command -Name 'Test-SkuUnderstood' -CommandType Function -ErrorAction SilentlyContinue)) {
    $unknownSkuTestName = 'Test-SkuUnderstood'
    $unknownSkuResolver = 'understood'
} elseif ($null -ne (Get-Command -Name 'Test-SkuKnown' -CommandType Function -ErrorAction SilentlyContinue)) {
    $unknownSkuTestName = 'Test-SkuKnown'
    $unknownSkuResolver = 'known'
}

# Trait keys naming a [UserContext] property THIS tree's class does not declare. A grid is
# written for the current class, and a baseline tree may predate a field (the b2bInvited
# trait's IsB2BInvitedGuest against v0.9.220): the property is left at its class default
# there -- the seat as that tree knew it -- and the key is recorded in the run JSON and
# printed, never thrown (a throw would abort the whole baseline run) and never silent (the
# orchestrator and the markdown name it). A misspelled key cannot hide behind this on the
# candidate side: tests/SeatSweep.Tests.ps1 pins every trait key against the current class.
$unsupportedTraitKeys = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
# The grid describes the post-mapping boundary. Do not infer or change the
# pricing fields here. The direct parity harness exercises the real mapper.
function Initialize-SweepScopeEvidence {
    param($Context, [hashtable]$Overlay)
    $view = @{ Source='Mapped'; Markers=@($Context.MissingDataSources -match '^EntraCA(Scoped)?(General|Risk)$') }
    foreach ($dim in 'General','ScopedGeneral','Risk','ScopedRisk') {
        $causes = if ($Overlay.ContainsKey($dim)) { $Overlay[$dim] }
        $labels = if ($dim -like '*Risk') { $Context.RiskPolicies } else { $Context.CaPolicies }
        if ($causes -or ($dim -eq 'ScopedGeneral' -and -not $Context.MatchedScopedCaPolicy) -or
            ($dim -eq 'ScopedRisk' -and -not $Context.MatchedScopedRiskPolicy)) { $labels = '' }
        # This adapter only models one policy per dimension. Use the mapper
        # comparison for multiple policies, including identical display names.
        if ($labels -like '*;*') { throw 'Scope control needs a single policy per dimension' }
        $entry = @{ Labels=[string]$labels; Count=[int][bool]$labels; Causes=@(); State='NotCovered' }
        if ($labels) { $entry.State = 'Covered' }
        if ($causes) {
            $entry.State = 'Unknown'
            $entry.Causes = @($causes)
            $subject = if ($dim -like '*Risk') { 'risk-based Conditional Access' } else { 'Conditional Access' }
            $entry.Note = switch ($entry.Causes[0]) {
                DirectInclusion { "The audit could not confirm whether a group includes this account in $subject." }
                DirectExclusion { "The audit could not confirm whether a group excludes this account from $subject." }
                RoleInclusion { 'The audit could not confirm whether a role brings this account into Conditional Access scope.' }
                RoleExclusion { 'The audit could not confirm whether this account is excluded through its role.' }
                PolicyList { 'The audit could not read the Conditional Access policy list.' }
                default { throw 'Unexpected scope cause' }
            }
        }
        $view[$dim] = $entry
    }
    $Context.CaScopeEvidence = $view
}

function New-SweepContext {
    param([string[]]$Skus, [string]$Shape)
    $ctx = [UserContext]::new()
    # A key an older tree's [UserContext] does not declare is skipped and reported, as for a trait.
    foreach ($k in $grid.Base.Keys) {
        if ($null -eq $ctx.PSObject.Properties[$k]) { [void]$unsupportedTraitKeys.Add("Base.$k") } else { $ctx.$k = $grid.Base[$k] }
    }
    $drop = [System.Collections.Generic.List[string]]::new()
    $mac = $false
    $disabledByLicence = @{}
    # The shape's tenant data: keys merged across its traits (a later trait's value for the same
    # key wins, as for a property) and tokens unioned. Applied to the seat's tenant by the loop.
    $tenantData = @{}
    $tenantTokens = [System.Collections.Generic.List[string]]::new()
    # The Intune app-protection evidence a trait states as plain data (the later trait wins, as for a property), and the trait that stated it; the loop converts it for each seat.
    $intuneAppProtection = $null
    $intuneAppProtectionTrait = ''
    $entraGovernance = $null
    $entraGovernanceTrait = ''
    $pstnCalls = $null
    # The shape's licence-state table (_LicenseStates): part number -> spec, merged across its traits, a later trait's value for the
    # same key winning. '*' stands for every held part number the table does not name. Case-insensitive like the maps it feeds.
    $scopeMarkers = [Collections.Generic.List[string]]::new()
    $scopeOverlay = $null
    $licenseStates = @{}
    foreach ($traitName in @($grid.Shapes[$Shape])) {
        $bag = $grid.Traits[$traitName]
        foreach ($k in $bag.Keys) {
            if ($k -eq '_DropTokens') { foreach ($tok in @($bag[$k])) { $drop.Add([string]$tok) } }
            elseif ($k -eq '_MacActivation') { $mac = [bool]$bag[$k] }
            elseif ($k -eq '_DisabledPlans') {
                foreach ($lic in $bag[$k].Keys) {
                    if (-not $disabledByLicence.ContainsKey($lic)) { $disabledByLicence[$lic] = [System.Collections.Generic.List[string]]::new() }
                    foreach ($pn in @($bag[$k][$lic])) { $disabledByLicence[$lic].Add([string]$pn) }
                }
            }
            elseif ($k -eq '_Tenant') {
                if ($bag[$k] -isnot [hashtable]) { throw "Trait '$traitName': _Tenant must be a hashtable of tenant keys" }
                foreach ($tk in $bag[$k].Keys) {
                    if ($tk -in $tenantOpReservedKeys) { throw "Trait '$traitName': _Tenant may not set '$tk' -- the worker builds it for every seat (a data token goes in _TenantData)" }
                    $tenantData[$tk] = $bag[$k][$tk]
                }
            }
            elseif ($k -eq '_TenantData') {
                foreach ($tok in @($bag[$k])) {
                    $token = [string]$tok
                    if ([string]::IsNullOrWhiteSpace($token)) { throw "Trait '$traitName': _TenantData names an empty token" }
                    if ($token -in $tenantOpReservedTokens) { throw "Trait '$traitName': _TenantData may not add '$token' -- a grid axis owns it" }
                    if ($tenantTokens -notcontains $token) { $tenantTokens.Add($token) }
                }
            }
            elseif ($k -eq '_IntuneAppProtection') {
                if ($bag[$k] -isnot [hashtable]) { throw "Trait '$traitName': _IntuneAppProtection must be a hashtable of the evidence's plain-data fields" }
                $intuneAppProtection = $bag[$k]
                $intuneAppProtectionTrait = $traitName
            }
            elseif ($k -eq '_EntraGovernance') {
                if ($bag[$k] -isnot [hashtable]) { throw "Trait '$traitName': _EntraGovernance must be a hashtable of the evidence's plain-data fields" }
                $entraGovernance = $bag[$k]
                $entraGovernanceTrait = $traitName
            }
            elseif ($k -eq '_PstnCalls') {
                # Recorded calls for the seat, per counter of the call profile. The axis owns the log itself: without it the op changes nothing.
                if ($bag[$k] -isnot [hashtable]) { throw "Trait '$traitName': _PstnCalls must be a hashtable of call counters" }
                foreach ($counter in $bag[$k].Keys) {
                    if ($counter -notin 'Domestic', 'International', 'Conference', 'DirectRouting' -or $bag[$k][$counter] -isnot [int]) { throw "Trait '$traitName': _PstnCalls['$counter'] is not a whole number on Domestic, International, Conference or DirectRouting" }
                }
                $pstnCalls = $bag[$k]
            }
            elseif ($k -eq '_LicenseStates') {
                # A spec is an AGE in days (a number: the row's date is the run's instant less that many days, so a negative age is a date in the
                # future) or the raw lastUpdatedDateTime text (a string: '' is a blank date, anything else is handed to the builder as written).
                # Anything else is a typo in the grid, never a quietly skipped licence.
                if ($bag[$k] -isnot [hashtable]) { throw "Trait '$traitName': _LicenseStates must be a hashtable of part number -> spec" }
                foreach ($statePart in $bag[$k].Keys) {
                    $stateSpec = $bag[$k][$statePart]
                    $stateIsAge = ($stateSpec -is [int]) -or ($stateSpec -is [long]) -or ($stateSpec -is [double]) -or ($stateSpec -is [decimal])
                    if (-not $stateIsAge -and $stateSpec -isnot [string]) {
                        $stateType = '$null'
                        if ($null -ne $stateSpec) { $stateType = $stateSpec.GetType().Name }
                        throw "Trait '$traitName': _LicenseStates['$statePart'] must be a number (an age in days) or a string (the lastUpdatedDateTime text), not $stateType"
                    }
                    if ($stateIsAge) {
                        # An age whose date cannot be written is refused here, naming the trait and the part number. The check is made as the trait
                        # is read, for every entry of its table (not only the licences this seat holds) and before any row is built from it, so a
                        # bad age stops the run at the first seat whose shape carries the trait. Left to the row-writing below, which only a seat
                        # holding that part reaches, the .NET date error would name neither the trait nor the part.
                        try { $null = $sweepAsOfUtc.AddDays(-[double]$stateSpec) } catch { throw "Trait '$traitName': _LicenseStates['$statePart'] is an age of $stateSpec days, which is not a date the sweep can write" }
                    }
                    $licenseStates[[string]$statePart] = $stateSpec
                }
            }
            elseif ($k -eq '_ScopeMarkers') { foreach ($marker in $bag[$k]) { $scopeMarkers.Add($marker) } }
            elseif ($k -eq '_Scope') { $scopeOverlay = $bag[$k] }
            elseif ($k.StartsWith('_')) { throw "Unknown worker op '$k' in trait '$traitName'" }
            elseif ($null -eq $ctx.PSObject.Properties[$k]) { [void]$unsupportedTraitKeys.Add("$traitName.$k") }
            else { $ctx.$k = $bag[$k] }
        }
    }
    if ($null -ne $scopeOverlay) {
        $ctx.MissingDataSources = @($ctx.MissingDataSources) + $scopeMarkers.ToArray()
        $ctx.MissingDataSourcesStr = $ctx.MissingDataSources -join '; '
        if ($null -eq $ctx.PSObject.Properties['CaScopeEvidence']) {
            [void]$unsupportedTraitKeys.Add('scope.CaScopeEvidence')
        } else {
            Initialize-SweepScopeEvidence $ctx $scopeOverlay
        }
    }
    $ctx.SkuList = $Skus
    # The per-licence state evidence, which Build-UserContext fills for EVERY user (UserContext.psm1, "Per-licence state evidence"): the clock
    # first, the run's one instant, as production stores its -Now beside the map. A class from before the field declares no such property.
    if ($null -ne $ctx.PSObject.Properties['LicenseStateAsOfUtc']) { $ctx.LicenseStateAsOfUtc = $sweepAsOfUtc }
    # Then the map, from the rows the shape's _LicenseStates describes: one licenseAssignmentStates row per held part number the table
    # covers, in the shape Graph hands SkuInventory (skuId, assignedByGroup, state, error, lastUpdatedDateTime). The sweep has no GUIDs, so the
    # skuId IS the part number and the id map is empty, which makes the builder key the entry by the raw id -- its own fallback, the one an
    # unmapped skuId takes in production. The swept tree's own Get-LoaLicenseStateEvidence does the reading, against the same instant
    # Build-UserContext would pass: the worker writes rows and never evidence, so what a seat holds is what that function makes of them.
    # A shape that names no _LicenseStates keeps the class default, an EMPTY map: it reads Missing for every licence, which is today's
    # decision, so every seat that existed before this op sweeps as before.
    if ($treeHasLicenseStateEvidence -and $licenseStates.Count -gt 0 -and $null -ne $ctx.PSObject.Properties['LicenseStateBySku']) {
        $licenseStateRows = [System.Collections.Generic.List[object]]::new()
        foreach ($heldPart in $Skus) {
            if ($licenseStates.ContainsKey($heldPart)) { $heldSpec = $licenseStates[$heldPart] }
            elseif ($licenseStates.ContainsKey('*')) { $heldSpec = $licenseStates['*'] }
            else { continue }
            $heldUpdated = [string]$heldSpec
            if ($heldSpec -isnot [string]) { $heldUpdated = $sweepAsOfUtc.AddDays(-[double]$heldSpec).ToString('o', [System.Globalization.CultureInfo]::InvariantCulture) }
            $licenseStateRows.Add(@{ skuId = $heldPart; assignedByGroup = $null; state = 'Active'; error = 'None'; lastUpdatedDateTime = $heldUpdated })
        }
        if ($licenseStateRows.Count -gt 0) {
            $ctx.LicenseStateBySku = Get-LoaLicenseStateEvidence -AssignmentStates $licenseStateRows.ToArray() -SkuIdToPartNumber @{} -AsOfUtc $sweepAsOfUtc
        }
    }
    # Build-UserContext's own derivation (UserContext.psm1, "Per-user cost"): an Enterprise Cloud PC
    # among the held SKUs. 050's Cloud PC arm books on it and 080, 255, 256 and 265 name the Cloud PC
    # by it, so a Cloud PC stack left at the class default would be a seat the audit never builds.
    if ($treeHasCpcEnterpriseTest) { $ctx.HasCpcEnterprise = @($Skus | Where-Object { Test-CpcEnterpriseSku $_ }).Count -gt 0 }
    # Build-UserContext's own derivation too (UserContext.psm1, "Unknown SKUs"): the held SKUs the
    # catalogue holds no data for that are not recognised free. 070 puts a duplicate forward at
    # Review beside one, so a stack naming a licence the catalogue holds no data for needs the flag
    # to reach that hedge, and a stack naming only a trial must not set it.
    if ($unknownSkuResolver -eq 'tree') {
        $ctx.UnknownSkus = @(Get-LoaUnknownSkus -SkuList $Skus)
        $ctx.HasUnknownSku = $ctx.UnknownSkus.Count -gt 0
    } elseif ($null -ne $unknownSkuTestName) {
        $ctx.UnknownSkus = @($Skus | Where-Object { -not (& $unknownSkuTestName $_) })
        $ctx.HasUnknownSku = $ctx.UnknownSkus.Count -gt 0
    }
    $monthly = [decimal]0
    $unassessedMonthly = [decimal]0
    $unassessedHeld = [System.Collections.Generic.List[string]]::new()
    foreach ($s in $Skus) {
        if ($treeHasCostSplit) {
            if (Test-SkuIsTenantLevel -Sku $s) { continue }
            if (Test-SkuIsUnassessedApp -Sku $s) {
                $unassessedMonthly += [decimal](Get-SkuMonthlyPrice $s)
                $unassessedHeld.Add($s)
                continue
            }
        }
        $monthly += [decimal](Get-SkuMonthlyPrice $s)
    }
    $ctx.MonthlyCost = [math]::Round($monthly, 2)
    $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
    # A tree from before the split declares neither property, and a seat there has no unassessed cost.
    if ($null -ne $ctx.PSObject.Properties['UnassessedAnnualCost']) {
        $ctx.UnassessedAnnualCost = [math]::Round($unassessedMonthly * 12, 2)
        $ctx.UnassessedSkus = [string[]]@($unassessedHeld)
    }
    $ctx.LicenseFriendly = ($Skus -join '+')
    # Statement form: an if-EXPRESSION assignment would enumerate the returned HashSet.
    $disabledPlans = $null
    $licenseOffTokens = $null
    $seatAssignment = Get-SweepSeatAssignment -Skus $Skus -DisabledByLicence $disabledByLicence
    if ($null -ne $seatAssignment) {
        $disabledPlans = Get-SweepSeatDisabledPlans -Seat $seatAssignment
        $licenseOffTokens = Get-SweepSeatLicenseOffTokens -Seat $seatAssignment
    }
    $si = $skuData.SuiteIncludes
    if ($treeHasEffectiveSetHelper) {
        # The tree's own build (Helpers.psm1 Get-LoaEffectiveSkuSet, the function Build-UserContext
        # calls): per licence when the seat has a per-licence entry -- the audit hands over the
        # entry only for a user with a plan off -- else the flat filter.
        $seatLicenseOff = $null
        if ($null -ne $licenseOffTokens -and $licenseOffTokens.Count -gt 0) { $seatLicenseOff = $licenseOffTokens }
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $si -DisabledPlans $disabledPlans -LicenseOffTokens $seatLicenseOff
    } else {
        # A tree from before the helper filtered inline (UserContext.psm1, "Effective
        # entitlements"): a held SKU's own name always enters, a suiteIncludes token only while
        # the user's flat disabled set does not carry it.
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($sku in $Skus) {
            [void]$ctx.EffectiveSkuSet.Add($sku)
            if ($si.ContainsKey($sku)) {
                foreach ($inc in $si[$sku]) {
                    if ($null -eq $disabledPlans -or -not $disabledPlans.Contains($inc)) { [void]$ctx.EffectiveSkuSet.Add($inc) }
                }
            }
        }
    }
    foreach ($tok in $drop) { [void]$ctx.EffectiveSkuSet.Remove($tok) }
    # 2026-10-03: on a seat with a plan switched off, the two entitlement flags Build-UserContext
    # reads off EffectiveSkuSet (UserContext.psm1, "Entitlement flags") follow the set the tree
    # built, ANDed with the shape's own value so a trait that sets one false keeps it false. Without
    # it a switched-off mailbox or Teams plan could never reach the cards gated on the flags (090,
    # 210, 256, 280): the Base states them true for every seat. Elsewhere the Base's values stand.
    if ($null -ne $seatAssignment) {
        $exToken = @(@('EXCHANGESTANDARD', 'EXCHANGEENTERPRISE', 'EXCHANGEDESKLESS', 'EXCHANGE_S_DESKLESS') | Where-Object { $ctx.EffectiveSkuSet.Contains($_) }).Count -gt 0
        $grantsMailbox = @($Skus | Where-Object { Test-SkuGrantsMailbox -Sku $_ -SkuData $skuData }).Count -gt 0
        $ctx.HasExchangeEntitlement = [bool]($ctx.HasExchangeEntitlement -and $exToken -and $grantsMailbox)
        $ctx.HasTeamsEntitlement = [bool]($ctx.HasTeamsEntitlement -and $ctx.EffectiveSkuSet.Contains('TEAMS1'))
    }
    # Capabilities come from the held SKUs' profiles, disabled plans or not -- exactly as the
    # audit builds them (UserContext.psm1: Merge-UserCapabilities -SkuList; disabled plans are
    # applied to EffectiveSkuSet only). A scenario that must see a disabled plan reads
    # EffectiveSkuSet, and a sweep that masked Capabilities here would not be the audit.
    $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
    $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
    return @{ Ctx = $ctx; MacActivation = $mac; DisabledPlans = $disabledPlans; LicenseOffTokens = $licenseOffTokens
              Tenant = $tenantData; TenantData = $tenantTokens.ToArray()
              IntuneAppProtection = $intuneAppProtection; IntuneAppProtectionTrait = $intuneAppProtectionTrait
              EntraGovernance = $entraGovernance; EntraGovernanceTrait = $entraGovernanceTrait; PstnCalls = $pstnCalls }
}

# A recommendation may carry a plan, an Exchange purchase list and a swap
# simultaneously. Preserve the producer's keys and types, including empty values.
function Get-SweepScopeTargetRecord {
    param([hashtable]$Metadata)
    $targets = [ordered]@{}
    foreach ($key in 'RightSizeTargetSku','PlanTargetSku','ExchangeTargetSkus','SwapTargetSku') {
        if ($Metadata -and $Metadata.ContainsKey($key)) { $targets[$key] = $Metadata[$key] }
    }
    return $targets
}

# The Dynamics 365 cost a Tier-1 sign-in route CLAIMED into the seat's figure (Metadata.ClaimsUnassessedCost, written by Helpers'
# Add-UnassessedLicenceClaim), read the way OutputWriter's Build-UserRow reads it, because the comparator's ceiling for a row is the row
# builder's: the MAX marker over the Tier-1 recs, and 0 when the seat's figure is the right-size hatch's (a claim is not in that figure).
# MIRRORED, not imported, exactly as this worker mirrors the cost split: a worker that asked the row builder for the claimed amount would
# check the row builder against itself. A tree from before the claim writes no marker, so it reads 0.
function Get-SweepUnassessedClaimed {
    param([object[]]$Recs)
    $tier1 = @($Recs | Where-Object { $null -ne $_ -and $_.Tier -eq 1 })
    if ($tier1.Count -eq 0) { return [decimal]0 }
    $hatchCarriers = @($tier1 | Where-Object { $_.Metadata -and $_.Metadata.ContainsKey('NoActRightsizeSave') })
    if ($hatchCarriers.Count -gt 0) {
        # The winner is the lowest Priority, the first encountered on a tie (Get-WinningRecommendation).
        $hatchWinner = $null
        foreach ($carrier in $hatchCarriers) { if ($null -eq $hatchWinner -or $carrier.Priority -lt $hatchWinner.Priority) { $hatchWinner = $carrier } }
        [decimal]$hatchValue = -1
        try { $hatchValue = [decimal]$hatchWinner.Metadata['NoActRightsizeSave'] } catch { $hatchValue = -1 }
        if ($hatchValue -ge 0) { return [decimal]0 }
    }
    [decimal]$claimed = 0
    foreach ($tier1Rec in $tier1) {
        if (-not ($tier1Rec.Metadata -and $tier1Rec.Metadata.ContainsKey('ClaimsUnassessedCost'))) { continue }
        [decimal]$recClaim = 0
        try { $recClaim = [math]::Round([decimal]$tier1Rec.Metadata['ClaimsUnassessedCost'], 2) } catch { $recClaim = 0 }
        if ($recClaim -gt $claimed) { $claimed = $recClaim }
    }
    return $claimed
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
$seatCount = $families.Count * $pstnStates.Count * $coreShapes.Count * $stacks.Count + $scopeShapes.Count
# The seats at positions sliceIndex, sliceIndex + sliceCount, ... below seatCount (all of them for a whole-grid run).
$sliceSeats = 0
if ($seatCount -gt $sliceIndex) { $sliceSeats = [int][math]::Floor(($seatCount - 1 - $sliceIndex) / $sliceCount) + 1 }
$sliceNote = ''
if ($sliceCount -gt 1) { $sliceNote = ", slice $($sliceIndex + 1) of $sliceCount ($sliceSeats seats)" }
Write-Host "[$Label] $Root : $($families.Count) families x $($pstnStates.Count) pstn x $($coreShapes.Count) shapes x $($stacks.Count) stacks + $($scopeShapes.Count) policy controls = $seatCount seats, $($allScenarios.Count) scenarios$sliceNote"
$seats = [System.Collections.Generic.List[object]]::new()
$done = 0
$position = 0
foreach ($family in $families) {
    foreach ($withPstn in $pstnStates) {
        $selected = $coreShapes
        if ($withPstn) { $selected += @($scopeShapes | Where-Object { $scopeCases[$_].Family -eq $family }) }
        foreach ($shape in $selected) {
            $shapeStacks = $stacks
            if ($scopeCases.ContainsKey($shape)) { $shapeStacks = ,($scopeCases[$shape].Stack.Split('+')) }
            foreach ($stack in $shapeStacks) {
                # Before any work on the seat: a seat of another slice costs nothing here, and no per-seat counter below moves for it.
                $thisPosition = $position; $position++
                if (($thisPosition % $sliceCount) -ne $sliceIndex) { continue }
                $skus = [string[]]@($stack)
                $built = New-SweepContext -Skus $skus -Shape $shape
                $ctx = $built.Ctx
                # Seats that carry a licence-state map: the shapes that name _LicenseStates, on a tree and class that can hold it.
                if ($null -ne $ctx.PSObject.Properties['LicenseStateBySku'] -and $ctx.LicenseStateBySku.Count -gt 0) { $licenseStateSeats++ }
                $tenant = New-SweepTenant -Family $family -WithPstn $withPstn
                # The shape's tenant data, on this seat's tenant only and deep-copied, so nothing a
                # scenario does to what it reads can reach another seat. Per-user lookups in it are
                # keyed by the Base UPN, as the TenantWithPstn profile is.
                if ($built.Tenant.Count -gt 0 -or $built.TenantData.Count -gt 0) {
                    foreach ($tk in $built.Tenant.Keys) { $tenant[$tk] = Copy-SweepTenantValue -Value $built.Tenant[$tk] }
                    foreach ($tok in $built.TenantData) {
                        if (@($tenant.AvailableData) -notcontains $tok) { $tenant.AvailableData = @($tenant.AvailableData) + $tok }
                    }
                    $tenantDataSeats++
                }
                # Recorded calls (audit finding 32): Total is what the collector makes of them, every counter but Direct Routing.
                if ($withPstn -and $null -ne $built.PstnCalls) {
                    $callProfile = $tenant.PstnCallProfile[$ctx.UPN]
                    foreach ($counter in $built.PstnCalls.Keys) { $callProfile[$counter] = [int]$built.PstnCalls[$counter] }
                    $callProfile.Total = $callProfile.Domestic + $callProfile.International + $callProfile.Unknown + $callProfile.Conference
                }
                # The Intune app-protection evidence a trait stated (Lane B, B1), built fresh for this seat in the shape the collector returns it. A seat whose traits state none gets NO key:
                # that is how every scenario reads a collector that never ran (the key is absent from the TenantContext of a tree from before the collector, and of this grid's older seats).
                if ($null -ne $built.IntuneAppProtection) {
                    $tenant['IntuneAppProtection'] = ConvertTo-SweepIntuneAppProtection -Plain $built.IntuneAppProtection -Trait $built.IntuneAppProtectionTrait
                }
                # The Entra governance evidence a trait stated (Lane C), the same rule: a seat whose traits state none gets NO key (the collector never ran).
                if ($null -ne $built.EntraGovernance) {
                    $tenant['EntraGovernance'] = ConvertTo-SweepEntraGovernance -Plain $built.EntraGovernance -Trait $built.EntraGovernanceTrait
                }
                # The audit-log fields, stamped by the swept tree's own Set-AuditLogContextFields exactly as the orchestrator calls it
                # (Invoke-M365LOA.ps1: the context, the account's UPN as the profile's lookup key, the TenantContext): after the tenant
                # data above, which carries a trait's AuditLogProfile / AuditLogFamilies / ..., and before the scenarios read the context.
                if ($treeHasAuditLogStamp) { Set-AuditLogContextFields -Ctx $ctx -Upn $ctx.UPN -Tenant $tenant }
                if ($treeHasPhoneStamp) { $ctx.TelephoneActivityEvidence = Get-LoaTelephoneActivityEvidence -Ctx $ctx -Tenant $tenant }
                if ($treeHasCopilotStamp) { $ctx.CopilotPlanEvidence = Get-LoaCopilotPlanEvidence -Ctx $ctx -Tenant $tenant }
                # The audit keeps a UserDisabledPlansMap entry only for a user with a plan off
                # (SkuInventory.psm1); the grid's Tenant map is cloned per seat, so this is one seat's.
                $seatDisabled = ''
                if ($null -ne $built.DisabledPlans -and $built.DisabledPlans.Count -gt 0) {
                    $tenant.UserDisabledPlansMap[$ctx.UPN] = $built.DisabledPlans
                    $offList = @($built.DisabledPlans); [array]::Sort($offList, [StringComparer]::Ordinal)
                    $seatDisabled = $offList -join ';'
                    $disabledPlanSeats++
                }
                # Likewise its per-licence map: an entry only for a user with a plan off.
                if ($null -ne $built.LicenseOffTokens -and $built.LicenseOffTokens.Count -gt 0) {
                    $tenant.UserLicenseOffTokensMap[$ctx.UPN] = $built.LicenseOffTokens
                    $licenseOffMapSeats++
                }
                if ($built.MacActivation) {
                    $tenant.Lookups = @{ Activations = @{ ($ctx.UPN) = @([PSCustomObject]@{
                        'Product Type' = 'Microsoft 365 Apps for enterprise'; Windows = 0; Mac = 1; iOS = 1; Android = 0 }) } }
                }
                $recs = @(Invoke-Scenarios -Scenarios $allScenarios -Context $ctx -TenantContext $tenant)
                $primary = Get-PrimaryCategory -Results $recs
                $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory $primary
                $claimedUnassessed = Get-SweepUnassessedClaimed -Recs $recs
                $recList = [System.Collections.Generic.List[object]]::new()
                foreach ($r in $recs) {
                    $flagged = ''
                    if ($r.Metadata -and $r.Metadata.ContainsKey('FlaggedSkus')) { $flagged = (@($r.Metadata.FlaggedSkus) | Sort-Object) -join ',' }
                    # hasHatch is the guard's own admission test (the KEY is present, whatever its
                    # value); hatch carries the value for the diff.
                    $hasHatch = [bool]($r.Metadata -and $r.Metadata.ContainsKey('NoActRightsizeSave'))
                    $hatch = ''
                    if ($hasHatch) { $hatch = [string]$r.Metadata.NoActRightsizeSave }
                    # The claim marker, so a rec diff shows it: the Dynamics cost the card added to its own figure, '' when it claims none.
                    $claimsUnassessed = ''
                    if ($r.Metadata -and $r.Metadata.ContainsKey('ClaimsUnassessedCost')) {
                        $claimsUnassessed = ([decimal]$r.Metadata['ClaimsUnassessedCost']).ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture)
                    }
                    $recList.Add([ordered]@{
                        tag = [string]$r.Tag; tier = [int]$r.Tier; savings = [decimal]$r.Savings; confidence = [string]$r.Confidence
                        priority = [int]$r.Priority; flaggedSkus = $flagged; hatch = $hatch; hasHatch = $hasHatch
                        claimsUnassessed = $claimsUnassessed
                        complianceCost = [decimal]$r.ComplianceCost
                        category = [string]$r.Category; textHash = (Get-SweepTextHash -Text ([string]$r.Text))
                    })
                }
                # The licence ledger (SeatSweep.Compare.psm1, Get-SweepLedger) checks the money the cards book against each licence
                # against what that licence costs: each held part number's annual price, from this tree's catalogue (the price the
                # cards themselves read), summed when the stack holds a part number twice.
                $skuAnnual = [ordered]@{}
                foreach ($s in $skus) {
                    $price = [math]::Round([decimal](Get-SkuMonthlyPrice $s) * 12, 2)
                    if ($skuAnnual.Contains($s)) { $skuAnnual[$s] = [decimal]$skuAnnual[$s] + $price } else { $skuAnnual[$s] = $price }
                }
                $seatRecord = [ordered]@{
                    seat = "$family/pstn=$withPstn/$shape/$($skus -join '+')"
                    family = $family; pstn = $withPstn; shape = $shape; stack = ($skus -join '+')
                    disabledPlans = $seatDisabled
                    annual = [decimal]$ctx.AnnualCost
                    skuAnnual = $skuAnnual
                    unassessedClaimed = $claimedUnassessed
                    rowSav = [decimal]$row.'Estimated Annual Savings (EUR)'
                    rowComp = [decimal]$row.'Estimated Compliance Cost (EUR)'
                    breakdown = [string]$row.'Savings Breakdown'
                    allTags = [string]$row.'All Tags'
                    primary = [string]$primary
                    tier = [string]$row.'Assessment Tier'
                    recs = $recList.ToArray()
                }
                if ($scopeCases.ContainsKey($shape)) {
                    $view = $ctx.PSObject.Properties['CaScopeEvidence']
                    # Keep these sparse. The core comparison format and signature
                    # do not change. Keep the primary target for existing readers.
                    $targets = @(foreach ($r in $recs) {
                        if ($r.Metadata['RightSizeTargetSku']) { [string]$r.Metadata['RightSizeTargetSku'] }
                        else { [string]$r.Metadata['PlanTargetSku'] }
                    })
                    $seatRecord.scope = [ordered]@{
                        targets = $targets
                        targetMetadata = @(foreach ($r in $recs) { Get-SweepScopeTargetRecord $r.Metadata })
                        shared = @($ctx.CaPolicies,$ctx.RiskPolicies,$ctx.MatchedScopedCaPolicy,$ctx.MatchedScopedRiskPolicy,
                            $tenant.CaDataLoaded,$tenant.PimDataLoaded,($ctx.MissingDataSources -join ';'))
                        states = @(if ($view -and $view.Value) {
                            foreach ($dim in 'General','ScopedGeneral','Risk','ScopedRisk') { $view.Value[$dim].State }
                        })
                    }
                }
                $seats.Add($seatRecord)
                $done++
                if (($done % 500) -eq 0) { Write-Host "[$Label] $done / $sliceSeats seats ($([int]$stopwatch.Elapsed.TotalSeconds) s)" }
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
        path = $GridPath; families = $families; pstn = $pstnStates; shapes = $coreShapes.Count; scopeSeats = $scopeShapes.Count; stacks = $stacks.Count; seats = $seats.Count
        filtered = (($filterFamilies.Count + $filterPstn.Count + $filterShapes.Count + $filterStacks.Count) -gt 0)
        unsupportedTraitKeys = @(@($unsupportedTraitKeys) | Sort-Object)
        disabledPlanResolver = $disabledPlanResolver
        disabledPlanSeats = $disabledPlanSeats
        licenseOffMapResolver = $licenseOffMapResolver
        licenseOffMapSeats = $licenseOffMapSeats
        effectiveSetResolver = $effectiveSetResolver
        unknownSkuResolver = $unknownSkuResolver
        costSplitResolver = $costSplitResolver
        licenseStateResolver = $licenseStateResolver
        licenseStateSeats = $licenseStateSeats
        tenantDataSeats = $tenantDataSeats
        slice = [ordered]@{ index = $sliceIndex; count = $sliceCount; gridSeats = $seatCount }
    }
    scenarios = $scenarioInfo.ToArray()
    files = $files
    seats = $seats.ToArray()
}
$json = $run | ConvertTo-Json -Depth 8 -Compress
[System.IO.File]::WriteAllText($OutPath, $json, $utf8NoBom)
if ($unsupportedTraitKeys.Count -gt 0) { Write-Host "[$Label] trait keys this tree's [UserContext] does not declare, skipped (property left at its class default): $((@($unsupportedTraitKeys) | Sort-Object) -join ', ')" }
Write-Host "[$Label] wrote $($seats.Count) seats to $OutPath in $([math]::Round($stopwatch.Elapsed.TotalSeconds, 1)) s (scenario errors: $(Get-ScenarioErrorTotal))"
