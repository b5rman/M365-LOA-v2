# M365 License Optimization Report

A PowerShell script that audits Microsoft 365 license usage across a tenant and produces
actionable optimization assessments. Designed for consultants and IT admins running
license reviews on tenants from 100 to 100,000+ users.

## Contents

- [Quick Start](#quick-start)
- [What It Does](#what-it-does)
- [Requirements](#requirements)
- [Setup](#setup)
- [Usage](#usage)
- [Output Files](#output-files)
- [Output Pipeline](#output-pipeline)
- [Performance](#performance)
- [Updating SKU Data](#updating-sku-data)
- [Development checks](#development-checks)
- [Project Structure](#project-structure)
- [Notes](#notes)
- [Version](#version)
- [License](#license)
- [Full check catalogue](SCENARIOS.md) / [Full changelog](CHANGELOG.md)

## Quick Start

```powershell
# One-time setup (requires Global Admin) -- creates the app registration + LOA-Connection.json
.\App registration\LOA-App-Registration-Setup.ps1

# Run the assessment (PowerShell 7; output in <script folder>\output)
.\M365-LOA-v08.ps1

# Custom dormancy threshold and output folder
.\M365-LOA-v08.ps1 -InactiveSignInDays 30 -OutputFolder "C:\Reports"
```

Everything the run needs (modules, permissions, RBAC roles) is listed under
[Requirements](#requirements); every parameter under [Usage](#usage).

## What It Does

Pulls data from 13 Graph usage-report endpoints (including Cloud PC), PSTN call records,
sign-in activity, license assignments, mailbox types, and admin roles — merges everything
by UPN and generates per-user assessments.

### Data Sources

| Source | API | Purpose |
|--------|-----|---------|
| Office 365 Active User Detail | Graph Reports v1.0 | Last-activity dates per service |
| M365 App User Detail | Graph Reports v1.0 | Desktop/web/mobile app usage per app |
| Office 365 Activations | Graph Reports v1.0 | Platform activation counts |
| Email Activity | Graph Reports v1.0 | Send/receive/read counts |
| Teams User Activity | Graph Reports v1.0 | Chat/call/meeting counts |
| OneDrive Activity | Graph Reports v1.0 | File view/modify/sync/share counts |
| SharePoint Activity | Graph Reports v1.0 | File and page activity |
| Mailbox Usage | Graph Reports v1.0 | Mailbox size, item count, quota |
| Email App Usage | Graph Reports v1.0 | Which email clients per user |
| OneDrive Usage | Graph Reports v1.0 | Per-user storage and file count |
| Teams Device Usage | Graph Reports v1.0 | Which platforms for Teams |
| Sign-in Activity | Graph Beta | Last interactive/non-interactive sign-in |
| License Assignment States | Graph Beta | Direct vs group-based assignment |
| Subscription Lifecycle | Graph v1.0 | Expiry dates and SKU status |
| Admin Roles | Graph v1.0 | Directory role assignments |
| Mailbox Types + Holds | Exchange Online | User/Shared/Room/Equipment, Litigation Hold, Archive Status, Auto-Expanding Archive, Forwarding rules |
| Copilot Usage Detail | Graph Beta | Per-user Copilot activity across M365 apps |
| PSTN Call Records | Graph v1.0 (`getPstnCalls`) | Per-user domestic vs. international PSTN call volume for calling-plan right-sizing |
| Power BI activity log | Power BI Admin REST (`activityevents`, `capacities`, `groups`) | Author vs viewer classification of Power BI Pro holders over the configured reporting period, capped at 27 days (one day inside Microsoft's 28-day retention), plus workspace-to-capacity mapping and each viewed report's semantic-model placement for the Free-viewer rule, the per-user role, event count, last-activity date and client list carried on the report, shared-capacity activity by accounts holding no Power BI license, and whether a Premium Per User holder's recorded activity touched a Premium Per User workspace, for Premium Per User right-sizing |
| Cloud PC Provisioning | Graph v1.0 | Provisioned Windows 365 Cloud PCs per user |
| Cloud PC Usage Reports | Graph Beta | Remote connection hours over the report's own recent window (aggregated; not scoped by -ReportPeriod) |
| Assigned Licenses | Graph v1.0 | SKU IDs and disabled plans per user |
| Subscribed SKUs | Graph v1.0 | Tenant license inventory |

### Optimization Checks

167 checks across 70 scenario files (including two tenant-level findings), plus compliance cost tracking -- the full catalogue, check by check, is in [SCENARIOS.md](SCENARIOS.md).

| Area | Checks |
|---|---|
| Tier 0 — Unlicensed & Non-Human Accounts | 10 |
| Tier 1 — Quick Wins | 22 |
| Tier 2 — Right-Sizing Opportunities | 45 |
| Activity & Behavioral Analysis | 34 |
| Security & Compliance Coverage | 13 |
| Administrative & Compliance | 13 |
| Dormancy & Automation Detection | 9 |
| Usage Observations (standalone licenses only) | 4 |
| Operational Review | 11 |
| Cloud PC Optimization | 4 |
| Tenant-Level Optimization | 2 |
| **Total** | **167** |

## Requirements

### PowerShell 7

**PowerShell 7.0 or later is required** — run the audit with `pwsh`, not Windows
PowerShell 5.1 (`powershell.exe` / right-click "Run with PowerShell"). The orchestrator
and all post-processors carry `#Requires -Version 7.0` and fail immediately with a clear
message under 5.1.

```powershell
pwsh -File M365-LOA-v08.ps1
```

### PowerShell Modules

| Module | Required | Purpose |
|--------|----------|---------|
| Microsoft.Graph.Authentication | Yes | Graph connection |
| Microsoft.Graph.Users | Yes | User and license data |
| Microsoft.Graph.Reports | Yes | Usage report downloads |
| Microsoft.Graph.Identity.DirectoryManagement | Yes | SKU inventory, admin roles |
| ExchangeOnlineManagement | Optional | Mailbox type, shared mailbox, and MDO policy detection — without it the script skips mailbox type checks and MDO evaluation |
| ImportExcel | Optional | Excel workbook output (.xlsx) — without it the script produces CSV/TXT only |

If any required module is missing, the script **stops with a clear error** listing the exact
`Install-Module` commands needed — there is no auto-install path; install the listed modules
and re-run.

### Graph API Permissions

| Permission | Required For |
|------------|-------------|
| User.Read.All | User properties and assigned licenses |
| Reports.Read.All | All 11 usage reports |
| Organization.Read.All | Subscribed SKUs, subscription lifecycle |
| AuditLog.Read.All | Sign-in activity (beta) |
| Directory.Read.All | Required alongside `AuditLog.Read.All` for `auditLogs/signIns` non-interactive sign-in log queries -- Graph checks tenant licensing on this call and returns an intermittent 403 without it. **New in this release; existing app registrations must re-run the setup script and re-consent before this data is collected.** Requires Entra ID P1/P2 on the tenant; without the license (or without consent) the sign-in log profiling soft-fails and the 030/040 assessments simply keep their pre-existing hedged wording -- no scenario is skipped |
| RoleManagement.Read.Directory | Admin role assignments |
| Group.Read.All | Resolving license group names |
| Policy.Read.All | Conditional Access policies (risk-based CA detection) |
| DeviceManagementManagedDevices.Read.All | Enrolled device count (Intune shelfware detection) |
| CloudPC.Read.All | Windows 365 Cloud PC provisioning and usage reports |
| CloudLicensing.Read.All | Subscription trial state, assignment errors, capacity queue. This is a beta-only preview API -- a 403 on every run does not necessarily mean this scope's consent failed. Directory.Read.All (already requested above) is a valid Graph-accepted fallback credential for the same endpoint, so a customer who re-consents for that permission may see this warning disappear as a side effect. Degrades gracefully either way |
| CallRecords.Read.All | PSTN call log (`getPstnCalls`) for calling-plan right-sizing — domestic vs. international call volume. **New in this release; existing app registrations must re-run the setup script and re-consent before this data is collected.** Calling-plan scenarios degrade gracefully (skip / fall back) without it |
| Fabric tenant setting "Service principals can access read-only admin APIs" (scoped to the `M365-LOA Fabric Admin API` security group) | Power BI activity events and capacity inventory. Enabled by a Fabric administrator in the admin portal — the setup script creates the group and prints the steps. Without it the Power BI activity scenario is skipped and the SKU-only Power BI checks remain |
| ReportSettings.ReadWrite.All | Microsoft 365 usage reports hash UPNs by default; this permission flips the tenant setting to show real UPNs so the script can match usage to users. The customer must manually re-enable hashing after the assessment if desired |

### Exchange Online & Purview RBAC roles

Alongside the Graph API permissions, the setup script grants read-only Exchange Online and
Microsoft Purview management roles to the app's service principal. These are RBAC role
assignments (least-privilege, read-only) — they are **not** OAuth scopes, so they do not
trigger a Graph admin-consent prompt. The two Exchange Online roles are assigned with
`New-ManagementRoleAssignment` in the Exchange Online session; the retention role is granted
via a **Security & Compliance role group** (see the note under its table row) because that
role exists only in the Security & Compliance role store.

| Role | Required For |
|------|-------------|
| View-Only Configuration | Defender for Office 365 (MDO) policy rules — Safe Links / Safe Attachments / anti-phishing coverage — and the organization archive auto-expansion preflight via `Get-OrganizationConfig`. Assigned with `New-ManagementRoleAssignment` in the Exchange Online session |
| View-Only Recipients | `Get-EXOMailbox` — mailbox type (User/Shared/Room/Equipment), Litigation Hold, and archive status. Assigned with `New-ManagementRoleAssignment` in the Exchange Online session |
| View-Only Retention Management | `Get-RetentionCompliancePolicy` — Microsoft Purview retention-policy visibility. Retention is the third Purview signal (with DLP and sensitivity labels) behind the Business Premium Purview reclaim assessment and the E5 compliance-utilization summary. This role exists **only in the Security & Compliance role store**, not Exchange Online's, so the setup script grants it through a Security & Compliance PowerShell (`Connect-IPPSSession`) session: it ensures the app has a service principal in that store, then creates a role group (`M365-LOA Retention Readers`) carrying the role with the app as a member. **Existing app registrations must re-run the setup script to add this role.** Like the Exchange roles, this needs **no OAuth re-consent** — it is an RBAC role-group assignment, and the re-run stays idempotent (an already-granted role group is left in place, only a missing one is created). Without it, the retention fetch fails, retention reads as permanently unmeasured, and the retention-dependent assessments simply keep their existing hedged "could not be measured" wording — no scenario is skipped |

## Setup

Authentication is certificate-based only — there is no interactive/browser login path, and
no CLI parameters for the app registration identity or certificate. `Connection.psm1` throws
immediately if it can't find a valid app registration + certificate in `LOA-Connection.json`.

Run `LOA-App-Registration-Setup.ps1` to create a dedicated app registration with
certificate-based auth. This creates a `LOA-Connection.json` file that the main
script auto-detects from one of 4 candidate paths — no parameters needed on every run.

Each setup run writes a timestamped log to a `Logs` folder next to the script; if that folder
cannot be written, the run says so and carries on without a log. The log holds the tenant's own
ids, so it stays on the machine that ran the setup and is not part of the auditor package. The run ends with a banner that names any permission or role it could not grant or could
not confirm; `App-Registration-Details.txt` in the package has the line for each.

```powershell
# One-time setup (requires Global Admin)
.\App registration\LOA-App-Registration-Setup.ps1

# Then just run the report — connection config is auto-detected
.\M365-LOA-v08.ps1
```

To point the tool at a different app registration or certificate, edit `LOA-Connection.json`
directly (`ClientId`, `TenantId`, `CertificateThumbprint`) — there is currently no per-run
CLI override.

## Usage

```powershell
# Basic run (30-day lookback, output in <script folder>\output)
.\M365-LOA-v08.ps1

# Custom lookback and output folder
.\M365-LOA-v08.ps1 -InactiveSignInDays 30 -OutputFolder "C:\Reports"

# Run without Exchange Online (Graph-only mode) -- also skips Compliance by default
.\M365-LOA-v08.ps1 -SkipEXO

# Delta report comparing against a previous run
.\M365-LOA-v08.ps1 -PriorReportPath "C:\Reports\M365_LicenseOptimization_20260201.csv"

# Verbose per-user/per-scenario debug logging, skip heatmap generation
.\M365-LOA-v08.ps1 -VerboseLog -NoHeatmap

# Engagement's final run: restore the tenant privacy setting on completion
.\M365-LOA-v08.ps1 -RestorePrivacySetting
```

### Parameters

| Parameter | Default | Description |
|-----------|---------|-------------|
| `-ReportPeriod` | D90 | Lookback window: D7, D30, D90, D180 |
| `-OutputFolder` | `<script folder>\output` | Folder for output files (auto-created if missing) |
| `-InactiveSignInDays` | 30 | Days without sign-in to flag as dormant (1-365) |
| `-SignInMaxConcurrency` | 4 | Simultaneous non-interactive sign-in log queries (1-8). 1 runs them one at a time; only lower this if a tenant starts returning throttling errors on that endpoint. Raising it does not help -- Microsoft's published rate limit for this data, not the number of queries in flight, sets the ceiling |
| `-SkipEXO` | Off | Run without Exchange Online (skips mailbox type/litigation hold/MDO) |
| `-SkipArchiveSize` | Off | Skip the bounded Exchange Online archive-size collection stage. Existing or unknown archives remain blank and marked unmeasured; independently proven absence remains unmarked |
| `-MaxArchiveMailboxes` | 2000 | Positive cap on the number of archive mailboxes selected for measurement. If the selected population exceeds the cap, the whole archive-size stage is skipped before mailbox statistics calls |
| `-SkipCompliance` | Value of `-SkipEXO` | Skip Security & Compliance posture collection (DLP, sensitivity labels, retention) |
| `-VerboseLog` | Off | Enable DEBUG-level logging for per-user/per-scenario tracing |
| `-NoHeatmap` | Off | Skip automatic heatmap HTML generation after CSV export |
| `-RestorePrivacySetting` | Off | Restore the tenant report privacy setting (`displayConcealedNames = true`) at run completion. Leave off for every run except the engagement's last — `displayConcealedNames` changes take time to propagate into Graph usage reports, so restoring after every run would return hashed UPNs on the *next* run. Pass this switch only on the final run of an engagement (GDPR: the unhidden state should not outlive the engagement) |
| `-KeepHashedUPNs` | Off | Skip unhiding user data in Graph usage reports (leave `displayConcealedNames` as-is). By default the setting is unhidden automatically, same as v0.7.1. Pass this switch to opt OUT on a run where hashed/pseudonymized UPNs are acceptable or required |
| `-PriorReportPath` | (none) | Previous run's main CSV for delta analysis |

## Output Files

The full pipeline generates up to 13 files with a timestamp suffix — all generated
automatically by the orchestrator; each post-processor is wrapped in try/catch so one
failing does not stop the audit or the others:

| # | File | Description |
|---|------|-------------|
| 1 | **M365_LicenseOptimization_{ts}.csv** | Main per-user report: usage data, platform flags, intensity scores, capability levels, cost, assessment text, pre-computed `Estimated Annual Savings (EUR)` and `Estimated Compliance Cost (EUR)` columns, plus the unconditional `Archive Size (MB)` field after `Guest Invitation` |
| 2 | **M365_ServicePlanDetail_{ts}.csv** | Granular SKU and service plan breakdown per user with provisioning status |
| 3 | **M365_SkuInventory_{ts}.csv** | Tenant-level license inventory with friendly names, consumed/available counts, pricing, subscription status, and expiry dates |
| 4 | **M365_OptimizationSummary_{ts}.txt** | Human-readable summary: executive summary with tiered savings model, cost analysis, assessment distribution, Copilot reclaim pipeline breakdown, data collection warnings, manual audit checklist (from LOA rule pack) |
| 5 | **M365_ExecutiveSummary_{ts}.csv** | 9-tier executive summary: Tier 1 quick wins, Tier 2 right-sizing, Tenant optimization, Product flags, Copilot pipeline, Operational Review, Licensing Compliance (CA/MDO/PIM breakdown), Security & Compliance coverage, and Security Posture distribution |
| 6 | **M365_LicenseOptimization_{ts}.xlsx** | Excel workbook with up to 15 worksheets (see below) |
| 7 | **M365_LicenseDelta_{ts}.csv** | *(if `-PriorReportPath` provided)* Delta analysis: user changes, cost trends, assessment shifts, dormancy/Copilot adoption tracking |
| 8 | **M365_LicenseGroups_{ts}.csv** | Entra ID licensing groups with membership type, member count, and assigned SKUs |
| 9 | **M365_OptimizationHeatmap_{ts}.html** | *(generated by M365-Heatmap.ps1)* Interactive HTML dashboard with up to 8 tabs: Overview tiles, Assessments by Category, Assessments by User, Assessments by SKU, License Groups, Workload Usage Matrix, Licenses & Subscriptions (conditional — subscription alerts plus a complete License Inventory of every owned SKU), Copilot Adoption (conditional). Includes a Decision Framework overlay, a Tile Reference Legend with all categories grouped by priority tier, and tenant display name in the header. |
| 10 | **M365_AssessmentReport_{ts}.docx** | *(generated by M365-AssessmentDoc.ps1 + generate-report.js)* Word assessment report in the house document template (cover, Table of Contents, numbered sections) with executive financial summary, tiered findings, compliance cost callout, and disclaimers |
| 11 | **M365_LicenseAssessment_{ts}.xlsx** | *(generated by M365-SummaryXLS.ps1)* Customer-facing Excel workbook — post-processed copy with assessment language, category coloring, rebuilt tabs by primary category, and zero-cost/informational rows removed from summary |
| 12 | **M365_RemediationPlan_{ts}.html** | *(generated by M365-RemediationPlan.ps1)* Interactive remediation dashboard — phased work plan (Phase 1 quick wins, Phase 2 verification-gated right-sizing, Phase 3 structural projects) plus an independent compliance-investment lane, package cards with savings/risk/renewal-deadline chips, per-user drill-down with the assessment text rendered in the heatmap's tag-bubble format, client-side progress tracking (checkmarks auto-saved to localStorage per report, Export/Import/Reset), cross-tile indicators for users appearing in more than one package, and `?demo=1` anonymization for sales decks |
| 13 | **M365_RemediationProposal_{ts}.docx** | *(generated by M365-RemediationDoc.ps1 + remediation-doc.js)* Printable remediation proposal in the same house document template — executive payback summary, a page per phase with package tables (recoverable spend, affected users, renewal deadlines) and per-package steps/prerequisites/verification questions, a compliance-investment section, an "unplanned findings" appendix for any savings-bearing tag not yet mapped to a package, and an editable closing page for the account manager's next-step quotation |

Both remediation deliverables are pure transforms over the CSVs already produced in Stage 5
(built by `modules/RemediationEngine.psm1` + `remediation/RemediationActions.json`) — they
regenerate from any past output folder without re-connecting to the tenant, and carry no
effort-hours or payback pricing (that is scoped separately as a fixed-price engagement quote).

### Sharing Deliverables Outside the Engagement

The HTML heatmap (file 9 above) embeds real display names, UPNs, and per-user assessment
text directly in the page and has no demo or anonymized variant — do not send it, or a
screenshot of it, outside the engagement team. The remediation plan HTML (file 12) is
similar: its default output also embeds real data, and the in-browser `?demo=1` view only
masks names on screen (the underlying page source is unchanged, so it is not safe to hand
over as a file). Generating `M365-RemediationPlan.ps1` with the `-DemoOutput` switch writes
a second, separate file with every identifier replaced server-side before the page is
written — that file is the only deliverable in this pipeline that is safe to share outside
the engagement.

#### Excel Worksheets

| # | Sheet | Content |
|---|-------|---------|
| 1 | Executive Summary | Tiered savings model, key metrics, unassigned license inventory |
| 2 | User Report | Full per-user data with conditional formatting |
| 3 | Admin Review | *(if matching users)* Users flagged for admin review — color-coded blue tab |
| 4 | Dormant | *(if matching users)* Dormant accounts with no sign-in — red tab |
| 5 | Disabled Account | *(if matching users)* Disabled accounts with paid licenses — red tab |
| 6 | Guest Account Waste | *(if matching users)* Guest users with paid licenses — yellow tab |
| 7 | Shared Mailbox | *(if matching users)* Shared mailboxes with license assessments — green tab |
| 8 | Automation Account | *(if matching users)* Service/sync accounts — grey tab |
| 9 | Never Signed In | *(if matching users)* Accounts that have never signed in — red tab |
| 10 | Service Plans | Granular SKU/service plan per user |
| 11 | SKU Inventory | Tenant license inventory with pricing and expiry highlighting |
| 12 | Group Licensing | *(if group-based licensing detected)* Entra ID groups with assigned licenses, member counts, disabled plans |
| 13 | Cost by Department | Department-level cost aggregation with bar chart |
| 14 | Assessments | Category-level summary with costs and pie chart |
| 15 | Intensity Analysis | *(if usage data available)* Per-user workload intensity cross-tab (Exchange, Teams, OneDrive, SharePoint) |

## Output Pipeline

```
M365-LOA-v08.ps1  (orchestrator)
│
├── Stage 1-4  Auth, Graph download, data collection
│
├── Stage 5    CSV output  (OutputWriter.psm1 + SummaryEngine.psm1)
│   ├── M365_LicenseOptimization_<ts>.csv
│   ├── M365_SkuInventory_<ts>.csv
│   ├── M365_LicenseGroups_<ts>.csv
│   ├── M365_ServicePlanDetail_<ts>.csv
│   ├── M365_ExecutiveSummary_<ts>.csv
│   └── M365_OptimizationSummary_<ts>.txt
│
└── Stage 6    Post-processors — all run automatically by the orchestrator (each
    │          wrapped in try/catch; a failure logs a warning and does not stop
    │          the audit or the remaining post-processors)
    ├── modules/ExcelWriter.psm1          ← runs in-process (data already in memory)
    │   └── M365_LicenseOptimization_<ts>.xlsx  (9 sheets)
    │
    ├── M365-Heatmap.ps1                  ← spawned as child process, reads CSVs
    │   └── M365_OptimizationHeatmap_<ts>.html
    │
    ├── M365-SummaryXLS.ps1               ← reads XLSX → customer-facing copy
    │   └── M365_LicenseAssessment_<ts>.xlsx
    │
    ├── M365-AssessmentDoc.ps1            ← reads .txt + XLSX → Word report
    │   └── M365_AssessmentReport_<ts>.docx
    │
    ├── M365-RemediationPlan.ps1          ← reads CSVs → phased remediation dashboard
    │   └── M365_RemediationPlan_<ts>.html
    │
    └── M365-RemediationDoc.ps1           ← reads CSVs → remediation proposal (calls remediation-doc.js)
        └── M365_RemediationProposal_<ts>.docx

─── Standalone — not run by the orchestrator, invoke manually ───────────────

M365-MakeXLS.ps1             (reads CSVs → regenerate XLSX without re-running audit)
└── M365_LicenseOptimization_<ts>.xlsx
```

## Performance

| Tenant Size | Approximate Runtime |
|-------------|-------------------|
| 1,000 users | ~2 minutes |
| 10,000 users | ~5 minutes |
| 100,000 users | ~15 minutes |

Runtime is dominated by Graph report downloads and Exchange Online queries. License
processing is done entirely in-memory with no per-user API calls.

Non-interactive sign-in log profiling (for the Automation Account and Dormant assessments)
adds a per-candidate Graph query -- up to 300 candidate accounts, up to 3 pages each -- so
added time scales with the candidate count up to that cap: a handful of
stale-but-token-refreshing candidates adds little to no time, while a large qualifying
population (approaching the 300-account cap) adds a few minutes to the run, even if the
tenant is well under its total user-count cap. Queries run four at a time, held to
Microsoft's documented request-rate limit for this endpoint on average, which is the
practical floor for this stage: roughly 100 candidates takes about 4-5 minutes rather than
the 16+ minutes the same work took when each query waited for the previous one to finish.
Tenants without Entra ID P1/P2, or without the required Graph consent, see no added time at
all, because profiling is skipped entirely rather than run and fail.

## Updating SKU Data

`M365SkuData.json` is the single source of truth for SKU reference data: friendly names,
suite-to-service-plan mappings, plan capabilities, capability aliases, add-on bundles,
premium suite lists, and coverage aliases. The main script warns if the file is older
than 90 days. To refresh SKU friendly names:

1. Download the latest CSV from [Microsoft's licensing reference](https://learn.microsoft.com/en-us/entra/identity/users/licensing-service-plan-reference)
2. Save as `ms_licensing_reference.csv` in the script directory
3. Run `_extract_sku_names.ps1`

```powershell
.\_extract_sku_names.ps1
# Or specify a custom CSV path:
.\_extract_sku_names.ps1 -CsvPath "C:\Downloads\licensing_reference.csv"
```

## Development checks

PowerShell static analysis is pinned to PSScriptAnalyzer 1.25.0. After installing that
version, run `pwsh -NoProfile -File ./tools/Invoke-LoaScriptAnalysis.ps1`. The default
scan covers Git-visible `.ps1`, `.psm1`, and `.psd1` files, including untracked additions,
while excluding tests, ignored content, deleted files, and the frozen `M365-LOA.ps1`
legacy baseline. Reports are written to `output/script-analysis/`.

Each safe run replaces its prior report. An output path through a junction or symbolic link
is rejected before the runner touches an existing report. Errors and parse errors fail the
command. Warnings are reported for review and fail only
when `-FailOnWarning` is supplied. Use `-Path <file-or-directory>` for a focused scan;
explicit directory scans refuse junctions and symbolic links rather than entering shared
targets. The analyzer inspects source and never runs the target scripts.

## Project Structure

```
M365-LOA-v08.ps1                         # v0.8 orchestrator -- imports modules, runs the
                                          # per-user scenario engine, invokes post-processors
modules/
  Classes.psm1                           # Core types: UserContext, Recommendation
  ScenarioEngine.psm1                    # Scenario loader/runner (Import-Scenarios, Invoke-Scenarios)
  Helpers.psm1                           # Logging, Graph retry, SKU resolution, CSV-injection guards
  Connection.psm1                        # Microsoft Graph + Exchange Online authentication
  GraphCollection.psm1                   # Parallel usage-report + Copilot report download
  PstnCollection.psm1                    # Per-user PSTN call profile (getPstnCalls) for calling-plan right-sizing
  PbiActivityCollection.psm1             # Power BI Admin activity log + capacity inventory for Pro right-sizing (scenario 176)
  SignInLogCollection.psm1               # Non-interactive sign-in log profiling (beta, 7-day window) -- automation vs. user-device signature
  SkuInventory.psm1                      # SKU maps, Cloud PC usage, pricing, license assignment states
  ExoCollection.psm1                     # Exchange Online mailbox types, MDO policy coverage
  EntraCollection.psm1                   # PIM roles, admin roles, CA policies, Intune device data
  ComplianceCollection.psm1              # Purview: DLP policies, sensitivity labels, retention
  UserContext.psm1                       # Builds the per-user UserContext from all lookups
  ExcelWriter.psm1                       # 9-sheet XLSX workbook
  OutputWriter.psm1                      # CSV row builder + export (formula-injection-safe)
  SummaryEngine.psm1                     # Executive summary CSV + .txt report
  TagDisplay.psm1                        # Shared tag label/colour maps (heatmap + remediation dashboard)
  RemediationEngine.psm1                 # Phased remediation-plan engine (pure CSV transform, no Graph)
  TargetLicense.psm1                     # Base-licence right-sizing model (pure CSV transform, no Graph)
  DocxFinalize.psm1                      # Word refresh of the two docx deliverables (Table of Contents, document properties), watchdog-guarded
scenarios/                               # 70 per-scenario .ps1 files, each returns a hashtable
                                          # definition (Tag, Category, Tier, Confidence, Priority, Evaluate)
remediation/
  RemediationActions.json                # Single source of truth: action metadata per savings/compliance tag
tools/
  Invoke-SeatSweep.ps1                   # Differential seat sweep: the full check set over 132,840 synthetic seats on two trees, every difference classified -- the gate for any change to a figure
  SeatSweep.Worker.ps1                   # Its per-tree worker (runs in a child pwsh, one per tree)
  SeatSweep.Compare.psm1                 # Its comparator and markdown summary
  SeatSweep.Grid.psd1                    # Its seat grid as data: license stacks, account shapes, traits, tenant axes
  Measure-AssessmentText.ps1             # Read-only measurement of assessment card length against the dashboards' sentence budget
tests/                                   # Pester test suite
  js/                                    # Node test suite for the two docx generators, 184 tests
M365-Heatmap.ps1                         # Interactive HTML dashboard generator
M365-SummaryXLS.ps1                      # Customer-facing XLSX post-processor
M365-AssessmentDoc.ps1                   # Word assessment report generator (calls generate-report.js)
M365-RemediationPlan.ps1                 # Remediation dashboard HTML generator
M365-RemediationDoc.ps1                  # Remediation proposal docx generator (calls remediation-doc.js)
M365-MakeXLS.ps1                         # Standalone: regenerate XLSX from CSVs without re-running the audit
docx-brand.js                            # The house Word template as code (page geometry, styles, numbering, artwork, cover, TOC) shared by both docx builders
generate-report.js                       # Node.js docx builder for the assessment report (requires: npm install docx)
remediation-doc.js                       # Node.js docx builder for the remediation proposal
M365SkuData.json                         # SKU reference data (names, suite maps, capabilities, aliases)
M365SkuPricing.csv                       # SKU monthly prices (EUR) — editable CSV
LOA_RulePack_M365.json                   # Manual audit checklist rules and documentation refs
assets/                                  # Word-document artwork (header-allpages.jpg, header-frontpage.jpg, footer-frontpage.jpg; not tracked in git, a missing file is reported at generation time)
App registration\
  LOA-App-Registration-Setup.ps1         # App registration + certificate setup
README.md                                # This file: overview, setup, usage, outputs, current release
SCENARIOS.md                             # Full catalogue of the 167 optimization checks
CHANGELOG.md                             # Full version history (newest first)
```

## Notes

- Usage data has ~48 hour reporting latency from Microsoft
- UPNs are unhidden automatically for the run (this is a tenant-wide setting; pass
  `-KeepHashedUPNs` to opt out and leave it as-is) — pass `-RestorePrivacySetting` on the
  engagement's *final* run to restore hashing, or restore it manually in M365 Admin
  Center. Leave `-RestorePrivacySetting` off on every earlier run: `displayConcealedNames`
  changes take time to propagate into Graph usage reports, so restoring after every run
  would return hashed UPNs on the next one
- **Closing out an engagement — privacy and data-handling checklist.** The `output` folder
  produced by a run (CSVs, XLSX workbooks, the heatmap/remediation HTML, the assessment and
  remediation Word documents) is customer data, and so is the log file the run writes
  alongside it — both name real users, mailboxes, and license assignments. Before handing
  the engagement off as complete:
  - Run the final audit with `-RestorePrivacySetting` so `displayConcealedNames` is restored
    (GDPR: the unhidden state should not outlive the engagement) — see the parameter table
    above; verify in M365 Admin Center > Settings > Org settings > Reports if the run
    reported a restore failure
  - Move or archive the `output` folder (CSVs, XLSX, HTML, Word documents, the run log) to
    wherever the engagement's customer data is retained, and remove it from any local/shared
    location it isn't meant to persist in
  - Never send a standard-output deliverable, a screenshot of one, or the log file outside
    the engagement team — see "Sharing Deliverables Outside the Engagement" above for which
    deliverable (only the remediation plan's `-DemoOutput` file) is safe to hand over as-is,
    and which (the HTML heatmap) has no safe variant at all
- Sign-in activity uses the beta Graph API and requires `AuditLog.Read.All`
- Non-interactive sign-in log profiling (for the 030/040 automation-vs-user-device evidence)
  uses the beta `auditLogs/signIns` endpoint over a 7-day window, capped per user, and requires
  `Directory.Read.All` alongside `AuditLog.Read.All` plus Entra ID P1/P2 on the tenant. It
  soft-fails on missing license, missing consent, or a collection error -- 030/040 keep their
  pre-existing hedged wording with no scenario skipped. Microsoft Graph enforces a strict
  5-requests-per-10-seconds-per-app-per-tenant limit on this resource, so a run profiling
  100+ candidates still takes a few minutes. Requests run four at a time and are paced so
  that the *average* rate stays under that documented ceiling (proactive delay, not reactive
  429 retries), which is what keeps the stage close to the fastest Microsoft actually
  permits; a live `Write-Progress` status bar reports "N / Total candidates" with an ETA so
  the wait doesn't read as hung. The first candidate is always queried on its own first, so a
  tenant that cannot use this endpoint at all fails after a single request rather than a wave
- Mailbox type detection requires `ExchangeOnlineManagement` module (optional)
- The two Word deliverables read their artwork from `assets/` by the template's own file
  names (`header-allpages.jpg`, `header-frontpage.jpg`, `footer-frontpage.jpg`); the folder is
  not tracked in git, and a missing file is reported on the console at generation time while
  the document still renders. The cover's identity block names the consultant when the
  optional `LOA-Engagement.json` (also untracked) carries `ConsultantName` and
  `ConsultantRole`; otherwise it names the organisation alone. Where Word is installed on
  the machine running the report, Word refreshes and re-saves each document after it is
  written (`modules/DocxFinalize.psm1`), filling the Table of Contents so no update prompt
  shows on first open; without Word, Word fills it when the document is first opened and
  asks once whether to update the document's fields -- answer Yes
- The script uses `Set-StrictMode -Version Latest` for reliability

## Version

Current: **v0.9.229** -- latest change below; the full history (234 entries) is in
[CHANGELOG.md](CHANGELOG.md).

### Unreleased

- A room that keeps an F5 Compliance-type add-on for its hold or auto-expanding archive now also
  keeps the Microsoft 365 F1 or F3 the add-on is licensed on, instead of putting that licence
  forward for removal (and, on a blocked room or beside a Teams Rooms licence, booking it). The
  archive-storage warning names a kept add-on whose own archive plan is off, and the shared-mailbox
  archive option is compared against the mailbox licence it replaces too. Release notes for the
  two F5 Compliance archive changes below are corrected. Gated on 8,623 tests across 55 files
  (0 failed, 1 skipped).

- A room whose litigation hold or auto-expanding archive is licensed by an archiving add-on
  (Exchange Online Archiving, or F5 Compliance and its frontline siblings) keeps the add-on together
  with the Exchange Online Plan 1 or Kiosk plan it sits on, standalone or in a suite such as E1 or
  F3, and the card names that plan; it used to book them for removal (EUR 51.96 to EUR 135.60 a
  year). With that plan switched off the pair is still kept and the card says to switch it back on;
  a licence whose archive rides on its switched-off Exchange Online (Plan 2) plan is named by that
  plan. An add-on with no such plan beside it is booked, as the archiving add-on alone already was.
  Gated on 8,324 passing tests across 56 files on PowerShell 7.4.6 under Linux (the 135
  host-specific failures master shows there are unchanged, 130 skipped).

- A service plan switched off on one licence no longer reads as switched off on every licence the
  account holds. Office 365 E3 and Microsoft 365 E3/E5 with their Exchange Online (Plan 2) plan
  switched off no longer read as holding a mailbox plan or an archive, and the cards name the
  switched-off plan instead of advising an upgrade to it. A downgrade nets the Entra ID P1 or
  Defender for Office 365 it takes away only when no licence that stays provides it, and the
  compliance check no longer reports one missing that another licence provides. Gated on 8,637
  tests across 56 files (0 failed, 2 skipped) on PowerShell 7.6.4.

- Three wording details on the legacy-protocol and forwarding findings: the singular where the only
  earlier finding counting part of the licence is the legacy-protocol replacement, "the Exchange
  plan this route would keep" in the Mail Contact sentence, and the report named where the two usage
  reports disagree on Outlook on the web. No figure changes. Gated on 8,599 tests across 55 files
  (0 failed, 2 skipped) on PowerShell 7.6.4.

- On an account used only through POP3, IMAP or SMTP, Office used on the web, Cloud PC connected
  hours and Power BI report views now count as a person at work, as Teams, OneDrive and SharePoint
  activity already did, so the legacy-protocol replacement books nothing there and the finding
  that prices that use books instead. Beside a booked replacement, a mailbox that forwards all its
  mail externally now books the rest of the licence at review -- a Mail Contact frees the Exchange
  plan the replacement keeps as well -- so the row shows the whole route once; wherever the
  legacy-protocol finding appears beside an external forward, the forwarding finding says the Mail
  Contact needs that access retired first and stays at review. The forwarding finding reads the same three uses itself, so a
  forward-only mailbox whose owner works on the web, on a Cloud PC or in Power BI is no longer put
  forward for a Mail Contact conversion of its whole licence. Gated on 8,582
  tests across 55 files (0 failed, 2 skipped) on PowerShell 7.6.4.

- A held Microsoft 365 F5 Compliance, F5 Security + Compliance or Security and Compliance for
  Firstline Workers add-on now counts as the archive an Exchange Online (Plan 1) mailbox keeps --
  each includes Exchange Online Archiving -- so the Kiosk downgrade books its saving instead of
  pricing a second archiving add-on, and says to switch the add-on's archive plan back on where it
  is off. Beside Plan 1 the archive-storage warning reads against the 100 GB expanded allocation;
  the 50 GB reference still applies where the add-on's own archive plan is off and no other enabled
  licence kept on the account supplies the archive. Gated on 8,535 tests across 55 files (0 failed, 2 skipped) on PowerShell 7.6.4.

- Four licence bundles now match the service plans Microsoft publishes for them. Teams Rooms Pro,
  Premium and Standard include no Exchange Online plan, so a room that needs Exchange rights keeps
  the licence providing them, and an Exchange plan beside a Teams Rooms licence is no longer called
  a duplicate. Microsoft 365 Business Premium Donation's bundle now lists Business Premium's plans,
  so a standalone of a plan it includes, held beside it, is called a duplicate (it has no price,
  so it is not treated as a paid Business Premium seat). Microsoft 365 Security and Compliance
  for Firstline Workers counts as providing Entra ID P2, Defender for Identity and Defender for
  Cloud Apps. The Purview Suite (FLW) and for Business are not read as including
  archiving: Microsoft publishes no plan list for either. Gated on 8,487 tests across 54 files (0
  failed, 2 skipped) on PowerShell 7.6.4.

- Microsoft 365 F5 Compliance, F5 Security + Compliance and Security and Compliance for Firstline
  Workers now count as including Exchange Online Archiving (Microsoft lists it in all three). An
  archiving add-on held beside one is put forward as a duplicate (EUR 31.20/yr), a room on hold keeps
  the add-on for its hold, and the archive cards no longer tell its holders to add archiving. None of
  the three gives a mailbox, so a guest holding one still gets the Kiosk replacement where it fits,
  and the guest review prices a replacement before handing one back from a mailbox that needs its
  archive. Gated on 8,422 tests across 53 files (0 failed, 2 skipped) on PowerShell 7.6.4.

- On an account used only through POP3, IMAP or SMTP, the findings for licences the legacy-protocol
  replacement already covers no longer book beside it; where another finding removes the very
  Exchange Online plan that replacement keeps, the two are alternatives and the replacement books
  only what its route saves beyond that removal. Gated on 8,439 tests across 52 files (0 failed, 2
  skipped) on PowerShell 7.6.4.

- A licence whose plan is switched off on it and on the licence that includes or covers it is now
  put forward at Review, hedged as likely redundant -- it provides nothing, and the other licence
  provides the service once its plan is back on. Gated on 8,398 tests across 52 files (0 failed, 2
  skipped) on PowerShell 7.6.4.

- The duplicate check reads which licence has a plan switched off. A suite whose own Exchange,
  archive or SharePoint plan is off no longer puts a live standalone of it forward at High: the
  card keeps its money at Review and says to switch the suite's plan back on first, unless another
  licence provides the service live -- that one claims the standalone first, at High. A licence whose
  own plan is off beside one that provides it live is now put forward at High. Gated on 8,397 tests
  across 52 files (0 failed, 2 skipped) on PowerShell 7.6.4.

- The Business Premium to Business Standard downgrade is no longer suggested for a mailbox on
  litigation hold, with an auto-expanding archive, with a cloud archive for an on-premises mailbox
  or with an archive of 50 GB or more -- Business Standard includes none of these. Where the run
  could not read the hold or archive state, the card stays at review and books nothing. Gated on
  8,371 tests across 51 files (0 failed, 2 skipped) on PowerShell 7.6.4.

- A switched-off Exchange Online Archiving plan (Business Premium, its no-Teams editions, the
  archiving add-on) is now seen, and counts as off only when no other licence the account holds
  still provides the archive -- so an add-on switched off beside Business Premium, E3/E5 or
  Exchange Online (Plan 2) is still a duplicate. The same rule books the Exchange Server archive
  add-on switched off beside Plan 2 as redundant (EUR 31.20/yr); every other switched-off plan
  reads as before. Where the archive is switched off, the cards name the licence and say to switch
  it back on; a Plan 1 or E1 user with a working archiving add-on is no longer told to add one.
  Gated on 8,355 tests across 51 files (0 failed, 2 skipped) on PowerShell 7.6.4.

### v0.9.229 -- Four corrections: only real price gaps are named, four report details match the data, Exchange Online (Plan 2) beside Business Premium gets its real reason, and a dormant admin who only receives mail is assessed

- The price-list warning names only prices that are really missing. Microsoft 365 Copilot
  Business is now priced (EUR 19.11/month), named and held to its Business-plan prerequisite
  under the part number a tenant reported for it, `MICROSOFT_365_COPILOT_FOR_BUSINESS`, so its
  seats count toward spend and the dashboard's Copilot investment. Three free licences (the
  Dynamics 365 Marketing user licence, Business Central for IWs, Power Apps and Logic Flows) read
  EUR 0.00 and leave the warning, as does a tenant-level licence; a EUR 0.00 row alone is not read
  as an answer, because some are placeholders for a paid product. Paid Dynamics 365 apps appear on a
  separate "Not assessed" line: the assessment collects no Dynamics 365 usage, so they stay out of
  spend and savings. Gated on 8,260 tests across 50 files (0 failed, 2 skipped) on PowerShell
  7.6.4.

- Four report details now say what the data shows. Disabled accounts are split into paid
  and free-licence-only by the licences each one holds (the split was fixed at "all paid").
  Microsoft Defender for Endpoint Server, licensed per onboarded server, leaves the
  unassigned-licence waste and the remediation plan's licence reduction, and is listed on its own
  line to compare with the onboarded servers in Microsoft Defender. Executive-summary amounts
  always carry two decimals, and an account with no licence reads "No Findings - no license
  assigned." instead of "active user with matching license profile". Gated on 8,247 tests across
  50 files (0 failed, 2 skipped) on PowerShell 7.6.4.

- Exchange Online (Plan 2) beside Business Premium gets its real reason: not "fully covered" --
  Business Premium does not include Plan 2 -- but covered by Business Premium's 100 GB mailbox
  (since July 2026) and its archiving; the check now requires a mailbox at least that large plus
  archiving, and the saving is unchanged unless an Exchange plan is switched off for the user --
  then a Plan 2 that is the live mailbox, or one beside a 50 GB or archive-less suite, is no
  longer put forward. The Business Premium (no Teams) licences are recognised as including
  Exchange Online Archiving, so a standalone Plan 2 or archiving add-on beside one is flagged as a
  duplicate. Gated on 8,239 tests across 50 files (0 failed, 2 skipped) on
  PowerShell 7.6.4.

- A dormant admin whose only activity is received mail is now assessed as a dormant admin, like
  an admin with no mail at all: the full licence cost, with a prompt to confirm the mailbox is not
  an alert address first. Before, received mail kept the dormant-admin card off while the general
  dormant card books nothing for an admin, so the licence was never put forward and the summary
  counted no dormant admins. Gated on 8,236 tests across 50 files (0 failed, 2 skipped) on PowerShell 7.6.4.

- **Verified at release scale.** The full suite passed 8,301 tests with zero failures and two
  skips, both environment-dependent. The tracked sweep over 49,248 synthetic seats against
  v0.9.228 passed with zero scenario errors on either side and no row booking more than its
  licence cost: 1,132 accounts book more, 214,151.76 EUR in total, none book less, and every class
  of seat was traced to a change above and checked against the price list rather than taken from
  the summary. 428 dormant admins whose only activity is received mail now book their full licence
  cost (119,975.28 EUR); 28 more such admins get the dormant-admin finding with no change in the
  booked figure -- 24 hold a telephony licence whose line use could not be checked and stay at
  review with no figure, and 4 had already booked their full cost. 320 accounts holding Microsoft
  365 Copilot Business under the part number a tenant reports now count its 229.32 EUR a year, 4
  of them net of another finding (73,343.04 EUR): on 156 the Copilot finding puts the licence
  forward at high confidence instead of at review with no figure, on 152 a finding that prices the
  account's whole stack -- a removal, a guest's replacement plan, or the legacy-protocol,
  non-human or shared-mailbox finding -- now includes it, and on 12 shared mailboxes and rooms a
  non-human-account finding newly names it. 212 accounts holding a Business Premium (no Teams)
  licence book the standalone Exchange Online (Plan 2) or archiving add-on beside it, now flagged
  as a duplicate -- 28 of them only up to their licence cost or net of a guest finding (11,833.44
  EUR). 172 guest accounts holding Enterprise Mobility + Security E5 beside a licence now marked
  free no longer have a replacement mailbox plan held back -- Exchange Online Plan 1, with
  archiving or Plan 2 where the mailbox needs it (9,000.00 EUR). The other findings on those
  accounts move with them: in wording, by netting out a licence another finding now books, or by
  standing down. One known pair is disclosed rather than fixed in this release: on 24
  legacy-protocol accounts whose mailbox needs Plan 2 (a hold, an auto-expanding archive, a large
  mailbox or an archive of 50 GB or more) and that hold Business Premium (no Teams) beside a
  standalone Plan 2, the legacy-protocol finding keeps the Plan 2 that the new duplicate finding
  removes. The two propose opposite routes, and the row now books up to the account's full licence
  cost -- 679.20 EUR of the total -- where either route on its own saves less. The same pair
  already stood beside Business Premium; it is filed as a follow-up. On 44 accounts the itemised
  breakdown now sums above the licence cost: 20 are those legacy-protocol accounts, and on the
  other 24 -- guests holding Business Premium (no Teams) beside Plan 2 or the archiving add-on --
  a whole-account guest finding and the new duplicate list the same licence, and the booked figure
  stays at the licence cost.

### v0.9.228 -- The setup script says when it did not finish, keeps a log of the run, and treats an unanswered prompt as No

- A setup prompt nobody answers now counts as No. With no input to read, "Do you want to
  continue?" used to let the setup go on as if the answer were Y, and "Use existing app?" let it
  go on with no app; both now cancel, and an optional step is skipped as if declined. A typed Y or
  N works as before. For an Exchange role that was not granted or could not be confirmed,
  App-Registration-Details.txt now names the Exchange service principal the role needs first
  (`New-ServicePrincipal`, "if absent"). No permission or role changes. Gated on 8,227 tests
  across 50 files (0 failed, 2 skipped) on PowerShell 7.6.4.

- The customer setup script now says when it did not finish, and keeps a log of the run. The
  closing banner follows the grant outcomes App-Registration-Details.txt records: a failure turns
  it into "SETUP COMPLETE -- WITH WARNINGS, action required" and is named, and an item the run
  could not confirm is listed under "please confirm" and never called a failure. Each run writes a
  timestamped log to a Logs folder next to the setup script (or says it could not and carries on);
  the log stays on that machine and is not part of the auditor package. Also fixed: the Exchange
  Online API permission's admin consent is now checked, where it used to be listed as granted on
  every run, and neither a refused consent nor a failed update of the app's API permissions is
  announced on screen as done any more; an Exchange step that failed before reaching the roles now
  counts as failed, the details file's manual Exchange command names the role rather than the
  outcome, the script uses the service principal it confirmed when Graph returned nothing on
  creation, the Exchange fallback script lands next to the setup script rather than in the folder
  the setup was started from, a window set to stop on every error no longer cuts the setup short,
  and the script now parses under Windows PowerShell 5.1. No permission or role
  changes. Gated on 8,204 tests across 50 files (0 failed, 2 skipped -- the opt-in Word refresh
  path (`LOA_TEST_WORD=1`) and the symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **Verified at release scale.** The full suite passed 8,227 tests with zero failures and two
  skips, both environment-dependent. The tracked sweep over 43,260 synthetic seats against
  v0.9.227 passed with zero scenario errors on either side and found every seat identical: no
  figure, tier or assessment text moved, as expected for a release that changes only the
  customer setup script, which no assessment reads.

### v0.9.227 -- Assessment colours reach every tab, and a card that books nothing gives one reason for it

- The licences a card names are listed in the same order every time. Where an assessment notes
  that another finding already puts a licence forward, two runs on the same data could list those
  licences in a different order. They are now always listed in a fixed order, led by the finding
  the assessment ranks first, so the same data produces the same wording and two reports of one
  tenant can be compared line by line. No figure, finding or confidence changes -- across the
  43,260-account test grid the only difference is the order of the names in that one sentence. Gated on 8,129 tests across 50 files (0 failed, 2 skipped -- the
  opt-in Word refresh path (`LOA_TEST_WORD=1`) and the symbolic-link probe this host cannot
  grant) on PowerShell 7.6.4.

- A legacy-protocol card that books nothing now gives one reason for it, and still names the
  other assessment. Where a separate Exchange right-sizing assessment keeps the Exchange Online
  Archiving add-on beside Exchange Plan 1, the card used to give two unrelated causes for one nil
  figure, several bullets apart. It now states the cause its own evidence establishes and adds
  one plain sentence naming what the other assessment proposes, so the two are not read as
  additions. Wording only: rendering all 43,260 grid seats on both versions produced 105,980
  identical assessments. Gated on 8,121 tests across 50 files (0 failed, 2 skipped -- the opt-in
  Word refresh path (`LOA_TEST_WORD=1`) and the symbolic-link probe this host cannot grant) on
  PowerShell 7.6.4.

- Topic tabs in the customer workbook keep their colours. A per-category tab whose membership
  changed was rebuilt without the assessment and tier colours the main user sheet carries;
  both columns are now coloured there too, from the same rule. Colour only: no figure, tier
  value or assessment text changes.

- The customer workbook now colours the Assessment Tier column: tier 1 removal, tier 2
  right-sizing, tier 3 compliance, with no tier colour on rows that have no finding. The three shades
  differ in lightness as well as colour, so they survive printing and the common forms of
  colour blindness. Colour only: no figure, tier value or assessment text changes.

- A legacy-service card that books nothing no longer offers its figure as savings. When
  a separate Exchange right-sizing assessment keeps the Exchange Online Archiving add-on
  beside its Plan 1 target, the legacy-protocol card books nothing, and its Plan 1
  wording now states the difference as a comparison rather than "Potential savings".
  Wording only: no figure, tier or confidence changes. Gated on 8,105 tests across 50
  files (0 failed, 2 skipped -- the opt-in Word refresh path (`LOA_TEST_WORD=1`) and the
  symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- A legacy-protocol mailbox no longer counts a license twice. When another assessment on
  the same account already puts a license forward -- for example an Exchange Online Archiving
  add-on that the account's Exchange Online Plan 2 already covers -- the legacy-protocol
  assessment now counts only the rest of the account's licensing and names the license it
  left out. Before, both assessments counted that license, so the account's total could
  overstate what it can save by that license's price while still reading below its cost.
  The finding is still issued for the same accounts, and no other assessment changes.

- Archive storage warnings are coloured in the customer workbook. Rows whose assessment
  category is Archive Storage Warning now take the same cell colour as the mailbox and
  OneDrive storage warnings, instead of the uncoloured default. Colour only: no figure,
  tier or assessment text changes.

- Storage warnings share one colour in the dashboard's license-waste chart. Archive and
  OneDrive storage warnings, and the general storage-warning category, were drawn in the
  neutral default colour there while the mailbox storage warning had its own. All four now
  use the same colour. Colour only: no figure, tier or assessment text changes.

- **Verified at release scale.** The full suite passed 8,129 tests with zero failures and two
  skips, both environment-dependent. The tracked 43,260-seat sweep against v0.9.226 passed with
  zero scenario errors on either side and no row booking more than its license cost: 650 accounts
  book less, none book more, 38,004.24 EUR in total. Every reduction was checked against the price
  list rather than taken from the summary. Each one is the list price of one or more licenses that
  another finding on the same account had already put forward, which the legacy-protocol
  assessment no longer counts a second time -- 16 distinct amounts in all, from 20.76 for a
  Defender for Office plan up to 800.16 on accounts where several licenses were involved. The
  other 140 changed findings moved only their wording.

### v0.9.226 -- Measured archive sizes now drive the Exchange, guest and archive add-on assessments

- The run log now covers the whole run. It previously stopped writing once the
  remediation plan started. From then on, a remediation step that succeeded left no
  record anywhere, and one that failed showed only a short on-screen warning without the
  error detail the log normally keeps. The final run summary and, on a run that lowered
  the report privacy setting, the reminder to restore it appeared on screen only. All of
  it now reaches the log. No report, figure or assessment changes.

- A sign-in candidate that cannot be looked up no longer stops the audit. An account whose
  user principal name arrives absent or blank is skipped before any request is built, and
  the run reports how many were skipped instead of ending without reports. Accounts that
  are skipped keep the same hedged wording they already had. Every other candidate is
  still profiled exactly as before, and no assessment figure changes.

- Archive collection now shows bounded progress in the console and log. Frontline archive
  sizes use readable precision without rounding stored measurements or capacity checks;
  F3 replacement advice correctly states its 2 GB primary mailbox. Text-summary subtotal
  percentages use the displayed annual spend once, matching the executive summary. If the
  console, log, status bar, or final progress summary cannot be written, archive measurements
  continue and the completed evidence remains available to the assessment.

- Exchange Online's finite `Unlimited<ByteQuantifiedSize>` mailbox-statistics values are
  accepted in both native and remoting-deserialized form. The embedded byte count remains
  authoritative; unlimited, malformed, and unrecognized object shapes stay unmeasured.
- Guest mailbox replacement assessments use a retained archive-size reading even when the
  wider archive stage is incomplete. Measured archives below 50 GB can use native Plan 1
  archive capacity; exactly 50 GB, larger or unmeasured active archives, holds, and
  auto-expansion compare Plan 2 with Plan 1 plus Exchange Online Archiving. Only enabled
  licenses proven to remain reduce the replacement purchase, and a missing price never reads
  as a free target.
- Whole-license guest removal warnings show the measured archive size when available and
  say that it was unmeasured otherwise.
- Exchange Online Plan 2 right-sizing and legacy-protocol assessments now use measured
  archive capacity. Native Plan 1 savings require a measured archive strictly below 50 GB,
  unless an enabled Exchange Online Archiving add-on is proven to survive the exact Plan 2
  swap. At exactly 50 GB or above, legacy-service advice uses its existing Plan 2 route.
  When an active archive is unmeasured and neither native Plan 1 fit nor a surviving expanded
  archive provider is verified, the affected assessment keeps the current licensing at Review
  confidence and books no saving. The separate 45 GB primary-mailbox gate, hold and
  auto-expansion routes remain unchanged.
- Archive-capacity messages close to the strict 50 GB gate now say whether the measured
  archive is below or above it, so rounded display values cannot contradict the assessment.
  A tiny positive reading remains distinct from a measured zero; the CSV retains the exact
  MB value for review. The mailbox figures on the same cards follow the same rule, so a
  size that rounds up to the 45 GB or 50 GB limit is no longer printed as that limit. These
  figures use a period as the decimal separator on every host, matching the Frontline cards.
- Frontline and Exchange Kiosk assessments preserve archive capacity when a trusted archive
  reading is present, including a measured 0 MB archive. Native 50 GB archive capacity is
  used only below 50 GB; larger, auto-expanding, cross-premises, or unmeasured archives require
  a proven retained or fully priced Exchange Online Archiving component. Missing required
  prices produce a zero-savings Review that names every missing component. Positive E1 or
  Business Basic archive rescues also disclose when Office remains activated on multiple
  Windows/Mac devices for review before changing licences. A
  completed archive-absence result labels the bare Kiosk target as excluding the Archiving
  add-on.
- **An empty archive can make its Archiving add-on removable.** A measured 0 MB archive
  supports reclaiming the modern Archiving add-on only when an enabled native archive
  entitlement remains after earlier recommendations. A completed, explicit absence can still
  support the separate unused-add-on reclaim. Missing or malformed readings cannot establish an
  empty archive or prove absence. When another recommendation replaces E1 with Business Basic,
  the archive assessment withholds an additional add-on saving until it can verify a retained
  provider.
- **Archive add-on branch verification before integration.** PowerShell 7.6.4 discovered 7,912 tests across 42 files:
  7,911 passed, 0 failed, 1 skipped, and 0 containers failed in `00:05:45.871`.
  The only skip is the opt-in Word refresh path (`LOA_TEST_WORD=1`); all nine frozen
  non-document files retained their hashes during the run. The reproducibility environment
  used Node 24.14.0 with `docx` 9.6.1. That branch's full 40,320-seat differential sweep completed
  with no scenario errors or new co-fired claim pairs: 382 seats differed, with 6 higher
  by EUR 187.20, 288 lower by EUR 8,909.52, and 88 zero-value cards removed, for a net
  decrease of EUR 8,722.32.
- **Measured archive capacity now produces an informational storage warning near the native
  50 GB limit or the initial 100 GB expanded-archive reference.** It does not book savings
  or imply a configured quota. When an ordinary assessment applies, that assessment
  continues to own the row's primary category and any savings.
- **The per-user CSV now includes `Archive Size (MB)` after `Guest Invitation`.** The
  field is always present. A measured zero is written as numeric `0`; an unread size is
  blank and the row carries `ArchiveSize` in `Missing Data Sources`. A verified absence of
  an archive remains blank without that marker.
- **Archive sizes are collected in a bounded, serial Exchange Online stage.** The stage
  first checks the organization auto-expansion setting, then publishes and retains a
  measurement only when the tenant and the individual mailbox both report that
  auto-expansion is disabled. Organization-wide true, unknown, or failed preflight results
  make every selected archive unmeasured and issue no statistics requests. With organization
  false, any archive whose mailbox-level state is unknown also skips its unpublishable
  request. The failure breaker counts only mailbox readings actually attempted. Readings already
  obtained are retained if a later mailbox call fails and leaves the stage incomplete; only
  unread sizes remain blank. A proven per-user absence remains proven when the size stage is
  skipped, capped, interrupted, or unable to read the organization setting.
- **The stage can be controlled with `-SkipArchiveSize` and `-MaxArchiveMailboxes`.**
  The switch is off by default. The default population cap is 2,000 and is validated as
  a positive integer; when the selected population exceeds it, the whole stage is skipped
  before mailbox statistics calls. The serial calls show progress and have a bounded
  operational cost.
- **The collection stage itself only records evidence.** The guest and Exchange consumers
  described above decide how that evidence changes advice.
- **The collection stage itself does not change licensing decisions or prices.** The measured
  archive-capacity warning described above uses the retained reading separately, remains
  informational, and leaves another applicable assessment as the primary savings owner.
- **Removal and retention cards now name trusted archive measurements.** Disabled,
  never-signed-in, and dormant account cards show an archive separately from primary mailbox
  and OneDrive content. A measured zero remains an empty provisioned archive, while an active
  archive whose size was not read is called out as unmeasured. These are advisory disclosures;
  the card's license, retention, confidence, tier, and savings decision are unchanged.
- **Collection does not change scenario decisions or figures.** It does not change quoted card
  figures, savings, dashboards, or remediation packages. The collection reuses the existing
  Exchange Online app-only connection; no role-assignment or consent code changes. Archive
  sizes remain unavailable if that connection cannot read `Get-OrganizationConfig`. A
  connected-session role lookup confirms that `Get-OrganizationConfig` is present in
  **View-Only Configuration** (alongside `Organization Configuration`, `Mail Recipients`,
  `O365SupportViewConfig`, and `Mail Tips`). This confirms the role mapping only; a
  successful app-only call and the two-shape statistics smoke test remain deferred.
- **Branch verification before integration.** The archive Exchange-capacity branch ran
  7,891 tests across 41 files (7,890 passed, 0 failed, 1 skipped) in `00:06:30.0375749`;
  the archive storage-warning branch ran
  7,891 tests across 41 files (7,890 passed, 0 failed, 1 skipped) in `00:04:32.542`;
  the guest archive replacement branch ran
  7,872 tests across 40 files (7,871 passed, 0 failed, 1 skipped) in `00:04:23.97`;
  the archive data-at-risk branch ran 7,881 tests across 37 files (7,880 passed, 0 failed,
  1 skipped) in `00:06:09.4011828`. All four runs used PowerShell 7.6.4 and reported 0 container
  failures.
  The only skip is the opt-in Word refresh path (`LOA_TEST_WORD=1`); the frozen changed-file
  hash check found no changes during the run. The reproducibility environment
  used Node 24.14.0 with `docx` 9.6.1. The archive Exchange-capacity branch's full
  38,728-seat differential sweep completed
  with no scenario errors, higher rows, or new co-fired claim pairs; all 2,124 changed seats
  and the downstream archive, shelfware, and bundle movements were reconciled.
- **The check catalogue now lists the archive storage warning.** Two rows join Operational
  Review: an archive near the capacity of the licenses it would keep, and an archive whose
  supplying license another assessment would change. The catalogue now counts 167 checks.
- **Verified at release scale.** The full suite passed 8,084 tests with zero failures and two
  skips, both environment-dependent. The tracked 43,260-seat sweep against v0.9.225 passed
  with zero scenario errors and no row booking more than its license cost: 3,788 seats book
  less and 1,554 book more. On 28 guest mailboxes that hold Exchange Online Plan 2 with an
  Exchange Online Archiving add-on and a hold or auto-expanding archive, a duplicate-add-on
  finding and a guest replacement finding now appear together; together they book exactly
  the most those mailboxes can save.

### v0.9.225 -- Incomplete Exchange pricing stays reviewable instead of inventing savings

- **Exchange downgrade paths now guard incomplete and uneconomic prices.** Plan 2 to Plan 1
  right-sizing produces a zero-savings Review when either price is missing, and no proposal when
  both prices are known but the target is equal to or more expensive than the held license. The
  Exchange Kiosk assessment likewise names a missing held or target price in a zero-savings Review
  and suppresses known non-positive savings. A known-zero Plan 1 source produces no Kiosk proposal
  even when its target price is absent. No affected card prints a fabricated free price or negative
  saving. When the legacy-protocol assessment cannot price Plan 1, it still retains an independently
  eligible Kiosk alternative and its own price-availability disclosure.
- **Bundle opportunities now honor only positive legacy-service claims.** When the Kiosk target
  price is absent, the zero-savings Exchange Kiosk assessment releases a valid Business Standard
  bundle assessment. A positive legacy-protocol assessment makes the Business Standard bundle
  assessment defer its claim; a zero-savings legacy-protocol assessment leaves that bundle
  assessment available, and nonlegacy bundle opportunities remain eligible.
- **Verified at release scale.** The full suite passed 7,777 tests with zero failures and one skip.
  The tracked 33,128-seat stock-price sweep passed with zero scenario errors: the legacy-protocol
  assessment appeared on 2,280 seats, and all 10 changed seats moved lower, reducing the modeled
  total by EUR 277.20 per year; no seat moved higher.
### v0.9.224 -- Three price and coverage corrections: a missing price is no longer free, an active archive no longer books a removal, and two equivalent security add-ons no longer remove each other

- **A license whose price is absent from the price list is no longer treated as free.** The
  price lookup returns zero both for a license that costs nothing and for one whose row was
  never filled in, and a downgrade assessment read that zero as a free destination:
  moving Microsoft Entra ID P2 down to P1 booked the whole P2 price as a saving when the P1
  row was missing. That false claim then stood in the way of the alternative the account
  actually qualified for -- consolidating into Entra Suite -- because the licence had already
  been counted as dealt with. A destination whose price cannot be established now reports zero, says which
  price is missing, and leaves the alternative visible. A price authored as 0.00 remains a
  known price and is unaffected.
- **A mailbox with an active archive no longer books a removal saving, and the report says
  what would be saved after the archive is dealt with.** A standalone Exchange license with no
  email activity is assessed for removal, but where the mailbox carries an active archive the
  card already told the reader to keep the license -- while still booking the full removal as
  a saving. A mailbox kept on-premises whose archive is hosted in the cloud was not
  considered at all, and is now covered by the same rule. That figure is now zero, and the
  removal appears as a conditional amount instead:
  after the archive is migrated, and if the license is then confirmed to be no longer
  required, what its removal would be worth. The amount is stated, not counted, so it is
  visible as a future opportunity without inflating the current total. Mailboxes with no
  archive are unaffected.
- **Two licenses that provide the same protection no longer justify removing each other.**
  Where an account held two licences whose contents are identical -- two security
  add-ons, or two editions of the same suite -- the duplicate check flagged both as redundant -- each one's presence used as the reason the other could
  go -- so the report recommended removing the only two licenses that supplied the
  capability. A license that has justified another's removal is now kept, and the account is
  left with one of the pair. Where the two differ in price, the cheaper is retained and the
  dearer is the one put forward, so the saving reflects the more expensive license actually
  being released.
- **Test coverage**: gated on 7,734 tests across 36 Pester containers, up from 7,697 across
  34, with two new containers covering the duplicate-provider orders and the archive branch.

### v0.9.223 -- A shared-mailbox downgrade prices the protection the switch removes

- **Where the report proposes moving a shared mailbox off a premium suite onto Exchange
  Online Plan 2, the saving now carries the cost of the protection that switch takes away.**
  Exchange Online Plan 2 includes neither Defender for Office 365 nor Microsoft Entra ID P1,
  while Microsoft 365 E3/E5 and Business Premium include both and Office 365 E3 includes
  Defender for Office 365. On an account that actually depends on either -- a mailbox inside
  the scope of a Defender for Office 365 policy, or an account inside the scope of a
  Conditional Access policy -- the figure now nets the replacement add-on out, so it is the
  saving that survives keeping the protection rather than a gross difference between two
  license prices.
- **The accounts this affects are the ones the report already says to keep a license on.**
  A shared mailbox under 50 GB with no active archive is assessed as a license that can be
  removed or swapped, and that assessment has always priced its own Defender replacement.
  The ones reaching this downgrade are the mailboxes over 50 GB, or with an active in-place
  archive, where the license has to stay: those cards priced the whole difference to Plan 2
  and said nothing about the protection the move would drop.
- **The card names what the switch removes and what replacing it costs, in one sentence,
  immediately before the figure.** Nothing else on the card changes, and it does not restate
  what the mailbox's own assessment on the same row already says.
- **Where nothing is owed, nothing changes.** The replacement is priced only where the
  account is genuinely in scope, the license being handed back actually provides the
  capability (a service plan switched off for the account provides nothing), and no license
  staying on the account still provides it afterwards. Each of the two is decided on its own,
  so an Office 365 E3 mailbox in both scopes is netted for Defender for Office 365 alone.
- **A check that did not run is netted as a stated precaution, not read as "no
  dependency".** When the Defender policy scan or the Conditional Access collection did not
  complete, every account in the tenant reads as out of scope, which is indistinguishable
  from a confirmed clear. The replacement is netted anyway, the card says it is a precaution
  rather than confirmed scope, and the assessment's confidence drops to Review. A check that
  completed and found nothing still books the full saving at full confidence.
- **Measured across 25,872 synthetic seats before release**: 328 seats move, every one of
  them downward, by EUR 15,424.32 in total. No other assessment on any seat changes -- no
  card appears or disappears, no tier or category moves, and no account's total exceeds what
  its licenses cost.
- **Test coverage**: gated on 7697 tests across 34 Pester containers, measured against the
  7666 passing on the previous release.

### v0.9.222 -- The guest license assessment prices the mailbox plan the mailbox actually needs

- **Where removing a guest's licenses would leave a mailbox behind, the report now prices the
  Exchange Online plan that fits that mailbox.** It priced Plan 1 whatever the mailbox looked
  like. It now prices Exchange Online Kiosk where the license handed back only ever provided a
  Kiosk-tier mailbox (Microsoft 365 F3, Office 365 F3, a standalone Kiosk plan) and the mailbox
  holds under 1.8 GB with no archive; Exchange Online Plan 2 where the mailbox is on litigation
  hold, has an auto-expanding archive, holds 45 GB or more, or where its size could not be
  collected on the run; and Plan 1 otherwise. The card names the plan and, whenever it is not
  Plan 1, the mailbox fact that chose it. The choices are the ones the report's other
  right-sizing assessments already make for the same mailbox, so a guest mailbox and a member
  mailbox with the same facts are now quoted the same plan.
- **A guest invited from another organisation is quoted no replacement mailbox plan where that
  mailbox is idle and unheld.** Microsoft's own guidance is explicit that such an account is
  never signed in to Exchange Online in the host tenant, even when it holds a license, so the
  mailbox that license provisions cannot be used by the guest. Where this run measured that
  mailbox and found no mail activity, no forwarding, no legal hold, no archive and a size it
  could read, there is nothing to replace and the whole license becomes reclaimable.
- **Everything else about that mailbox keeps the plan quoted, and the card says which fact
  kept it.** Mail is delivered, forwarded and read by delegates without the guest ever
  signing in, so an invitation alone is not evidence that a mailbox is idle: measured mail
  activity, a forwarding address, a legal hold, an archive mailbox, a size this run could
  not establish, a run that could not measure the account at all, and a run that could not
  verify the account's hold and archive state each keep the plan.
  Two of those deserve naming. The unmeasured case is read PER ACCOUNT rather than per
  tenant: a shared, room, equipment or scheduling mailbox never appears in the
  mailbox-activity report even when the report itself was collected, and reading only
  whether the report arrived treated every such account as idle on no evidence. And a
  mailbox under legal hold is idle by nature, which is why the hold keeps the plan too --
  and with it the sentence naming the hold, which the report would otherwise have dropped
  from the card entirely. The Conditional Access and Defender replacement legs are
  untouched throughout, because those follow the account's sign-in and mail-flow scope
  rather than the mailbox. A guest whose credentials live in this tenant, or a member
  converted to a guest, keeps the mailbox plan and the choice above.
- **An archive is content this audit cannot size, and a whole-license removal now says so.**
  The data warning on those cards lists the mailbox and OneDrive figures the usage reports
  return; no report returns an archive size, so an account with a nearly empty primary
  mailbox and a full archive carried no warning at all. It now carries one sentence naming
  the archive.
- **The per-user CSV gains one column, "Guest Invitation"**, reading `B2B invited` or `Internal`
  for a guest and blank for a member, so the distinction above is visible per account. The
  audit reads it from two directory properties it now collects (`creationType` and
  `externalUserState`); no new permission is required, and an account whose properties the
  directory did not return reads as internal, which keeps the more cautious replacement. The
  two dashboards are unchanged in this release.
- **A mailbox plan is never read off a license the audit cannot place on the Exchange ladder.**
  The plan above is chosen from the tier of the licenses being handed back, and a license
  whose Exchange plan the audit cannot establish -- an archive add-on held on its own is the
  real case -- used to be skipped in that reading rather than counted. Skipping it could read
  a partly understood set of licenses as wholly Kiosk-tier and quote the cheapest plan of
  all. Such a license now blocks the Kiosk answer outright, and where it is the only thing
  handed back the dearest plan is quoted instead, with the card saying what could not be
  established. Government, faculty, alumni and student editions of Exchange Online Plan 1
  and Plan 2 are placed from the plan named in the product itself, so a GCC tenant is no
  longer told the plan could not be established for a license that states it; the editions
  whose plan the catalogue genuinely does not state keep the cautious answer, and so does
  any future spelling this audit has never seen -- the product name is the evidence, so a
  license absent from the catalogue is not placed by the shape of its name. A size the
  report returns as a negative number, or one it returns unreadably, is quoted the dearest
  plan as well -- and the card distinguishes a figure that was collected and cannot be used
  from one that was never collected at all.
- **What moved, measured across 25,480 synthetic seats**: 1,178 seats book more (+41,643.36)
  and 2,542 book less (-98,566.56). By cause, and this list is complete -- each figure is
  the NET of that class, so the seat counts sum to 3,720 and the amounts to -56,923.20:
  818 seats are invited guests with an idle mailbox whose plan is no longer deducted (all
  818 book more, +34,057.92); 842 are invited guests whose mailbox is NOT idle and which
  therefore keep the plan (798 book less and 44 more, -29,347.20 net); 1,616 are a mailbox
  on hold, over 45 GB, with an auto-expanding archive or of unmeasured size, now replaced
  at 82.80 instead of 42.00 (all book less, -62,872.32); 316 are Kiosk-tier mailboxes
  replaced at 20.76 instead of 42.00 (all book more, +6,580.80); 120 are an account whose
  only mailbox-granting license is one the audit cannot place (all book less, -4,896.00);
  and 8 are the known limit below (-446.40). No row books more than its account costs, and
  356 guest figures fall to nothing at all, because the plan they now deduct is the same
  plan the other assessment on the same seat already deducted -- the 40.80 that used to
  appear beside a shared-mailbox downgrade on an oversized or hold-bound guest shared
  mailbox is gone, and the three exceptions the double-claim guard held open for it are
  retired and pinned out.
- **Test coverage**: gated on 7,666 passing tests, 0 failures and 1 skipped (the opt-in Word
  path) across 34 Pester containers (86 added, measured against the 7,580 on v0.9.221). The
  new tests walk the plan-choice table cell by cell with its boundaries (1,842 against 1,843
  MB; 46,079 against 46,080 MB; the wording change at 50 GB; a size absent with and without
  the collection failure that explains it; a negative size; a license the ladder scan cannot
  place, alone and beside a Kiosk-tier one; each government, faculty, alumni and student
  edition), run the seat grid's own guest shapes through the full set of assessments and
  check each figure against the price list, put every new card sentence through the
  dashboards' own sentence splitter, and pin the invited-guest card against an internal
  guest on the identical license stack in every state -- idle, reading, forwarding, held,
  archived, of an unmeasured size, and absent from the activity report. Thirty-five
  deliberate breakages of the new rules were each caught by a named test.

### v0.9.221 -- The Entra Suite consolidation stands down beside a duplicate-license reclaim of the same Entra ID P2

- **One standalone Entra ID P2 license is no longer both reclaimed and consolidated.** On an
  account holding a suite that already includes Entra ID P2 -- Microsoft 365 E5, Enterprise
  Mobility + Security E5, the Defender Suite or the F5 Security add-on -- beside a separately
  assigned Entra ID P2 and Entra ID Governance, two assessments were acting on the same P2: the
  duplicate-license reclaim took it, and the Entra Suite consolidation still counted it as spend
  and offered to fold it, with Governance, into the Entra Suite. Once the redundant P2 is gone
  the account's remaining Entra spend is Governance alone, which costs less than the Entra Suite
  would, so there is nothing left to consolidate. The consolidation now stands down wherever the
  duplicate-license reclaim already takes that P2; the Governance license itself is unaffected,
  because the suite's own Entra ID P2 continues to satisfy its prerequisite. The consolidation
  is unchanged on an account whose only Entra ID P2 is the standalone one, and unchanged beside
  a reclaim of some other duplicate license.
- **The duplicate-license card says so.** With the consolidation gone, that card is the only
  one on such an account that mentions Governance at all, and a reader who knows Governance
  needs an Entra ID P1 or P2 base might hesitate to remove the P2. The card now states, in one
  sentence ahead of its cost line, that the Governance license keeps its prerequisite through
  the Entra ID P2 the suite already bundles, so removing the standalone P2 does not affect it.
  The sentence appears only where the P2 is the license being reclaimed and a Governance license
  is held that the same card does not also list as redundant.
- **Measured:** the shipped 19,200-seat synthetic grid held no account of this shape -- its only
  Governance account sits on Microsoft 365 E3, where a different assessment already handles the
  P2 -- so the class was invisible to the sweep until the grid was extended by 400 seats holding
  the two suites named above beside a standalone P2 and Governance. On those, 46 accounts now
  report less, 2,671.68 in total (58.08 each: 18 Microsoft 365 E5 accounts at 1,045.44 and 28
  Enterprise Mobility + Security E5 accounts at 1,626.24), none reports more, no other assessment
  moves, and no account's figure exceeds what its licenses cost before or after.
- **Test coverage**: gated on 7,580 passing tests, 0 failures and 1 skipped (the opt-in Word
  path) across 34 Pester containers (34 added, measured against the 7,546 on v0.9.220). The new
  tests run the reclaim and the consolidation together on every priced P2-bundling suite and both
  Governance spellings, keep the consolidation live beside a reclaim of a different license and
  beside a non-claim note, keep the Intune Suite overlap and the P2-downgrade route unchanged,
  reproduce the two arm-table rows through the full assessment set, and render the new card
  sentence through the dashboards' own sentence splitter with its cost badge still trailing.

### v0.9.220 -- The seat sweep tells a change from a line ending

- **The differential seat sweep no longer reports a file as changed when only its line endings
  differ.** The sweep attributes every moved figure to the files whose content changed between
  the two copies of the audit it compares, and it softens one of its failure conditions -- an
  assessment that moved although its check was not touched -- to an advisory when a shared
  module or catalogue file changed. It identified a file by a digest of its raw bytes, so a copy
  of the audit written by an editor, a script or an archive tool that uses Unix line endings,
  beside a checkout that uses Windows ones, read as "every module modified": a noisy report, and
  a weaker gate, since the advisory could then cover a real out-of-scope move. The digest now
  folds Windows line endings to Unix ones before hashing; everything else in a file -- a
  byte-order mark, a lone carriage return, a non-ASCII byte -- still counts as content, and the
  digest of a file that already uses Unix endings is unchanged. Sweeps that export their baseline
  from version control were never affected; sweeps against a hand-made copy were.
- **No assessment output moves**: no savings figure, tier, confidence or card text changes.
  Everything in this release is tooling and tests.
- **Test coverage**: gated on 7,546 passing tests, 0 failures and 1 skipped (the opt-in Word
  path) across 34 Pester containers (11 added, measured against the 7,535 on v0.9.219). The
  new tests digest the same text with both line endings and require one hash, keep a
  byte-order mark, a lone carriage return and a non-ASCII byte as content, and sweep a copy of
  the release rewritten with Unix line endings against the checkout, requiring zero touched
  files and a PASS.

### v0.9.219 -- Add-on assessments stand down beside a shared-mailbox downgrade that already prices the add-on

- **Three assessments no longer book a saving that a shared-mailbox downgrade has already put
  forward.** On an active shared mailbox whose license cannot simply be removed -- over the
  50 GB an unlicensed mailbox is allowed, or with an archive in use -- the report offers a
  switch to Exchange Online Plan 2, and that figure is the whole account's licensing less the
  Plan 2 it would keep. The redundant Defender add-on assessment, the Entra ID P2 downgrade and
  the Intune Suite / Entra Suite overlap each priced one of the licenses already inside that
  figure as a separate saving, so one seat was reported twice. They now stand down on such an
  account, and only there: the standalone add-on reclaim on a regular user account whose
  matching service plan is switched off is a different finding on a different population, and
  it is unchanged. Where the downgrade itself books nothing -- Exchange Online Plan 2 carries no
  price in the list in use, or the account's licensing is no dearer than Plan 2 -- it has
  claimed nothing and all three remain on offer.
- **The downgrade itself no longer quotes a figure when the suite it would replace carries no
  price.** A handful of real license spellings -- Microsoft 365 E5 with Calling Minutes, the
  education A3 and A5 family -- are not in the price list this report costs from. On such an
  account the downgrade's figure was the co-held add-ons alone less Exchange Online Plan 2,
  which can be SMALLER than what one of those add-ons is worth on its own, and it still counted
  as having priced them: 26.88 put forward for the account while a redundant Entra ID P2 on the
  same account was worth 109.68 to reclaim. A missing price is not a price of zero, so the
  downgrade now states that the saving cannot be quantified from the current price list and asks
  for the cost to be checked, books nothing, and leaves the other assessments' own figures
  standing. Where a priced suite sits beside an unpriced one it books the priced part -- a lower
  bound on the real figure -- and says which license the figure leaves out. Where the only suite
  on such an account is unpriced and its add-on is one no other assessment covers, the account
  now shows no figure at all: the previous release's figure there was derived from the missing
  price.
- **A Teams Phone license is no longer both reclaimed and downgraded.** On a shared mailbox kept
  licensed for a legal hold that holds a standalone Teams Phone license beside a suite already
  including one, two assessments were both acting on that same license: the duplicate-license
  reclaim took it, and the Teams Phone right-sizing moved it to the cheaper shared-device plan.
  Both have been shown there for some time -- neither account's total ever exceeded what its
  licenses cost, so the duplicate claim on one license never tripped the check that watches for
  it, which is how the pair went unnoticed -- and this release's other change would have widened
  where it could happen. The right-sizing now stands down wherever the reclaim already takes the
  license, so the right-sizing's 74.40 is no longer put forward there; the account's total falls
  by that amount wherever nothing else was already holding it at what the licenses cost.
- **Measured across 19,200 synthetic seats:** 96 accounts now report less, 5,309.76 in total,
  and 6 report more, 415.20 in total. No account's figure exceeds what its licenses cost --
  before or after -- and the per-assessment breakdown over-runs an account on 1,174 seats
  instead of 1,232. The 6 that report more are accounts where the unused-calling-plan reclaim
  surfaces once the downgrade stops claiming the seat, and each lands exactly on what the
  account's licenses cost, never above. On the 24 accounts whose figures change because their
  suite is unpriced the money does not simply fall, it moves: the reclaim those accounts already
  carried is now put forward by the duplicate-coverage assessment instead -- at the same amount
  where it is an add-on, and split between that reclaim and the calling-plan one where the
  license is a Teams Phone -- and each guest account's own remaining share is re-derived from
  what is left unclaimed, falling to nothing where another assessment now claims all of it and
  rising where what remains is worth more, in which case the account's total does not change at
  all. On accounts whose suite IS priced, the three assessments named above moved, and so did
  the Teams Phone right-sizing on hold-bound shared mailboxes holding a standalone Teams Phone
  license; nothing else moved anywhere.
- **The measurement grid itself now reaches these classes.** The differential sweep that gates
  every change to a figure crosses a fixed set of synthetic accounts, and none of them held a
  regular-user shared mailbox too big to unlicense beside one of these add-ons, nor an account
  whose only suite is unpriced -- so any of these changes could have passed the gate without the
  gate having anything to say. It gains the member oversized shared-mailbox shapes, six license
  stacks that pair each add-on with the suite that covers it, two unpriced-suite stacks, a
  hold-bound member shared mailbox, the priced twin of the Teams Phone pair and a stack holding
  a priced suite beside an unpriced one, taking it to 19,200 accounts, and this release's
  figures are measured on it.
- **A disclosed consequence.** On one of these retained shared mailboxes that also has the
  add-on's matching service plan switched off somewhere on the account, the review asking which
  copy of the capability is the active one is no longer shown. The downgrade replaces the whole
  stack with Exchange Online Plan 2, so which copy is live stops being a question the reader
  has to settle before acting. Two further reviews go the same way and for the same reason: on
  a retained shared mailbox holding the Intune Suite, or Entra ID P2 with Entra ID Governance,
  beside Microsoft 365 E3, the reviews asking whether the add-on's remaining unique
  capabilities are in use are no longer shown either.
- **Test coverage**: gated on 7,535 passing tests, 0 failures and 1 skipped (the opt-in Word
  path) across 34 Pester containers (16 added, measured against the 7,519 on v0.9.218).

### v0.9.218 -- A guest license assessment books what the other assessments on the same account have not

- **The guest-account assessment now states the whole-account route and books only the part of
  it no other assessment has already put forward.** It weighs two routes: removing every
  license on the account and buying the replacement the account still needs (a mailbox plan, or
  the Entra ID P1 or Defender for Office 365 P1 a policy in scope requires), or handing back
  only the licenses no other assessment has claimed. It names the better of the two, states
  what the report already shows for that account, and books the difference -- so the two
  figures together come to the route's own total and no euro is counted twice. Where what is
  already put forward is worth as much or more, nothing further is booked and the card says so
  in figures rather than hinting that a cheaper option might exist.
- **Three readings it replaces, each measured.** An account whose licenses were all claimed by
  another assessment used to put forward the account's own cost -- higher than the honest
  figure by exactly the replacement it would force, which the previous release disclosed as a
  known residue; 468 of the 16,168 measured seats now read lower, each by exactly that
  replacement's price. An account WITH a mailbox in the same position used to book nothing at
  all, because the mailbox plan is priced whether or not another assessment has claimed the
  license that supplies it; those accounts now book the route (the largest single move is
  +618.24 on a Microsoft 365 E5 seat). And a partly claimed account used to put forward only
  the leftover license, which understates the route by the claimed one.
- **Measured across 16,168 synthetic seats, on this release and the one before it:** 2,628
  seats book more (+470,442.72), 480 book less (-26,111.52), a net +444,331.20. No row books
  more than its account costs, no whole-account guest figure is anything but the account cost,
  and the per-assessment slices over-run the account on 972 seats instead of 1,440.
- **Where the money appears in the summary.** The executive summary's guest row takes its
  amount from each account's primary assessment, and on a claimed account the primary is the
  earlier one -- so that row does not move; the increase surfaces under Teams Unbundling,
  Duplicate Coverage and Frontline Right-Sizing, and the remediation plan keeps these accounts
  in the earlier assessment's package. Whether the guest row should read its own slice instead
  is a separate question.
- **Accepted consequences, disclosed rather than left to be found.** On 12 measured seats a
  Microsoft 365 F3 guest's separate downgrade to F1 (76.32) is no longer offered beside the
  guest card, which now books 55.44: the row reads 67.08 where 87.96 was available. It is kept
  under the smaller-of-two-alternatives convention, and making that downgrade's stand-down
  size-aware is filed separately. The replacement mailbox plan is still priced as Exchange
  Online Plan 1 whatever the mailbox's size, hold or archive state, so on an oversized or
  hold-bound guest shared mailbox the figure assumes a plan that could not hold it (240
  measured seats, 40.80 each) -- pre-existing, and a size-aware plan choice is filed
  separately. Two assessments that already stand down beside a booked guest review now do so
  on more accounts: an Entra ID P2 downgrade (32.76) on 32 seats, where the row still reads
  195.48 more than before, and a bundle-consolidation card that books nothing on 8. And on a
  guest shared mailbox holding a standalone Defender add-on beside Microsoft 365 E5 three
  overlapping slices now sum past the account's cost (the row itself is capped at it); the
  overlap between the shared-mailbox downgrade and the Defender card predates this change and
  is filed separately.
- **The card names both routes, in figures.** Where removing everything wins, it states that
  route's total, what the report already shows for the account and the remainder it books.
  Where handing back only the unclaimed licenses wins, it states THAT route's total beside the
  other one, so the comparison is between two totals rather than between a total and a
  remainder.
- **The data warning follows the route.** Removing every license leaves nothing that could host
  the account's files, so there the OneDrive purge warning is raised whenever the account holds
  OneDrive content. Where the route instead keeps a license another assessment has already put
  forward, that license may still host the files -- and there the warning is raised only when
  nothing left on the account would. The mailbox half stays withheld either way, because the
  replacement plan keeps the mailbox.
- **Unclaimed accounts are unchanged, and that is a test contract.** Where no other assessment
  has booked anything on the account the two routes are the same route, so every figure and
  every sentence is what it was.
- **Test coverage**: gated on 7,519 passing tests, 0 failures and 1 skipped (the opt-in Word
  path) across 34 Pester containers (15 added, measured against the 7,487 on v0.9.215).

### v0.9.217 -- Plan 2 downgrade assessments disclose the org-wide retention licensing gap

- **The Exchange Online Plan 2 right-sizing assessment now discloses the org-wide
  retention licensing gap.** When the tenant has an enabled Purview retention policy
  covering Exchange, the card notes that Exchange Online Plan 1 is not on Microsoft's
  license list for organization-wide retention policies -- Plan 2 and the Exchange Online
  Archiving add-on are. The disclosure does not change the finding's confidence: the
  evidence for the saving is unchanged, and the audit cannot see which mailboxes a
  policy covers. When retention policies could not be collected, the card says so and
  asks for a manual check rather than staying quiet, because on many tenants that
  collection is not available to the audit at all and silence there would drop the
  disclosure on exactly the runs that need it. **Teams-only or SharePoint-only
  retention never triggers the note, and no savings figure or confidence value changes
  anywhere.**
- **Why this is a licensing disclosure and not a data-loss warning.** Downgrading a
  retention-covered mailbox to Plan 1 keeps the mailbox, its contents and its hold; what it
  does not keep is a license for the retention service the mailbox still benefits from.
  Microsoft's list for organization-wide retention names Exchange Plan 2 and Exchange Online
  Archiving but not Plan 1, so the remedy is to leave the seat on Plan 2 or to plan the
  Archiving add-on alongside Plan 1 -- which is what the card now says. The earlier theory
  that the risk lay in the Recoverable Items quota does not hold: that quota is raised by
  the hold or the retention policy itself, with no license plan in the rule.
- **Retention scoped only to Teams or SharePoint stays silent, deliberately.** Microsoft
  licenses those locations on Plan-1-class seats, so raising the caveat there would accuse
  every tenant whose retention never touches a mailbox. The check reads enabled policies
  whose workload includes Exchange, never the mere existence of a policy.
- The same gap exists on other downgrade routes -- E3 to E1, a suite to a standalone Plan 1,
  a premium suite to Frontline. Those are recorded as follow-ups rather than changed here:
  whether one tenant-wide fact should print the same sentence across five assessments is a
  deliberate choice still to be made.
- **Test coverage**: gated on 7,504 passing Pester tests (14 added, measured against the
  7,490 on v0.9.216).

### v0.9.216 -- Frontline archive wording names the Exchange Online Archiving route

- **The Frontline right-sizing cards no longer call Microsoft 365 F3's archive position
  "zero archive rights."** F3 includes no archive natively, and the one card whose only
  blocker is the archive plus compliance add-on cost now names the Exchange Online
  Archiving add-on as an alternative to verify. Wording only; no figure, tier or
  confidence changes anywhere.
- **Test coverage**: gated on 7490 passing tests, 0 failures and 1 skipped (the opt-in
  Word path) across 34 Pester containers, measured against the 7487 on v0.9.215. The
  three new tests: one confirms the netting-negated card names the add-on route together
  with its price, one confirms the same card with the add-on unpriced names the route
  with no price attached, and one confirms the storage-blocked card never names the
  add-on route.

### v0.9.215 -- No personal identifiers in tracked comments

Chore: run-analysis comments across two scenario files and the scenario test suite now
describe their reference-run seats neutrally, including two test descriptions and one
fixture value. No behaviour change; test behaviour and assertions are unchanged.

- **Test coverage**: gated on 7487 passing tests, 0 failures and 1 skipped (the opt-in
  Word path) across 34 Pester containers, unchanged from the 7487 on v0.9.214
  (comment-only change).

### v0.9.214 -- Every change to a savings figure is measured across 16,168 synthetic seats before it ships

- **A differential seat sweep is now part of the definition of done for any change that
  decides a euro figure.** A new tool, Invoke-SeatSweep, runs the complete set of 165 checks
  over a grid of 16,168 synthetic seats -- 86 license stacks, 47 account shapes (licensed
  guests with and without a mailbox, with Conditional Access or Defender coverage, with a Mac
  activation, dormant, never signed in, shared-mailbox and room accounts, and non-guest
  controls), both tenant families, with and without telephony data -- on two copies of the
  audit at once: the release being changed and the change itself. It then classifies every
  difference: which rows book more or less and by how much, grouped by account shape and
  license stack; which assessments appeared, disappeared or changed a figure, tier,
  confidence, claimed license or wording, each attributed to the check that produces it; and
  whether that check is one the change touched. Five conditions fail the sweep outright: a
  row booking more than the account's annual cost, a whole-account guest figure that is not
  the annual cost, a full-removal figure newly zeroed without the marker that keeps the row
  honest (the report would otherwise read the whole annual cost from it), an assessment that
  moved although its check was not touched and runs before every touched check (so it cannot
  be a downstream effect of the change), and a check that threw on either copy (a comparison
  against a copy that threw is incomplete). A license price that moved shows up as a changed
  annual cost on every seat holding it, even where nothing books. The sweep's exit code
  carries the verdict, so a script chaining it sees a failure. Four more conditions are
  listed for review: an assessment that moved downstream
  of a touched check, which the change must explain; a per-assessment breakdown that adds
  up to more than the row it belongs to; a full-removal figure below the annual cost on a
  check other than the guest review (a retained add-on is legitimate there); and a
  license-removal claim newly booked beside another figure on the same seat, listed in the
  form the repository's same-seat guard uses to name such pairs. The report is produced by the person making the change and attached
  to the change; it is not a reviewer's tool. Every seat in the grid is synthetic.
- **The sweep reproduces the hand-built measurement it replaces.** Run on the two development
  copies that measurement was last taken on, the tool's figures match it seat for seat:
  16,168 of 16,168 seats identical on row savings, tags, breakdown, tier and category, and
  every one of the 40,990 and 38,610 individual assessments on the two sides.
- **Its own tests prove it can see a change.** They sweep the same tree twice and require
  zero differences, add a check to a copy of the release and require the sweep to report
  exactly that addition on every seat, export a baseline straight from version control, and
  keep the tool's list of removal-claim tags in lockstep with the same-seat guard so the two
  can never drift.
- **No assessment output moves**: no savings figure, tier, confidence or card text changes.
  Everything in this release is tooling and tests.
- **Test coverage**: gated on 7487 tests across 34 Pester containers, measured against the
  7411 passing on the previous release. The 76 new tests: forty-five on the comparator's
  classification and its markdown summary, ten on the grid data file, and twenty-one end
  to end across ten real sweeps.

### v0.9.213 -- Bundle consolidation is not offered beside an assessment that replaces the whole stack

- **The bundle-consolidation assessment no longer appears beside an assessment that
  already replaces or removes the whole license stack.** An account licensed a la carte --
  Office 365 E3 plus Enterprise Mobility + Security plus Windows Enterprise -- is offered a
  consolidation into a single Microsoft 365 E3 -- and the same is true in either edition,
  since the E5 version of those three licenses is offered a Microsoft 365 E5 and behaves
  identically. That offer is only meaningful while those three licenses stay on the seat.
  Two other assessments propose replacing the whole
  stack instead: an active shared mailbox inside Defender for Office 365 scope, which is
  offered a standalone Defender add-on in place of its license, and a licensed guest, who is
  offered a cheaper replacement stack. Both keep a license on the account, so neither reads
  as a full removal, and the consolidation figure was being counted on top of theirs -- one
  seat, two different destinations. The report caps a user's savings at what their licenses
  cost, so what the customer saw was the two figures adding up past that cap and being
  clamped to it: the account's whole cost, reading as though every euro on the seat were
  recoverable, when the better of the two routes recovers 96 per cent of it and the other
  92. The per-assessment breakdown printed beside that total showed both figures, so it
  summed to more than the row it belonged to. The consolidation now stands down where
  either of those figures is booked, and the whole-stack route is the one that stays.
  The same holds where the removal is complete -- a shared mailbox that is safe to
  unlicense, or a guest whose whole license goes: the consolidation used to leave a review
  card there pointing at a duplicate-license assessment the seat did not have; it now says
  nothing, because nothing is left to consolidate.
- **The standalone Windows license assessment stands down on the same two assessments, and
  on a shared mailbox being moved to Exchange Online Plan 2.** A Windows Enterprise license
  on an account that activated Office only on Mac or mobile devices is put forward for
  removal on its own. That figure was being counted beside a figure that already covered
  the same license: the shared mailbox offered the Defender add-on, the guest offered a
  cheaper stack, and -- a separate case, and true of the previous release as well -- a
  shared mailbox held over its 50 GB limit or with an active archive, which is offered
  a move to Exchange Online Plan 2 priced against everything on the account. All
  three price the whole account, this Windows license among them. On the a la carte
  stack the two figures summed to more than the licenses cost, the row was clamped
  to the account's full cost, and the breakdown beside it printed the sum. The
  Windows assessment now stands down wherever one of those three has booked a figure,
  and still fires where they keep the license and book nothing. Where the Windows
  license is a virtual-desktop-access edition the assessment booked nothing to begin
  with and only asked for the dependency to be checked; that ask goes too, because
  the license it is about is leaving the account either way.
- **The Exchange-only downgrade stands down on a licensed guest as well, and that overlap
  is older than this release.** A licensed guest who uses nothing but email was being
  offered two destinations for one seat: a cheaper replacement stack, and a standalone
  Exchange Online plan in place of the suite. On the a la carte stack that pairing is new
  here, for the same reason as the Windows one -- the consolidation used to claim the suite
  and the Exchange-only assessment stood down behind it, and with the consolidation now
  standing aside it took its place. **On an account holding a single suite the same pair
  existed BEFORE this release**, because the consolidation never applied there and nothing
  was standing the Exchange-only assessment down at all. On a Microsoft 365 E3 account
  costing 476.04 a year both assessments booked the identical 434.04 -- the suite minus a
  standalone Plan 1 either way -- so the breakdown printed 868.08 against a row clamped to
  476.04, the account's whole cost. The Exchange-only assessment now stands down wherever
  the guest replacement is booked, and the row reads that route's own figure.
- **One consequence reaches accounts where no figure was ever double-counted.** Where the
  guest assessment removes the whole stack outright rather than replacing it, the previous
  release had kept the Exchange-only card and reduced its figure instead -- and on those
  accounts the report total was never wrong, because a full removal already supersedes the
  smaller figures rather than adding to them. The card goes there too, because it was
  advice that contradicted the other assessment on the same account: it proposed keeping a
  cheaper Exchange plan on a seat whose licenses are all being handed back. Nothing a
  customer would have acted on changes value; one card stops appearing.
- **The guest assessment no longer prices a replacement mailbox plan when the licenses it
  would replace are known not to include a mailbox.** A licensed guest is offered a cheaper
  replacement stack, and on an account with a mailbox that stack included a standalone
  Exchange Online Plan 1 -- priced off the bare fact that a mailbox exists, without asking
  whether the licenses being handed back were the ones providing it. Two shapes got that
  wrong. Where another assessment already proposes swapping the account's suite, what the
  guest assessment values is the license left beside it -- a standalone Windows Enterprise
  license -- and the swap keeps the suite's mailbox, so nothing needs replacing. Where the
  account holds only a Windows license, nothing on it provides the mailbox in the first
  place. Both quoted a 42.00 a year replacement against an 83.16 a year license and booked
  41.16, and because the standalone Windows assessment stands down behind any booked guest
  figure, that understated figure was what the row kept. The guest figure now rises to the
  license's full value and the two never sum: where the suite is being swapped the row
  reads 93.48 for the swap plus 83.16 for the license left over, and on the Windows-only
  account it reads 83.16.
- **That correction applies only where the license reference can tell.** The replacement
  plan is dropped for a license the reference data positively describes as carrying no
  mailbox -- the Windows Enterprise editions, the Apps-only subscriptions, Microsoft 365 F1,
  Enterprise Mobility + Security, and any bundle whose contents are listed without an
  Exchange plan. Where the reference names a product but does not list what is inside it,
  the plan is kept and the figure is unchanged, because several such products do include a
  mailbox: Office 365 E2 and E4, the older small-business packs, the Microsoft 365 E3
  unattended license, both standalone Teams licenses, and every government, education and
  reseller-channel spelling of the enterprise suites. A guest holding one of those with a
  mailbox reads exactly as it did before -- an Office 365 E2 account, for instance, still
  shows 159.00 a year less a 42.00 replacement, or 117.00. Keeping the plan where the
  answer is not established is deliberate: dropping it raises the figure, and a figure
  should not rise because a question could not be answered.
- **On the accounts where the plan IS dropped, the assessment now reads as a full removal
  rather than a swap.** It books the license's whole value, and -- like every other
  full-removal assessment in the report -- it records which licenses that figure covers, so
  later assessments of the same account do not count the same euros again. That record is
  read by the later assessments that consult prior claims on the same account; on these
  accounts the record is new, because the assessment used to be a swap and a swap leaves a
  license behind.
- **A replacement is now priced by ONE rule, everywhere: where the licenses being handed
  back are what supplied something the account needs.** This is the substance of the guest
  changes in this release, and it replaces a rule that ran in two directions at once.
  Previously the assessment priced what the account LACKED. So a guest on Office 365 E1 with
  a mailbox and a Conditional Access policy in scope had an Entra ID P1 purchase deducted
  from its saving -- 104.40 less a 42.00 mail plan less a 76.92 Entra ID P1 goes negative, so
  the assessment booked nothing at all -- even though that E1 never provided the Entra ID P1
  and the policy gap exists whether or not the license goes. The licensing compliance
  assessment prices exactly the same 76.92 on the same account, so the purchase was both
  charged to the wrong assessment and counted twice. That account now books 62.40, the
  mailbox replacement alone, and names the compliance assessment as the place the Entra ID
  P1 is costed.
- **And in the other direction: a guest whose own license IS what provides the coverage now
  prices its replacement.** On a Microsoft 365 E3 guest in Conditional Access scope the
  suite provides the Entra ID P1 that policy needs -- and the suite is the thing being
  handed back, so removing it is exactly what creates the purchase. The assessment used to
  put the whole 476.04 forward while stating, on the same card, that a replacement would
  still have to carry Entra ID P1. It now books 399.12 and prices that replacement. Across
  the synthetic sweep 1,336 cards carried that contradiction, 88 of them on accounts where
  the replacement the card named costs MORE than the license being removed -- a Microsoft
  365 F1 at 32.76 against an Entra ID P1 at 76.92 -- and those 88 now book nothing rather
  than a license's full value.
- **A need those licenses never supplied is stated, not deducted.** For Conditional Access
  the card names the licensing compliance assessment, which prices that gap on the same
  account. For Defender it names the requirement itself, because the compliance assessment
  does not raise a Defender gap for guest accounts at all, so pointing at it would send the
  reader to a figure that is not there. A guest on Office 365 E1 plus a Windows license with
  both a Conditional Access and a Defender policy in scope reads 145.56 -- its 187.56 cost
  less the mail plan it really does depend on -- where the previous release deducted all
  three legs and booked 47.88.
- **Where nothing on the seat provides what the account needs, the whole stack is put
  forward for removal and the requirement is stated beside it.** A guest whose entire
  license stack is a Windows Enterprise subscription, with a mailbox that stack does not
  license and a Conditional Access policy in scope, was offered Entra ID P1 as a replacement
  for an operating-system license: 6.24 a year booked against an 83.16 license, and because
  it was a booked figure it displaced the 83.16 Windows removal behind it. It now reads
  83.16, its own cost. An Office 365 E4 account at 276.00 in Conditional Access scope reads
  276.00 for the same reason, where the previous release booked 199.08. Neither product
  provides Entra ID P1, so neither purchase belongs to this assessment.
- **The one place the previous figure survives is an account whose licenses another
  assessment has ALREADY claimed in full, and it is disclosed rather than tidied away.**
  Where a swap or downgrade assessment has claimed every priced license on the seat, there
  is nothing left for this assessment to value against -- the licenses are priced at their
  own full cost by the assessment that claimed them -- so removing the account's licenses
  outright is still a separate, larger finding but cannot be netted. It is therefore put
  forward at the account's own cost, without the replacement deducted -- unless that replacement would cost as much as the
  license or more, where nothing is put forward and the card names the price gap instead (a
  Microsoft 365 F1 guest in Conditional Access scope, 32.76 a year against an Entra ID P1 at
  76.92, read 32.76 at full cost before this correction). Just under that threshold the
  figure put forward is still the account's cost, above the honest figure by the replacement's
  price; that residue is named in the code and is the subject of a filed follow-up. An Office 365 E3
  guest in Conditional Access scope whose suite is being swapped for its no-Teams edition
  reads 330.96, and a Microsoft 365 E3 one reads 476.04 -- the previous release booked
  nothing on both. On the Microsoft 365 E3 account the card states plainly that a
  replacement would still have to carry Entra ID P1, which is the honest reading there and
  the only place in the report it now appears.
- **A coverage the license reference does not itemise is no longer read as coverage the
  account does not have.** The check for "does anything on this seat provide what the
  account depends on" read one source: the reference's per-product capability summary. That
  summary answers for every product with a row and reports the same thing for a product it
  has never profiled as for one that genuinely provides nothing. On a guest holding
  Microsoft 365 F1 plus the frontline security and compliance add-on, with no mailbox and a
  Defender for Office 365 policy in scope, the add-on's own contents list Defender for
  Office 365 P1 while the summary has no row for it at all -- so the assessment concluded
  the coverage was not provided, put the whole 212.76 forward for removal, and told the
  reader in as many words that the licenses held on the account do not supply it. The
  question is now answered from the license's own contents as well, and only the plans the
  tenant has actually enabled count, so a service switched off inside a suite is still not
  coverage. That account reads 192.00 -- its cost less the 20.76 replacement. Three
  products in the whole reference are in that position for Defender or Entra ID P1, two of
  them priced; all three are now read correctly. Its sibling, the Defender suite for
  frontline workers, DOES have a summary row and was answered correctly all along -- and
  under the one replacement rule the two now agree in the figure as well as the answer,
  because a coverage the license provides is a coverage its removal has to replace: that
  account reads 84.00, its 104.76 cost less the same 20.76, where the previous release put
  the whole 104.76 forward.
- **The mailbox question is asked only of accounts that have a mailbox.** A guest with no
  mailbox, in Conditional Access scope, holding an Exchange Online Kiosk plan beside a
  Windows Enterprise license was offered Entra ID P1 in place of an operating-system license
  and an unused mail plan: 27.00 booked against a 103.92 stack, and because it was a booked
  figure it displaced the 83.16 Windows removal behind it. Nothing on that account provides
  Entra ID P1 and the account has no mailbox to replace, so nothing is bought in exchange
  and the stack is put forward whole. Those accounts read their own cost -- 103.92, 125.16
  and 165.96 on the three Exchange plans -- above what the report reached before.
- **The same rule applies to the license LEFT on a seat another assessment has partly
  claimed.** On a guest holding Office 365 E3 plus Enterprise Mobility + Security, with a
  Conditional Access policy in scope and the suite claimed by a swap assessment, what this
  assessment hands back is the Enterprise Mobility + Security license -- and that is
  precisely what provides the Entra ID P1 the policy needs, since Office 365 E3 provides
  none. The previous release put the whole account, 462.00, forward for removal and dropped
  the "requires Entra ID P1" note from its own summary because the account does hold one
  today; the row read 462.00. It now prices the replacement against exactly the license being
  handed back and books 54.12, with the row at 147.60 -- the swap's 93.48 plus this
  assessment's 54.12, which covers different licenses and sums exactly. Where the leftover
  license provides nothing -- a Windows Enterprise subscription, for instance -- no
  replacement is priced.
- **A guest shared mailbox whose license another assessment already prices is left to that
  assessment.** The shared-mailbox assessment runs first and owns that seat's license
  question, whether it removes the license outright or swaps it for a standalone Defender
  add-on. A guest shared mailbox produced both cards, and the guest card's whole-account
  figure sat beside a figure for the same action. It now stands down wherever the
  shared-mailbox assessment books a saving. Where that assessment keeps the license and
  books nothing -- an account on hold, one over its 50 GB limit, one with an active archive,
  or one whose whole cost the Defender add-on it is offered would consume -- the guest
  question is still open and the guest assessment still runs. Several other assessments
  already stand down on the same signal for the same reason.
- **Three classes of account now read LESS than the previous release, and each is the
  intended answer rather than a side effect.** First, a guest whose own license provides the
  coverage its policies need: the replacement is now deducted, so a Microsoft 365 E3 in
  Conditional Access scope reads 399.12 instead of 476.04, an Enterprise Mobility + Security
  account 54.12 instead of 89.04, and an identity-protection add-on 27.12 instead of 82.80.
  Second, a guest holding a standalone Exchange plan beside a Windows Enterprise license:
  it genuinely does depend on that Exchange plan for its mailbox, so a replacement mail plan
  is priced and the difference booked -- 61.92 on a Kiosk-plus-Windows account, 123.96 on a
  Plan 2 one -- while the Windows license on its own would have been put forward at 83.16.
  Where the guest figure is the smaller of the two, as on the Kiosk account, that is the one
  the report keeps, because both are real routes off one account; on the Plan 2 account the
  guest figure is the larger and nothing is given up. The same two stacks WITH a Conditional
  Access policy in scope join that class here: they used to book nothing, so the 83.16
  Windows removal stood, and they now book the mail-plan difference instead -- 83.16 down to
  61.92 on the Kiosk account. Third, and the largest of the three: a guest whose stack provides the coverage but
  whose LEFTOVER license does not, on an account another assessment has partly claimed. A
  Microsoft 365 E3 plus a Windows license in Conditional Access scope, with the suite claimed
  by a swap, used to be put forward whole at 559.20; the suite is what provides the Entra ID
  P1, so the account is a replacement rather than a removal, and what this assessment hands
  back is the Windows license alone -- 83.16, with the row at 122.04 alongside the swap's
  38.88. Across the synthetic sweep 348 accounts move that way, 85,442.40 a year of reported
  saving withdrawn. The alternative was to keep putting the account forward whole while
  stating on the same card that a replacement would still be needed, which is the
  contradiction this release exists to remove; measured, that reading leaves 868 such cards
  standing. Every one of these three is an under-statement rather than an over-statement,
  which is the direction the report takes wherever a figure is uncertain.
- **On the retained runs no figure moves, and one duplicate line goes.** Across the 31
  retained runs, 68,381 rows, no account holds a standalone Windows license at all, and
  every one of the 36 guest findings sits on a lone Office 365 E1 with no mailbox, no
  Conditional Access policy and no Defender policy in scope. Eighteen of those 36 carry a
  dormant-account finding as well, and both assessments were putting the same 104.40 license
  forward at its full cost: the row was right, because a full removal supersedes rather than
  adds, but the per-assessment breakdown beside it printed 104.40 twice on the fourteen runs
  that carry that column, 208.80 against a 104.40 account. The guest assessment now stands down where another assessment already
  proposes removing the same licenses and says so on its card. All 36 row totals are
  unchanged at 104.40. The other corrections in this release are measured on the sweep of
  synthetic accounts that gates it -- 16,168 of them -- built to hold the license
  combinations a real tenant may hold but these runs happen not to.
- **An assessment that keeps the license and books nothing still leaves the consolidation
  on the table.** A shared mailbox that is on hold, over its 50 GB limit, has an active
  archive, or whose size this run could not measure is told to keep its license and books
  no saving; a guest whose replacement stack is not actually cheaper books none either.
  Those accounts still get the consolidation assessed, because nothing has been taken away
  from the seat.
- **No figure on the reference run moves for the three stand-downs.** That run contains no
  bundle-consolidation finding, no standalone-Windows finding and no Exchange-only downgrade at all -- none of
  the three appears on any of the 31 retained runs, re-checked for this release -- so all
  three changes are guards against a shape the run does not hold rather than corrections
  to a number already reported. The guest assessment they defer to does occur on retained
  runs, which is what makes the pairing reachable rather than hypothetical.
- **A replacement card now warns about OneDrive content that no replacement plan would host.**
  Where the guest card proposes swapping the license for a mailbox plan or a policy add-on,
  none of those plans licenses OneDrive, so the card carries the same data-at-risk warning
  the removal cards carry, naming the OneDrive size, whenever the account holds OneDrive
  content and no license that stays on the seat hosts it. The swap card had assumed the seat
  kept a license that hosts the data; the mailbox stays, on the replacement plan or on a
  license another assessment keeps on the account, so the
  warning names OneDrive only. No figure moves.
- **Test coverage**: gated on 7411 passing tests, 0 failures and 1 skipped (the opt-in Word
  refresh path) across 33 Pester containers, measured against the 7281 passing on the
  previous release. The 130 new tests cover all three stand-downs and the pricing
  corrections. For the
  consolidation: the two account shapes measured end to end, from the assessments through
  to the row total and its per-assessment breakdown, plus the same two run through every
  check the product has -- which is what proves the shape occurs in practice and not only
  in a two-check chain; controls proving the consolidation is still assessed when the other
  assessment keeps the license, books nothing, or is absent altogether, including one on a
  mailbox held over its limit where the review card is expected to stay; the figures derived
  from the live price list with their arithmetic stated; and a source guard that the
  stand-down keeps covering the E5 version of the same stack. For the Windows license: all
  four account shapes it must stand down on, both row totals, a control showing it still
  books on its own, a control showing a claim on a different license leaves it alone, and a
  source guard on where each of the two checks has to sit. The cross-check that looks for
  two incompatible actions on one account gained this stack, a second stack on which the
  Windows figure actually books, and three seat shapes carrying app activations -- it had
  none before, so no check that reads activation data could fire inside it at all, which is
  how the Windows pairs walked past it. For the Exchange-only downgrade: both account
  shapes -- the a la carte stack and the single suite -- through to their row totals and
  breakdowns, a third shape where a Conditional Access policy makes the guest figure
  smaller and the stand-down still holds, the same seat run through every check the product
  has, a control on an Office 365 E1 account where the replacement stack costs more than
  the license it replaces so the guest assessment books nothing and the downgrade correctly
  stays, a control showing a booked claim of another kind leaves it alone, and a recorded
  fact about why the pair stayed hidden: on an account whose Teams plan is entitled, the
  Teams-unbundling assessment claims the suite first and the downgrade was already standing
  down behind it. The cross-check gained that email-only guest shape in both its plain and
  Conditional-Access forms, and its non-vacuity floor -- which fails a shape that books
  nothing anywhere -- now names every shape either of these two releases added, rather than
  only the earlier batch's three. For the two pricing corrections: both mailbox shapes --
  the leftover license beside a swapped suite, and the Windows-only account -- each through
  to its row total and per-assessment breakdown, and each also run through every check the
  product has; four controls where the replaced licenses DO include a mailbox and the
  replacement plan must still be priced (an Office 365 E1 account, the same account with a
  Conditional Access policy and a Defender policy in scope, and the a la carte trio); a
  control that an unrecognised license spelling still keeps the replacement plan, since a
  product the catalogue has never seen might carry a mailbox and an unknown must never be
  what raises a figure; and, for the compliance legs, the exact account the sweep measured
  the regression on plus an Office 365 E1 account where both legs are live at once, so each
  is separately falsifiable -- both asserting that the dependency itself is still disclosed
  while only its price leaves. A new reference check answers the mailbox question in
  three states rather than two -- included, not included, or not established -- and has
  sixteen tests of its own: one per rule against a real product, a guard that every
  Windows edition reads as carrying no mailbox so the list stays the single place that
  says so, the whole not-established class named product by product, and a census over
  the entire reference proving all three answers occur and that the "not included"
  answer stays a small, evidenced set. Twenty more cover the guest assessment itself:
  every priced product in the not-established class driven end to end to its figure, an
  account whose licenses are all claimed elsewhere keeping its replacement plan, the
  swap-versus-removal distinction with the row total either way, the Windows-only
  account with and without a policy in scope and its row through every check the product
  has, the data warning with a control on either side of it, the naming of the paid
  license only, and the sentence that renders when there is no license left to name.
  Eleven more cover the swap-or-removal decision itself: the account whose replacement
  plan is decided from the whole account rather than from what is left of it, with its row
  total either way; the mirror seat where the account really does depend on a license being
  handed back and the replacement plan stays; the account whose licenses are all claimed
  elsewhere and which books nothing; the unpriced unclassifiable license beside a Windows
  one, with a control on the priced version of the same shape where the figure must NOT
  rise; the two sentences that name what the account needs, each with the other absent; and
  a census of the license reference on both of the two bases the review passes counted, so
  the numbers quoted in the code carry their basis. The cross-check that looks for two
  incompatible actions on one account gained a mailbox-less guest in Conditional Access
  scope -- an account shape it could not build at all, since every seat it made had a
  mailbox -- and a new invariant checked on every seat it visits: a full-removal guest
  figure must be the account's whole cost, which is what makes it safe to sit beside
  another assessment rather than being summed with it.
  Thirteen more cover the corrections above: the account whose add-on the reference cannot
  profile and the sibling that it can, driven to their figures either way; the one priced
  product in the whole reference that is in the same position for Entra ID P1; the
  mailbox-less account holding an Exchange plan, through to its row total, with the same
  stack WITH a mailbox as its control and the unclassifiable-license case restated as the
  other side of the same rule; the leftover license that provides the coverage, with its row
  total, its Defender twin, and a control where the leftover provides nothing; the account
  whose replacement is priced against a leftover and must therefore not read as a full
  removal; and both directions of the shared-mailbox stand-down, with a Tier-2 control that
  the guest finding survives an assessment which keeps the license. The cross-check that
  looks for two incompatible actions on one account gained three inputs: a license stack the
  reference positively says carries no mailbox -- which is what lets the guest assessment
  reach its whole-account route on every guest shape at once, a route none of its seats
  could reach before; a second stack that pairs the guest assessment with the
  standalone-Teams one, whose two directions are recorded on its allow-list with the reason
  each is safe; and a guest shared mailbox inside Defender scope, which is the arm of the
  shared-mailbox assessment that leaves a license on the seat -- without it, deleting the
  new stand-down changed nothing inside that cross-check and the pair was guarded by
  silence. Every figure is derived from the live price list with its arithmetic stated, and
  each guard was checked by breaking it: reverting any one of them turns a named subset of
  these tests red, forty-four such reversals run for this release.
  For the one replacement model: the account whose own license supplies the coverage, with
  its figure and the sentence it no longer prints; the two spellings whose replacement costs
  more than they do, which must book nothing rather than their full value; the two
  arithmetic sizes of a supplied capability, one leg and two; the account holding a
  standalone Exchange plan beside a Windows license, driven through both assessments and the
  row total, where the guest figure now lands exactly on the reclaim it stands down; the
  lane split run through every check the product has, so the guest figure and the compliance
  figure are measured on one row rather than asserted about each other; the fully-claimed
  supersede on a stack that supplies nothing and on one that does, the second being the one
  place the previous figure survives; the guard that stops a second whole-stack figure
  appearing beside an assessment that already removes the same licenses, with a control
  showing the same account still books on its own; and a source guard that the machinery the
  model replaced is gone and cannot return unnoticed. Six of the forty-one reversals are
  this round's: forcing the supply answer to always-yes turns 30 tests red, to always-no 20,
  restoring the old "buy what is missing" leg 25, dropping the fully-claimed supersede 3,
  dropping the new guard 1, and reverting the swap-or-removal decision to the previous
  release's form 13. Eight more cover the ninth round: the price-inverted
  replacement that must book nothing whether or not another assessment has claimed the
  license (five: the refused seat, its unclaimed twin, the control that pins the residue
  described above, the equal-price boundary and an unpriceable replacement) and the
  OneDrive warning on a replacement (three, two of them controls), with three reversals
  of their own.
