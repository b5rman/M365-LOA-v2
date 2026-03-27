# ScenarioEngine.psm1 â€” Loads and runs scenario files in priority order
# Each scenario file returns a hashtable with: Tag, Category, Tier, Confidence, Priority, DependsOn, Evaluate
# The Evaluate scriptblock receives a [UserContext] and returns [Recommendation], [Recommendation[]], or $null

using module .\Classes.psm1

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

    if (-not (Test-Path $Path)) {
        throw "Scenario directory not found: $Path"
    }

    $scenarioFiles = Get-ChildItem -Path $Path -Filter '*.ps1' | Sort-Object Name
    $scenarios = [System.Collections.Generic.List[hashtable]]::new()

    foreach ($file in $scenarioFiles) {
        $scenario = & $file.FullName
        if ($scenario -isnot [hashtable]) {
            Write-Warning "Scenario file '$($file.Name)' did not return a hashtable - skipped."
            continue
        }
        # Validate required keys
        $requiredKeys = @('Tag', 'Category', 'Tier', 'Confidence', 'Priority', 'Evaluate')
        $missing = $requiredKeys | Where-Object { -not $scenario.ContainsKey($_) }
        if ($missing) {
            Write-Warning "Scenario '$($file.Name)' missing required keys: $($missing -join ', ') - skipped."
            continue
        }
        if ($scenario['Evaluate'] -isnot [scriptblock]) {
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
    }

    # Sort by Priority (lower number = runs first = wins as primary category)
    $sorted = $scenarios | Sort-Object { $_.Priority }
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
        [hashtable]$TenantContext = @{}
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

    foreach ($scenario in $Scenarios) {
        # Gate on declared data dependencies
        if ($scenario.DependsOn -and $scenario.DependsOn.Count -gt 0) {
            $missingDeps = @($scenario.DependsOn | Where-Object { -not $availableData.Contains($_) })
            if ($missingDeps.Count -gt 0) {
                Write-Warning "Scenario '$($scenario._SourceFile)' skipped for $($Context.UPN): missing data dependencies: $($missingDeps -join ', ')"
                continue
            }
        }

        try {
            # Invoke the Evaluate scriptblock with the user context, prior results, and tenant context
            $result = & $scenario.Evaluate $Context $priorResults $TenantContext
        }
        catch {
            Write-Warning "Scenario '$($scenario._SourceFile)' threw an error for $($Context.UPN): $_"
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

                $allResults.Add($rec)

                # Track in priorResults by tag
                if (-not $priorResults.ContainsKey($rec.Tag)) {
                    $priorResults[$rec.Tag] = [System.Collections.Generic.List[Recommendation]]::new()
                }
                $priorResults[$rec.Tag].Add($rec)
            }
            elseif ($rec -is [string]) {
                # Legacy compatibility: scenarios may return plain strings during migration.
                # Wrap them in a Recommendation with scenario defaults.
                $wrapped = [Recommendation]::new()
                $wrapped.Tag        = $scenario.Tag
                $wrapped.Category   = $scenario.Category
                $wrapped.Text       = $rec
                $wrapped.Confidence = $scenario.Confidence
                $wrapped.Tier       = $scenario.Tier
                $wrapped.Priority   = $scenario.Priority

                $allResults.Add($wrapped)

                if (-not $priorResults.ContainsKey($wrapped.Tag)) {
                    $priorResults[$wrapped.Tag] = [System.Collections.Generic.List[Recommendation]]::new()
                }
                $priorResults[$wrapped.Tag].Add($wrapped)
            }
            else {
                $typeName = $rec.GetType().Name
                Write-Warning "Scenario '$($scenario._SourceFile)' returned unexpected type: $typeName"
            }
        }
    }

    return @($allResults)
}

function Get-PrimaryCategory {
    <#
    .SYNOPSIS
        Determines the primary recommendation category from a set of results.
        The recommendation with the lowest Priority number wins.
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

    $winner = $Results | Sort-Object Priority | Select-Object -First 1
    return $winner.Category
}

Export-ModuleMember -Function Import-Scenarios, Invoke-Scenarios, Get-PrimaryCategory
