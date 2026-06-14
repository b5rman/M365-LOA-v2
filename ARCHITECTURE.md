# M365-LOA v0.8 Architecture Plan

> **Status: historical — migration complete.** This is the original planning document for the
> v0.7.1 monolith → v0.8 modular migration, kept for provenance. It records intent at the time,
> so some names here differ from what shipped (e.g. the planned `CategoryEngine.psm1` shipped as
> `SummaryEngine.psm1`; the suite has since grown to 61 scenario files plus
> `ComplianceCollection`, `RemediationEngine`, `TagDisplay`, and the v0.9 remediation
> deliverables). For the **current** architecture, module contracts, and pipeline order, see
> `CLAUDE.md`; for the feature/version history, see the changelog in `README.md`.

## Current Script Structure (v0.7.1 baseline)

Total: ~8721 lines in `M365-LOA.ps1`

| Section | Lines | Purpose |
|---------|-------|---------|
| 1. Parameters & Init | 1-310 | param block, StrictMode, thresholds, output folder |
| 2. Helper Functions | 311-534 | Write-Log, Invoke-GraphWithRetry, Import-CsvStripBom, etc. |
| 3. Static Data & SKU Config | 526-899 | Load JSON/CSV references, pricing, suiteIncludes, planCapabilities |
| 4. Connection & Auth | 900-1097 | Graph + EXO auth, module validation (FROZEN) |
| 5. Graph Report Downloads | 1098-1428 | 11 usage reports via runspace pool + Copilot beta API |
| 6. Lookup Table Build | 1429-1510 | Index reports by UPN into $lkp* hashtables |
| 7. Extended Data Collection | 1511-3293 | SKU inventory, CPC, Cloud Licensing, users, sign-in, EXO, MDO, PIM, CA, Intune, license maps |
| 8. Pre-Loop Setup | 3294-3673 | Tenant family, counters, accumulators, constants, CSV header |
| 9. Per-User Loop | 3674-6927 | **THE BIG ONE** — data extraction + 150 scenarios + post-rec processing |
| 10. Post-Loop Finalization | 6937-7098 | Tier calculations, department costs, subscription warnings |
| 11. Output: Text Summary | 7098-7515 | M365_OptimizationSummary_*.txt |
| 12. Output: Exec CSV + Delta | 7517-7874 | Executive Financial Summary CSV, delta report |
| 13. Output: Excel Workbook | 7876-8686 | ~15-tab Excel workbook via ImportExcel |
| 14. Cleanup | 8688-8721 | Disconnect, privacy toggle restore |

## Target Module Structure

```
M365-LOA.ps1                          # Orchestrator (~200 lines)
├── modules/
│   ├── Helpers.psm1                  # Sections 2+3: utilities, static data, pricing
│   ├── Connection.psm1               # Section 4: FROZEN — auth code copied verbatim
│   ├── GraphCollection.psm1          # Sections 5+6: report downloads + lookup building
│   ├── ExoCollection.psm1            # Section 7 (EXO parts): mailbox types, MDO, forwarding
│   ├── EntraCollection.psm1          # Section 7 (Entra parts): users, sign-in, PIM, CA, admin roles
│   ├── SkuInventory.psm1             # Section 7 (SKU parts): subscribed SKUs, CPC, Cloud Licensing, license maps
│   ├── UserContext.psm1              # Section 9a: build typed per-user context from lookups
│   ├── ScenarioEngine.psm1           # Load + run scenarios, collect structured results
│   ├── CategoryEngine.psm1           # Section 9c: category, confidence, savings finalization
│   ├── OutputWriter.psm1             # Sections 11-13: CSV, text summary, exec CSV, delta
│   └── ExcelWriter.psm1              # Section 13: Excel workbook generation
└── scenarios/                        # One file per detection scenario
    ├── 010-DisabledAccount.ps1
    ├── 020-SharedMailbox.ps1
    ├── 030-NeverSignedIn.ps1
    ├── 040-Dormant.ps1
    ├── 050-NoActivity.ps1
    ├── 060-AdminReview.ps1
    ├── 070-DuplicateDetection.ps1
    ├── 080-FrontlinePipeline.ps1
    ├── 090-TeamsUnbundling.ps1
    ├── 100-CopilotAdoption.ps1
    ├── 110-ComplianceGaps.ps1
    ├── ...                           # ~30-40 scenario files total
    └── 999-SecondaryNotes.ps1
```

## Scenario Interface

Each scenario file exports a standard hashtable:

```powershell
@{
    Tag        = 'DORMANT'                    # Internal rec tag (unchanged from v0.7.1)
    Category   = 'Dormant'                    # $recCategory value
    Tier       = 1                            # 1=removal, 2=right-sizing, 3=compliance
    Confidence = 'High'                       # High/Medium/Review
    Priority   = 40                           # Lower = wins as primary category
    DependsOn  = @('SignInData', 'ActivityData')
    Evaluate   = {
        param([UserContext]$ctx)
        # Returns: [Recommendation] or [Recommendation[]] or $null
    }
}
```

## Recommendation Object

```powershell
class Recommendation {
    [string]$Tag                              # e.g., 'DORMANT'
    [string]$Category                         # e.g., 'Dormant'
    [string]$Text                             # Human-readable description
    [decimal]$Savings                         # Annual savings (EUR)
    [decimal]$ComplianceCost                  # Compliance cost (EUR)
    [string]$Confidence                       # High/Medium/Review
    [int]$Tier                                # 1/2/3
    [int]$Priority                            # For primary category selection
}
```

## UserContext Object

Replaces 50+ loose per-user variables with a single typed object:

