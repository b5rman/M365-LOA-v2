<#
.SYNOPSIS
    M365-LOA v0.8 Orchestrator - modular license optimization audit.

.DESCRIPTION
    Thin orchestrator that imports modules and runs the audit pipeline.
    This replaces the monolithic M365-LOA.ps1 while producing identical output.

    Pipeline stages:
      1. Parameters & Init         (this file)
      2. Helpers & Static Data     (modules/Helpers.psm1)
      3. Connection & Auth         (modules/Connection.psm1) - FROZEN
      4. Graph Report Downloads    (modules/GraphCollection.psm1)
      5. Extended Data Collection  (modules/ExoCollection.psm1,
                                    modules/EntraCollection.psm1,
                                    modules/SkuInventory.psm1)
      6. Per-User Context Build    (modules/UserContext.psm1) - Phase 3
      7. Scenario Evaluation       (modules/ScenarioEngine.psm1) - Phase 4
      8. Category & Finalization   (modules/CategoryEngine.psm1) - Phase 5
      9. Output Generation         (modules/OutputWriter.psm1,
                                    modules/ExcelWriter.psm1) - Phase 5
#>

#Requires -Version 5.1

# == Module Imports ==
# Classes must be imported first (other modules depend on UserContext, Recommendation)
using module .\modules\Classes.psm1

# Phase 1: Core infrastructure
Import-Module "$PSScriptRoot\modules\ScenarioEngine.psm1" -Force

# Phase 2: Data collection pipeline
Import-Module "$PSScriptRoot\modules\Helpers.psm1" -Force
Import-Module "$PSScriptRoot\modules\Connection.psm1" -Force
Import-Module "$PSScriptRoot\modules\GraphCollection.psm1" -Force
Import-Module "$PSScriptRoot\modules\SkuInventory.psm1" -Force
Import-Module "$PSScriptRoot\modules\ExoCollection.psm1" -Force
Import-Module "$PSScriptRoot\modules\EntraCollection.psm1" -Force

# Phase 3: Per-user context builder
Import-Module "$PSScriptRoot\modules\UserContext.psm1" -Force

# == Initialize Logging ==
# The log file captures all diagnostic output for post-run troubleshooting.
# Use -VerboseLog to enable DEBUG-level per-user/per-scenario tracing.
$script:OutputFolder = if ($OutputFolder) { $OutputFolder } else { $PSScriptRoot }
$script:logFile = Initialize-LogFile -OutputFolder $script:OutputFolder -VerboseLog
Write-Log "Module imports complete: Classes, ScenarioEngine, Helpers, Connection, GraphCollection, SkuInventory, ExoCollection, EntraCollection, UserContext"

# == Load Scenarios ==
$script:LoadedScenarios = Import-Scenarios -Path "$PSScriptRoot\scenarios"

# == Pipeline ==
Write-Host 'M365-LOA v0.8 - Module infrastructure loaded.' -ForegroundColor Cyan
Write-Host '  Classes:   UserContext, Recommendation' -ForegroundColor Gray
Write-Host '  Engine:    ScenarioEngine' -ForegroundColor Gray
Write-Host "  Scenarios: $($script:LoadedScenarios.Count) loaded from scenarios/" -ForegroundColor Gray
Write-Host '  Modules:   Helpers, Connection, GraphCollection, SkuInventory, ExoCollection, EntraCollection' -ForegroundColor Gray

# Phase 3+: The following stages will be wired up as modules are completed:
#   1. Initialize-SkuData (Helpers) - load pricing, SKU refs, suite mappings
#   2. Connect-LOA (Connection) - Graph + EXO auth
#   3. Get-GraphReports + Build-ReportLookups (GraphCollection) - download + index
#   4. Get-TenantSkuInventory (SkuInventory) - SKU inventory + license maps
#   5. Get-ExoData (ExoCollection) - mailbox types, MDO, forwarding
#   6. Get-EntraData (EntraCollection) - users, sign-in, PIM, CA, admin roles
#   7. Per-user loop: build UserContext -> Invoke-Scenarios -> Get-PrimaryCategory
#   8. Output generation (Phase 5)
