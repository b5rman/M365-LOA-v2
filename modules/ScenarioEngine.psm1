# ScenarioEngine.psm1 - Loads and runs scenario files in priority order
# Each scenario file returns a hashtable with: Tag, Category, Tier, Confidence, Priority, DependsOn, Evaluate
# The Evaluate scriptblock receives a [UserContext] and returns [Recommendation], [Recommendation[]], or $null

using module .\Classes.psm1

# BF-046: run-level rollup of scenario evaluation failures. Invoke-Scenarios has always
# counted them PER USER ($scenariosErrored) and logged each one at ERROR, but nothing
# aggregated them across the run -- so a scenario throwing for every one of 3,000 users left
# 3,000 scattered ERROR lines and no single statement that anything was wrong. The
# orchestrator's own $userFailCount rollup (Invoke-M365LOA.ps1, after the per-user loop) has had
# exactly that shape for per-user failures since it was added; this is its scenario-level twin.
# Held as module state rather than a new return value or a [ref] out-param specifically so
# Invoke-Scenarios' return contract stays an array of [Recommendation] and nothing about its
# ~70 existing call sites (orchestrator + every scenario test) has to change.
# Plain int, not thread-safe BY DESIGN: the orchestrator's per-user loop is a sequential
# foreach. If that loop is ever parallelized, this needs [System.Threading.Interlocked].
$script:ScenarioErrorTotal = 0

function Get-ScenarioErrorTotal {
    <#
    .SYNOPSIS
        Number of scenario Evaluate failures accumulated since the last Reset-ScenarioErrorTotal
        (or since the module was imported).
    .OUTPUTS
        int
    #>
    [CmdletBinding()]
    param()
    return $script:ScenarioErrorTotal
}

function Reset-ScenarioErrorTotal {
    <#
    .SYNOPSIS
        Zeroes the run-level scenario-error accumulator. The orchestrator calls this before the
        per-user loop so the count is scoped to one run by construction rather than by relying
        on a fresh module import; tests call it to isolate one Invoke-Scenarios sequence from
        the rest of the session.
    #>
    [CmdletBinding()]
    param()
    $script:ScenarioErrorTotal = 0
}

function Import-Scenarios {
    <#
    .SYNOPSIS
        Loads all scenario definition files from the specified directory.
    .PARAMETER Path
        Directory containing scenario .ps1 files (e.g., scenarios/)
    .OUTPUTS
        Array of scenario hashtables, sorted by Priority (ascending).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
        $scenarioFiles = @(Get-LoaMemoryScenarioFiles)
        if (-not $scenarioFiles.Count) { throw "Scenario directory not found in memory runtime: $Path" }
    } else {
        if (-not (Test-Path $Path)) {
            throw "Scenario directory not found: $Path"
        }
        $scenarioFiles = Get-ChildItem -Path $Path -Filter '*.ps1' | Sort-Object Name
    }
    $scenarios = [System.Collections.Generic.List[hashtable]]::new()
    Write-Log "Loading scenarios from: $Path ($($scenarioFiles.Count) .ps1 files found)"

    foreach ($file in $scenarioFiles) {
        # A malformed scenario file (parse/runtime error at top level) must not abort the
        # load of all other scenarios -- skip it and continue, mirroring the per-evaluation
        # guard in Invoke-Scenarios.
        try {
            $scenario = if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
                & (Get-LoaMemoryScript $file.FullName)
            } else {
                & $file.FullName
            }
        } catch {
            Write-Log "Scenario '$($file.Name)' threw during load: $($_.Exception.Message) - skipped" -Level WARN
            Write-Warning "Scenario file '$($file.Name)' failed to load: $($_.Exception.Message) - skipped."
            continue
        }
        if ($scenario -isnot [hashtable]) {
            Write-Log "Scenario '$($file.Name)' did not return a hashtable - skipped" -Level WARN
            Write-Warning "Scenario file '$($file.Name)' did not return a hashtable - skipped."
            continue
        }
        # Validate required keys
        $requiredKeys = @('Tag', 'Category', 'Tier', 'Confidence', 'Priority', 'Evaluate')
        $missing = $requiredKeys | Where-Object { -not $scenario.ContainsKey($_) }
        if ($missing) {
            Write-Log "Scenario '$($file.Name)' missing keys: $($missing -join ', ') - skipped" -Level WARN
            Write-Warning "Scenario '$($file.Name)' missing required keys: $($missing -join ', ') - skipped."
            continue
        }
        if ($scenario['Evaluate'] -isnot [scriptblock]) {
            Write-Log "Scenario '$($file.Name)' Evaluate is not scriptblock - skipped" -Level WARN
            Write-Warning "Scenario '$($file.Name)' Evaluate is not a scriptblock - skipped."
            continue
        }
        # Attach source file name for diagnostics
        $scenario['_SourceFile'] = $file.Name
        # Default DependsOn to empty array if not specified
        if (-not $scenario.ContainsKey('DependsOn')) {
            $scenario['DependsOn'] = @()
        }
        $scenarios.Add($scenario)
        $depsStr = if ($scenario.DependsOn.Count -gt 0) { $scenario.DependsOn -join ',' } else { 'none' }
        Write-Log "  Loaded: $($file.Name) -> Tag=$($scenario.Tag), Priority=$($scenario.Priority), Tier=$($scenario.Tier), DependsOn=$depsStr" -Level DEBUG
    }

    # Sort by Priority (lower number = runs first = wins as primary category)
    $sorted = $scenarios | Sort-Object { $_.Priority }
    if ($sorted.Count -gt 0) {
        Write-Log "Scenarios loaded: $($sorted.Count) valid (sorted by priority $($sorted[0].Priority)..$($sorted[-1].Priority))"
    } else {
        Write-Log "Scenarios loaded: 0 valid scenarios found in $Path" -Level WARN
    }
    return @($sorted)
}