```powershell
class UserContext {
    # Identity
    [string]$UPN
    [string]$DisplayName
    [string]$Department
    [string]$UserType                         # Member/Guest
    [bool]$IsAccountEnabled
    [bool]$IsGuest

    # Account classification
    [bool]$IsSharedMailbox
    [bool]$IsRoomOrEquipment
    [bool]$IsAdmin
    [bool]$IsLowPrivAdmin
    [string]$AdminRoles
    [string]$AdminPrivilegeLevel              # High/Low/''

    # License state
    [bool]$IsLicensed
    [string[]]$SkuList                        # Subscription-level SKUs
    [System.Collections.Generic.HashSet[string]]$EffectiveSkuSet  # Service-plan-level
    [decimal]$MonthlyCost
    [decimal]$AnnualCost
    [string]$LicenseAssignmentPath            # Direct/Group/Both
    [hashtable]$Capabilities                  # From Merge-UserCapabilities

    # Sign-in & activity
    [bool]$IsDormant
    [string]$LastSignIn
    [bool]$HasAnyActivity
    [bool]$SignInDataLoaded

    # Usage metrics (from Graph reports)
    [object]$ActiveUser                       # Raw row
    [object]$M365App                          # Raw row
    [object]$Email                            # Raw row
    [object]$Teams                            # Raw row
    [object]$OneDrive                         # Raw row
    [object]$SharePoint                       # Raw row
    [object]$Mailbox                          # Raw row
    [object]$EmailApp                         # Raw row
    [object]$ODUsage                          # Raw row
    [object]$TeamsDevice                      # Raw row

    # Derived activity flags
    [bool]$UsesDesktop
    [bool]$UsesWeb
    [bool]$UsesMobile
    [int]$EmailSend
    [int]$EmailReceive
    [int]$TeamsChat
    [int]$TeamsMeetings
    [int]$TeamsCalls

    # EXO properties
    [string]$MailboxType
    [bool]$OnLitigationHold
    [bool]$HasActiveArchive
    [string]$ForwardingTarget
    [decimal]$MailboxSizeGB

    # Policy coverage
    [string]$CaPolicies                       # Semicolon-joined
    [string]$RiskPolicies
    [string]$MdoPolicies
    [bool]$MdoCoverageNonBuiltIn
    [bool]$MdoSharedDomainOk
    [string]$MdoUpnNote

    # PIM
    [string]$PimEligibleRoles
    [string]$PimActiveRoles

    # Cloud PC
    [bool]$HasCpcEnterprise
    [object]$CpcUsageHours
    [object]$CpcDaysSinceSignIn
    [bool]$CpcNeverSignedIn
    [string]$CpcStatus

    # Copilot
    [object]$CopilotUsage
    [string]$CopilotActiveApps

    # Missing data
    [string[]]$MissingDataSources
}
```

## Per-User Flags (Coupling Between Scenarios)

These flags create ordering dependencies between scenarios:

| Flag | Set By | Guards | Resolution |
|------|--------|--------|------------|
| `$sharedMbxHandledMdo` | DisabledSharedMailbox, SharedMailbox MDO | Licensed MDO gap | Move to UserContext.MdoHandled |
| `$nonHumanReviewFired` | NonHumanAccount scenario | TeamsUnbundling | Scenario result check |
| `$teamsUnbundlingFired` | TeamsUnbundling | E5VoiceReview | Scenario result check |
| `$roomLicenseHandled` | RoomEquipment scenario | NonHuman suite waste | Scenario result check |
| `$_caConsolidated` | Unlicensed CA+MDO combined | Standalone CA rec | Consolidation in ComplianceGaps scenario |
| `$alreadyFlaggedForRemoval` | Dormant, Disabled, NeverSignedIn | NoActivity | Engine-level: check prior results |
| `$hasAnyActivity` | NoActivity scenario | AutomationAccount | Computed in UserContext |

**Resolution strategy:** The ScenarioEngine runs scenarios in priority order and passes prior results to each scenario. Scenarios can check `$priorResults` to see what already fired, replacing boolean flags with declarative queries.

## Migration Phases

### Phase 1: Infrastructure
- Create module files, class definitions (UserContext, Recommendation)
- ScenarioEngine loader + runner
- Orchestrator (thin M365-LOA.ps1)

### Phase 2: Extract Data Collection
- Move Sections 2-8 into modules (Helpers, GraphCollection, ExoCollection, EntraCollection, SkuInventory)
- Connection.psm1 = verbatim copy (frozen)
- Verify: all lookups built identically

### Phase 3: UserContext Builder
- Extract Section 9a into UserContext.psm1
- Build typed UserContext from lookups
- Verify: all fields populated identically to loose variables

### Phase 4: Scenario Extraction
- Extract each recommendation block from Section 9b into scenario files
- Start with simple/independent ones (DisabledAccount, Dormant, NeverSignedIn)
- Handle coupled scenarios last (ComplianceGaps, FrontlinePipeline)
- Verify per-scenario: identical output

### Phase 5: Category & Output
- Extract Section 9c into CategoryEngine.psm1 (metadata-driven, no elseif)
- Extract Sections 11-13 into OutputWriter.psm1 + ExcelWriter.psm1
- Verify: identical output files

### Phase 6: Regression Validation
- Run v0.7.1 on test data → golden reference
- Run v0.8 on same data → diff
- Zero diff = done

## Frozen Code (do not modify)
- Connection.psm1 (auth/connection — verbatim copy)
- All scenario detection logic (behavior must match v0.7.1)
- Heatmap layout (M365-Heatmap.ps1 — visual design unchanged)