function Invoke-Scenarios {
    <#
    .SYNOPSIS
        Runs all loaded scenarios against a single UserContext.
    .PARAMETER Scenarios
        Array of scenario hashtables (from Import-Scenarios).
    .PARAMETER Context
        The [UserContext] object for the current user.
    .PARAMETER TenantContext
        Optional hashtable of tenant-level data that scenarios may need
        (e.g., $subscribedSkus, $suiteIncludes, thresholds, pricing functions).
    .OUTPUTS
        Array of [Recommendation] objects (may be empty if no scenarios fired).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [hashtable[]]$Scenarios,

        [Parameter(Mandatory)]
        [UserContext]$Context,

        [Parameter()]
        [hashtable]$TenantContext = @{},
        [Collections.Generic.List[object]]$ReviewTrace
    )

    $allResults = [System.Collections.Generic.List[Recommendation]]::new()
    # Prior results keyed by Tag for inter-scenario dependency checks
    $priorResults = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new(
        [StringComparer]::OrdinalIgnoreCase
    )

    # Build availability set from TenantContext and UserContext
    $availableData = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if ($Context.SignInDataLoaded) { [void]$availableData.Add('SignInData') }
    if ($TenantContext.ContainsKey('AvailableData')) {
        foreach ($d in $TenantContext.AvailableData) { [void]$availableData.Add($d) }
    }

    $upn = $Context.UPN
    $scenariosFired = 0; $scenariosSkipped = 0; $scenariosErrored = 0

    Write-Log "  [$upn] Evaluating $($Scenarios.Count) scenarios (licensed=$($Context.IsLicensed), enabled=$($Context.IsAccountEnabled), cost=$($Context.AnnualCost), activity=$($Context.HasAnyActivity))" -Level DEBUG

    foreach ($scenario in $Scenarios) {
        # Gate on declared data dependencies
        if ($scenario.DependsOn -and $scenario.DependsOn.Count -gt 0) {
            $missingDeps = @($scenario.DependsOn | Where-Object { -not $availableData.Contains($_) })
            if ($missingDeps.Count -gt 0) {
                Write-Log "  [$upn] SKIP $($scenario.Tag): missing deps ($($missingDeps -join ', '))" -Level DEBUG
                $scenariosSkipped++
                continue
            }
        }

        try {
            # Invoke the Evaluate scriptblock with the user context, prior results, and tenant context
            $reviewFacts = $null
            if ($null -ne $ReviewTrace -and $scenario['ReviewEvidence']) {
                # Opted-in producers can return branch evidence keyed by the exact card.
                $reviewFacts = @{}
                $result = & $scenario.Evaluate $Context $priorResults $TenantContext $reviewFacts
            } else {
                $result = & $scenario.Evaluate $Context $priorResults $TenantContext
            }
        }
        catch {
            $scenariosErrored++
            # BF-046: the per-user counter above is discarded when this function returns; the
            # module-scope one survives to be rolled up once after the orchestrator's per-user
            # loop. The Write-Log call below is deliberately UNCHANGED -- two behavioural tests
            # use this exact ERROR-level call as their oracle for "the scenario crashed rather
            # than suppressing", so its level and shape are load-bearing.
            $script:ScenarioErrorTotal++
            Write-Log "  [$upn] ERROR $($scenario.Tag): $($_.Exception.Message)" -Level ERROR -ErrorRecord $_
            continue
        }

        if ($null -eq $result) { continue }

        # Normalize to array
        $recs = if ($result -is [array]) { $result } else { @($result) }

        foreach ($rec in $recs) {
            if ($rec -is [Recommendation]) {
                # Fill in scenario-level defaults if the scenario didn't set them
                if (-not $rec.Tag)        { $rec.Tag        = $scenario.Tag }
                if (-not $rec.Category)   { $rec.Category   = $scenario.Category }
                if (-not $rec.Confidence) { $rec.Confidence = $scenario.Confidence }
                if ($rec.Tier -eq 0)      { $rec.Tier       = $scenario.Tier }
                if ($rec.Priority -eq 0)  { $rec.Priority   = $scenario.Priority }
                # Audit finding 37: after the defaults above, so the tag and tier it reads are the card's own.
                Add-LoaExchangeDlpRemovalNote -Rec $rec -Ctx $Context -Tenant $TenantContext -PriorResults $priorResults
                Add-LoaTeamsPhoneRemovalNote -Rec $rec -Ctx $Context -Tenant $TenantContext -PriorResults $priorResults   # finding 32
                Set-LoaCopilotUseHold -Rec $rec -Ctx $Context -Tenant $TenantContext   # finding 31: after the notes above, so it sees what the other questions left
                Set-LoaCopilotPlanHold -Rec $rec -Ctx $Context -Tenant $TenantContext   # finding 31: the cards that propose a smaller plan
                Set-LoaAvdRightsHold -Rec $rec -Ctx $Context -Tenant $TenantContext -PriorResults $priorResults   # finding 17: a booked move off a suite with Azure Virtual Desktop rights
                Set-LoaSharedActivationHold -Rec $rec -Ctx $Context -Tenant $TenantContext -PriorResults $priorResults   # finding 36: a move off a license with shared computer activation
                Set-LoaCalendarUnreadHold -Rec $rec -Ctx $Context -ScenarioTag $scenario.Tag   # a booked card of 030, 040, 050 or 135 beside a meeting count that could not be read
                Set-LoaAdminEvidenceHold -Rec $rec -Ctx $Context -ScenarioTag $scenario.Tag   # finding 07: last, so it holds whatever the others left booked
                # Register items 36 and 38: after the hold steps above, so a card one of them zeroed withdraws nothing; a take-over that no longer books more is not filed. The recheck after the loop comes later.
                if (-not (Complete-LoaMoveClaim -Rec $rec -PriorResults $priorResults)) { continue }

                $allResults.Add($rec)
                if ($null -ne $ReviewTrace) {
                    # References only. The final rechecks below may still change this object.
                    $source = @{ Producer=$scenario['_SourceFile']; Position=$allResults.Count; Card=$rec }
                    if ($null -ne $reviewFacts) { $source.Facts = $reviewFacts[$rec] }
                    $ReviewTrace.Add($source)
                }
                $scenariosFired++

                # Log every recommendation with key details
                $savingsStr = if ($rec.Savings -gt 0) { " savings=$([char]0x20AC)$($rec.Savings.ToString('N2'))" } else { "" }
                $compStr = if ($rec.ComplianceCost -gt 0) { " compCost=$([char]0x20AC)$($rec.ComplianceCost.ToString('N2'))" } else { "" }
                Write-Log "  [$upn] FIRED $($rec.Tag) (T$($rec.Tier)/$($rec.Confidence)$savingsStr$compStr)" -Level DEBUG

                # Track in priorResults by tag
                if (-not $priorResults.ContainsKey($rec.Tag)) {
                    $priorResults[$rec.Tag] = [System.Collections.Generic.List[Recommendation]]::new()
                }
                $priorResults[$rec.Tag].Add($rec)
            }
            else {
                $typeName = $rec.GetType().Name
                Write-Log "  [$upn] UNEXPECTED $($scenario.Tag): returned type $typeName" -Level WARN
            }
        }
    }

    # Audit findings 17 and 36: a later card can take the license an earlier booked card relied on for the Azure Virtual Desktop rights or
    # for shared computer activation, so every booked card that named such a license is asked once more against all the other cards, in order. A card held here counts as
    # booking nothing for the cards asked after it. The ones asked before it saw it as booked, which can only hold more, never less.
    foreach ($rec in $allResults) {
        if ($rec.Savings -le 0 -or $null -eq $rec.Metadata -or -not ($rec.Metadata.ContainsKey('AvdKeeperSku') -or $rec.Metadata.ContainsKey('SharedActivationKeeperSku'))) { continue }
        $others = @{}
        foreach ($other in $allResults) {
            if ([object]::ReferenceEquals($other, $rec)) { continue }
            if (-not $others.ContainsKey($other.Tag)) { $others[$other.Tag] = [System.Collections.Generic.List[Recommendation]]::new() }
            $others[$other.Tag].Add($other)
        }
        if ($rec.Metadata.ContainsKey('AvdKeeperSku')) { Set-LoaAvdRightsHold -Rec $rec -Ctx $Context -Tenant $TenantContext -PriorResults $others -Recheck }
        if ($rec.Metadata.ContainsKey('SharedActivationKeeperSku')) { Set-LoaSharedActivationHold -Rec $rec -Ctx $Context -Tenant $TenantContext -PriorResults $others }
    }

    # Audit finding 34 follow-up: card 174 books its add-on estimate only where a Power BI Pro license survives every other card.
    # After the recheck above, so a card that was just held at EUR 0 counts as removing nothing. No other card is touched.
    Complete-LoaPbiPpuAccessReview -Results $allResults -SkuData $TenantContext['SkuData']

    # All claims and amounts have been decided. Qualify only routes that
    # depend on the unresolved dimension. Keep the existing role-only gates.
    if ($allResults.Count -and $Context.CaScopeEvidence) {
        foreach ($card in $allResults) {
            # Producers know which right the selected route loses. Do not
            # qualify unrelated findings from the same scenario.
            $note = $card.Metadata.CaScopeNote
            if ($card.Tag -eq 'FRONTLINE_BLOCKED') { continue }
            if (-not $note) { continue }
            $card.Confidence = 'Review'
            $card.Metadata.CaScopeNote = $note
            if (-not $card.Text.Contains($note)) {
                $lead = $card.Text.TrimEnd()
                if ($lead -notmatch '[.!?]$') { $lead += '.' }
                $card.Text = "$lead $note"
            }
        }
    }

    # Summary log for this user
    if ($allResults.Count -gt 0) {
        $tags = ($allResults | ForEach-Object { $_.Tag }) -join ', '
        $totalSavings = ($allResults | Measure-Object -Property Savings -Sum).Sum
        Write-Log "  [$upn] RESULT: $($allResults.Count) rec(s) [$tags] totalSavings=$([char]0x20AC)$($totalSavings.ToString('N2')) (fired=$scenariosFired skipped=$scenariosSkipped errors=$scenariosErrored)" -Level DEBUG
    } else {
        Write-Log "  [$upn] RESULT: no recommendations (skipped=$scenariosSkipped errors=$scenariosErrored)" -Level DEBUG
    }

    return @($allResults)
}

function Get-PrimaryCategory {
    <#
    .SYNOPSIS
        Determines the primary recommendation category from a set of results.
        The recommendation with the lowest Priority number wins; on a tie the
        first-encountered recommendation wins (delegates to Helpers.psm1's canonical
        Get-WinningRecommendation, the same implementation Build-UserRow uses, so the
        Assessment Category column can never disagree with the row's winning rec).
    .PARAMETER Results
        Array of [Recommendation] objects from Invoke-Scenarios.
    .OUTPUTS
        The Category string of the winning recommendation, or '' if no results.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [Recommendation[]]$Results
    )

    if (-not $Results -or $Results.Count -eq 0) { return '' }

    $winner = Get-WinningRecommendation -Recommendations $Results
    if ($winner) { return $winner.Category }
    return ''
}

Export-ModuleMember -Function Import-Scenarios, Invoke-Scenarios, Get-PrimaryCategory, Get-ScenarioErrorTotal, Reset-ScenarioErrorTotal
