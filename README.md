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

165 checks across 70 scenario files (including two tenant-level findings), plus compliance cost tracking -- the full catalogue, check by check, is in [SCENARIOS.md](SCENARIOS.md).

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
| Operational Review | 9 |
| Cloud PC Optimization | 4 |
| Tenant-Level Optimization | 2 |
| **Total** | **165** |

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
| View-Only Configuration | Defender for Office 365 (MDO) policy rules — Safe Links / Safe Attachments / anti-phishing coverage. Assigned with `New-ManagementRoleAssignment` in the Exchange Online session |
| View-Only Recipients | `Get-EXOMailbox` — mailbox type (User/Shared/Room/Equipment), Litigation Hold, and archive status. Assigned with `New-ManagementRoleAssignment` in the Exchange Online session |
| View-Only Retention Management | `Get-RetentionCompliancePolicy` — Microsoft Purview retention-policy visibility. Retention is the third Purview signal (with DLP and sensitivity labels) behind the Business Premium Purview reclaim assessment and the E5 compliance-utilization summary. This role exists **only in the Security & Compliance role store**, not Exchange Online's, so the setup script grants it through a Security & Compliance PowerShell (`Connect-IPPSSession`) session: it ensures the app has a service principal in that store, then creates a role group (`M365-LOA Retention Readers`) carrying the role with the app as a member. **Existing app registrations must re-run the setup script to add this role.** Like the Exchange roles, this needs **no OAuth re-consent** — it is an RBAC role-group assignment, and the re-run stays idempotent (an already-granted role group is left in place, only a missing one is created). Without it, the retention fetch fails, retention reads as permanently unmeasured, and the retention-dependent assessments simply keep their existing hedged "could not be measured" wording — no scenario is skipped |

## Setup

Authentication is certificate-based only — there is no interactive/browser login path, and
no CLI parameters for the app registration identity or certificate. `Connection.psm1` throws
immediately if it can't find a valid app registration + certificate in `LOA-Connection.json`.

Run `LOA-App-Registration-Setup.ps1` to create a dedicated app registration with
certificate-based auth. This creates a `LOA-Connection.json` file that the main
script auto-detects from one of 4 candidate paths — no parameters needed on every run.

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
| 1 | **M365_LicenseOptimization_{ts}.csv** | Main per-user report: usage data, platform flags, intensity scores, capability levels, cost, assessment text, pre-computed `Estimated Annual Savings (EUR)` and `Estimated Compliance Cost (EUR)` columns |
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
  Invoke-SeatSweep.ps1                   # Differential seat sweep: the full check set over 19,200 synthetic seats on two trees, every difference classified -- the gate for any change to a figure
  SeatSweep.Worker.ps1                   # Its per-tree worker (runs in a child pwsh, one per tree)
  SeatSweep.Compare.psm1                 # Its comparator and markdown summary
  SeatSweep.Grid.psd1                    # Its seat grid as data: license stacks, account shapes, traits, tenant axes
  Measure-AssessmentText.ps1             # Read-only measurement of assessment card length against the dashboards' sentence budget
tests/                                   # 34 Pester test files, 7,535 tests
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
SCENARIOS.md                             # Full catalogue of the 165 optimization checks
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

Current: **v0.9.219** -- latest change below; the full history (224 entries) is in
[CHANGELOG.md](CHANGELOG.md).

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

### v0.9.212 -- Each license-removal assessment now records which licenses it claims

- **Every assessment that recommends taking a license away records the licenses that
  figure covers.** Nineteen such assessments across six checks -- disabled accounts,
  active and disabled shared mailboxes, never-signed-in and dormant accounts, automation
  and dormant-admin accounts, zero-activity and abandoned-device accounts, and licensed
  guests -- now name the paid licenses their figure would release. Free co-held
  entitlements are excluded, because the figure never priced them; unpriced licenses are
  included, because unpriced means the price is unknown rather than nothing, and the
  removal still takes the license away. **No row total, tier or confidence value changes
  anywhere.** Three assessments do change a figure of their own, and the reference run
  contains none of the accounts they change it on. Where a licensed guest or an active
  shared mailbox already has its license booked for removal, the bundle-consolidation and
  standalone-Exchange assessments no longer book a second figure for licenses that removal
  already takes away; and where the guest's account is also dormant, has never signed in,
  or is a shared mailbox, the guest review now books nothing of its own. Each of those
  cards says so in its own words. Before this release they carried a second figure the row
  total had been discarding anyway: the report resolves a user's savings by replacing the
  sum of the right-sizing figures with the largest full-removal figure, so only the removal
  figure ever reached the total, while the per-assessment breakdown printed beside it could
  add up to more than the row it belonged to. That replacement rule is only sound while a
  removal takes the whole stack; recording the claim is what will let a future
  partial-removal figure coexist with unrelated right-sizing figures instead of
  discarding them.
- **A withheld figure no longer leaves a claim behind.** When an account holds a
  telephony license whose use this run could not measure, the dormant and
  never-signed-in assessments withdraw their savings figure and say why. That withdrawal
  now takes the license record with it, so a card that books nothing is never read as
  having spoken for the seat. The same account with a real call log keeps both.
- Right-sizing assessments record nothing, deliberately. The zero-activity check reports
  a difference between two licenses rather than a license to release, and naming licenses
  there would restate that difference as a claim on the whole seat.
- Three checks needed no change: the standalone Teams and standalone Exchange assessments
  already recorded the single license they price, and the unlicensed-data check has no
  license to claim. All three are now pinned so they cannot drift out.
- One other wording was watched for and did not shift: the Intune shelfware assessment
  describes which co-held license still supplies a capability, and it reads these same
  claim records. Measured over 728 reference seats it does not shift -- it requires the
  record to sit under a duplicate-license or downgrade heading, which none of these
  produce.
- **Test coverage**: gated on 7281 tests across 33 Pester containers, measured against the
  7199 passing on the previous release. The 82 new tests: eleven for the new paid-stack helper, nineteen
  per-assessment tests carrying figures measured before and after the change, twenty-one
  controls covering every arm that keeps a license on the seat, books nothing, or has its
  figure withdrawn, a sweep over every shape these checks fire on asserting that none
  records a claim without a figure, a guard that every finding in a full-removal
  check writes its own tier rather than inheriting it, and twenty-three covering the seven
  accounts where a second figure is now withdrawn -- each measured both with and without
  the record, so the change is pinned in both directions -- plus three seat shapes added to
  the cross-check that looks for two incompatible actions on one account.

### v0.9.211 -- Three presentation fixes from a read of one v0.9.207 card

- **Two assessments on one row no longer say the same thing three times.** A shared mailbox
  with an active in-place archive received two cards: one stating that the mailbox is under
  50 GB but has an active archive, that removing the license would disable it, and that
  either Exchange Online Plan 2 or Exchange Online Plan 1 plus the Archiving add-on would
  keep it -- with both prices. The second card then repeated the archive fact twice more and
  named Plan 2 a second time. The second card now adds only the two things the first cannot
  know: which of those options its own savings figure is priced on, and that a license
  therefore stays on the account, so the change is a switch rather than a reclaim. It also
  names, in one clause and without a second price, that the cheaper Plan 1 plus Archiving
  combination the other card offers would save slightly more. Where the mailbox is over
  50 GB instead, that clause is absent -- the options named there are Plan 2 or an E3/E5
  suite, and neither is cheaper. The savings figure, its tier and its confidence are
  unchanged on every shape, and a mailbox with no such second assessment reads exactly as
  before.
- **The Power BI activity block is gone from accounts that hold no Power BI license and
  recorded no activity.** The per-user detail view on both dashboards printed "Role: no
  activity recorded / Events recorded: 0" for a shared mailbox on Business Premium -- a
  license that includes no Power BI Pro. That pair is what every account without Power BI
  looks like, so on those accounts it said nothing and sat beside the assessment as noise.
  The report now carries the account's Power BI entitlement as its own fact, and the block
  is shown only where it is evidence: a Power BI Pro holder with no recorded activity (the
  finding behind an unused-license assessment), any account with recorded activity
  (including one with no license, which is its own compliance finding), and any account
  whose entitlement -- or whose role in the activity log -- could not be determined. An
  undetermined entitlement, a role the log recorded but could not classify, and a report
  produced before this release all keep the block -- nothing is hidden on the strength of a
  question the audit could not answer. (An activity log that was not collected at all
  still hides the block, as it has since v0.9.202: without the log there is no activity
  fact to show.)
- **A new report column: Power BI Entitlement.** The per-user CSV gains a 104th column
  reading Yes, No or Unknown for whether the account holds Power BI Pro rights, derived from
  the assigned licenses through the same catalogue check the unlicensed-consumer assessment
  uses. It is filled for every account, whether or not the Power BI activity log was
  collected.
- **Two dashboard tiles name the finding rather than the data source.** The Power BI tile
  subtitles read "Power BI Pro right-sizing" and "Premium Per User right-sizing" in place of
  "... right-sized from the activity log". Where the evidence came from is already explained
  in the Assessment Guide entry behind each tile.
- **Test coverage**: gated on 7199 tests across 33 Pester containers, measured against the
  7142 passing on the previous release.

### v0.9.210 -- A license the report says to take away is no longer also downgraded

- **A booked shared-mailbox conversion now stands down every downgrade and swap on the
  seat.** A receive-only mailbox already booked for conversion to an unlicensed shared
  mailbox -- which takes the license away entirely -- was still being offered a cheaper plan
  for that same license: the E3-to-E1 downgrade, the duplicate-license reclaim, the idle
  add-on reclaim, the E5 voice swap, the audio conferencing swap, the Entra ID P2
  downgrade, the calling-plan reclaim, the bundle consolidation, the cross-family arbitrage
  downgrades, the bundle opportunity, the standalone Exchange swap and the redundant
  archive add-on. 12 checks now name that claim directly and a further 23 inherit it
  through the shared removal-claim check. On a Microsoft 365 E3 seat costing EUR 476.04 a
  year the conversion booked the whole license and the E1 downgrade added EUR 371.64
  beside it. The
  previous release closed two of these cards; a sweep of every seat shape against every
  license stack found the rest. Only a conversion the report can actually cost takes those
  options away. A conversion that is genuinely blocked -- an archive to preserve, or a
  mailbox too large to convert free of charge -- keeps them open, and so does one whose
  figure had to be withheld: where an account holds a phone license and the call records
  were never collected, the conversion cannot be costed, so it books nothing and the
  alternatives stay on the report with their own figures. Those alternatives are safe on
  exactly that shape, because each keeps the phone license the open question is about. The
  one exception is the switch to a no-Teams suite, which is withheld either way -- that is
  the single change that cannot be recommended while "is there a live phone line here" is
  unanswered.
- **A shared mailbox whose license is being removed no longer also collects add-on and swap
  cards.** Where the report already recommends removing a shared mailbox's license outright,
  an idle Visio, Project or Power BI add-on on the same account was booked again on top --
  EUR 104.40 a year for the Visio add-on on a EUR 632.04 stack already recommended for
  removal. The E5 voice swap, the Entra ID P2 downgrade and the redundant Defender add-on
  reclaim did the same, as did the Entra and Intune Suite consolidations and the redundant
  Power BI Pro reclaim. A mailbox whose license must be RETAINED (a hold, an active archive,
  or a mailbox over the free 50 GB conversion ceiling) keeps every one of those cards: the
  license stays, so an unused add-on on it is still genuinely reclaimable.
- **A licensed guest is assessed once, by the guest review.** The no-activity check was
  right-sizing a guest's license -- proposing a cheaper plan -- while the guest review on
  the same row said the guest should not hold a paid license at all, and the right-size
  figure replaced the row total, so the weaker of the two claims won the row. Licensed
  guests now go to the guest review, and the 14 checks that run after it stand down when it
  books a figure: the Business Standard and Business Premium downgrades, the three
  cross-family arbitrage routes, the Entra ID P2 downgrade, the redundant
  archive add-on, E3-to-E1, F3-to-F1, the E5 voice and audio conferencing swaps, the bundle
  opportunity, the idle Cloud PC assessment, the standalone Exchange reclaim, the Exchange
  Kiosk downgrade, and the Entra and Intune Suite consolidations. On a Business Standard
  guest that pairing was EUR 110.88 plus EUR 76.44 against a EUR 152.88 license; on a
  guest holding a
  standalone Exchange plan the reclaim alone showed EUR 82.80 against an EUR 82.80 license
  while the guest review showed EUR 40.80 beside it. Where the guest review books nothing --
  a free license, or a dependency it could not price -- every one of those cards stays.
- **A guest whose license is being removed is warned about the data that goes with it.** The
  no-activity check carries a data-at-risk warning for accounts holding a mailbox or
  OneDrive, and handing licensed guests to the guest review took that warning away with
  them. The guest review's own removal cards now carry it: the content and its size, the
  instruction to back up or migrate first, and the unlicensed-OneDrive deadlines (read-only
  after 60 days, archived at 93). It appears only where the account actually holds data, and
  only on the cards that remove the license outright -- a card that moves the guest to a
  cheaper license leaves the data in place and says nothing about it.
- **A compliance purchase is no longer priced for a seat being unlicensed.** On a seat whose
  license a shared-mailbox conversion already claims, the Conditional Access gap no longer
  quotes an Entra ID P1 purchase (EUR 76.92 a year on a standalone Exchange seat). The gap
  itself is still reported, with the existing sentence explaining that removing the account
  from the policy is the realistic step for a license being reclaimed.
- **A mailbox with no email at all is no longer offered a smaller mailbox plan.** The
  Exchange Kiosk downgrade is for someone who reads their mail in the browser, and it was
  also firing where the reports showed no email activity whatsoever -- alongside the card
  that recommends removing the same Exchange plan outright, so one seat carried both
  "shrink this plan" and "remove this plan" and the savings breakdown listed both figures.
  No email is not browser-only use, so the downgrade no longer applies there and the
  removal card stands alone. The Kiosk figure disappears from those seats. Where the
  Exchange plan is the account's only paid license the account total is unchanged, because
  the removal card supersedes the smaller figure anyway; where the plan is held beside
  another license the removal is one of several figures that add up, so the Kiosk amount
  leaves the total as well (EUR 118.68 to EUR 97.44 on an Exchange plan held with the
  desktop apps). A mailbox with any send, receive or read activity is unaffected.
- **The switch to a standalone Exchange plan is withheld on an unresolved phone line, like
  the no-Teams switch.** That swap removes Teams, so where an account holds a phone license
  and the call records were never collected it now stands down for the stated reason rather
  than by accident -- the same treatment the no-Teams switch already had.
- **What deliberately did not change.** The guest review still nets findings raised BEFORE
  it out of its own figure and names the excluded license on the card, so the frontline
  downgrade, the duplicate reclaim, the idle add-on reclaim, the no-Teams switch, the
  Copilot reclaim and the calling-plan reclaim all keep firing alongside it without
  double-counting. The archive add-on beside a right-sized license also keeps its card: that
  account keeps a cheaper license, and its mailbox archive is still separately reclaimable.
  Two reclaims naming different licenses on one account are also left alone -- a standalone
  Exchange plan and an unused Visio add-on are two separate products, and reporting both is
  correct.
- **Test coverage**: gated on 7142 tests across 33 Pester containers, measured against the
  7071 passing on the previous release.

### v0.9.209 -- The Node test suite for the two Word generators runs with the rest of the gate

- **The Node tests now actually run.** The two Word-document generators -- the assessment
  report and the remediation proposal -- have a 184-test Node suite covering their payload
  validation, their pure helpers, and the text that really lands in the .docx. It had no
  tracked entry point: its only runner lived in a file that is not distributed, so a fresh
  checkout ran none of it and the local Pester run, the only gate this repo has, never saw
  it. A new Pester container runs each of the five Node test files, reads the pass/fail
  summary back, and fails if a file reports a failure, reports no passes at all, or hangs.
  Where Node or the docx package is absent the suite is skipped with one warning naming
  what to install -- never silently passed.
- **A test that could only pass by accident now passes on purpose.** The check that the
  .docx reader rejects a file that is not a .docx read a file which is not distributed with
  the repo, so on a fresh checkout it failed with "file not found" instead of testing the
  reader at all. It now writes its own fixture.
- **A missing docx install now reads as a missing install.** Without that package neither
  generator can start, so every test that runs one failed with an opaque
  module-resolution dump that looked exactly like a regression in the generators
  themselves. The harness checks once, up front, and names the package to install.
- **The reader the tests assert on reads the whole document.** It read the document body
  only, so a test asserting an amount is absent "from the whole document" never covered the
  header and footer, which both generators do emit. It now reads those too, rejects a
  corrupt or ZIP64 archive instead of returning arbitrary bytes, checks the decompressed
  size against the archive's own record, and no longer decodes an escaped ampersand twice
  (text containing "&lt;" was being reported as markup).
- **Four guards were narrowed or given a positive twin.** The euro-formatting tests that
  need a full-ICU build of Node are skipped with a stated reason on a build without one,
  rather than failing, and locale-independent twins run everywhere; a guard that accepted
  any of three error messages now pins the one it actually throws; the whitespace-padded
  Purview row is asserted to reach the page, not merely to avoid the gap note; and the
  "never write into the repository" check compares Windows paths case-insensitively, so it
  can fail as intended.
- **The suite follows v0.9.208 where that release moved code.** v0.9.208 lifted the
  image-type helper out of both generators into the shared house-template module, so
  three of the five Node test files could no longer find it. They now read it from its
  new home, and the guard that used to compare the two copies for drift is replaced by
  one that pins the consolidation itself -- the two customer documents can no longer
  disagree about image type, so the old guard had nothing left to defend. Every other
  extracted helper was checked against the v0.9.208 sources and is byte-identical.
- **The archive reader now verifies the CRC of what it read**, so corruption that keeps
  the original length is caught instead of reaching the assertions as though the writer
  had produced it, and it no longer mistakes those four signature bytes appearing inside
  a ZIP comment for the archive's own end record.
- **The wrapper is honest about its own prerequisites.** A machine without Node now
  skips the probe guard instead of failing it, matching the rest of the file; the guard
  that checked the docx probe against itself now checks it against a real require(); a
  run that times out reports whatever the child printed instead of nothing at all; and
  a machine that builds the deliverables must have the full-ICU Node data the proposal's
  euro formatting depends on -- that one FAILS rather than skipping, because a
  small-ICU build ships the wrong thousands separator to the customer.
- **A proposal built from a payload with a missing or impossible amount is now refused,
  not rendered as EUR 0.** This is the one change in this release a customer could see.
  The proposal generator formats every euro figure through a guard that turns anything
  unusable into zero -- correct for the arithmetic it performs on figures that the audit has
  already produced, but it also meant an amount simply ABSENT from the payload reached
  the page as "EUR 0", with the run reporting success. That is the reverse of the rule
  this tool follows everywhere else: something unmeasured is not zero. The payload check
  now refuses a plan in which any package or total amount is missing, is not a real
  number, or is negative -- every work package's savings and user count, every compliance
  package's cost and user count, every row of the unplanned appendix, and the run totals
  -- and it refuses a malformed row outright instead of printing it as a blank line. It
  names the exact field and writes no document. A genuine zero still renders: a tenant
  with nothing recoverable is a legitimate result, and a run that reports one is not a
  failed run. Nothing the audit itself produces can trip any of this; it catches a broken
  hand-off, which is what it is there for.
- **No assessment output moves**: no savings figure, tier, confidence or card text
  changes. Everything else in this release is test-side.
- **Test coverage**: gated on 7071 tests across 33 Pester containers, measured against
  the 7059 passing on the previous release. The Node suite is now 184 tests, up from the
  142 (of which 141 passed) it carried while it was untracked and unreviewed.

### v0.9.208 -- The Word deliverables render in the house document template

- **Both Word documents now carry the house document template's own design.** The
  assessment report and the remediation proposal used to paint their own look: purple
  headings, tinted table headers, a text-only footer and, on any machine where the two
  brand images were absent, no logo at all. They now render in the template value for
  value: A4 with 2.5 cm margins, Axiforma body text at 10pt in the template's text colour
  with Axiforma SemiBold headings, headings numbered 1 / 1.1 / 1.1.1, plain 0.5pt grid
  tables with a bold first row, dash bullets, the colour bar and the watermark on the
  cover, the logo strip on every following page, and a "page / total" footer carrying the
  document's date (the report date on the assessment, the proposal's own date on the
  proposal). The template primitives live in one shared module, `docx-brand.js`, and the
  two documents' style and numbering parts are held byte-identical by test.
- **The cover follows the template's composition.** The document name in the template's
  Title style, "Prepared for" and the date beneath it, the identity block (the
  organisation, plus the consultant's name, and role beneath it, when
  `LOA-Engagement.json` carries `ConsultantName` and optionally `ConsultantRole`) and a
  "Classification: Confidential" line. A Table of Contents page follows; "About This
  Assessment" and "Disclaimer" became numbered sections so they appear in it.
- **Nothing in the file says the document was generated.** After the document is written,
  Word itself refreshes and re-saves it where Word is installed: the Table of Contents is
  filled, so no update prompt appears on first open, and the application, author and
  last-editor properties are Word's own. Without Word the document still stands, and Word
  fills the contents when it is first opened. The document properties name the consultant
  (or the organisation) as author, the proposal cover carries its date as a plain line,
  and the introduction no longer refers to "this tool".
- **Headline figures keep their emphasis inside the template palette.** The annual-spend,
  optimisation-potential, Copilot and compliance-cost callouts are bordered boxes; savings
  figures are bold accent purple, spend and cost figures bold text, and the pink cost colour
  and the purple tints are gone. Body text is one size, and notes are italic. A compliance
  figure is reported even when the spend figures are absent.
- **Artwork is looked for by the template's own file names** in the `assets` folder
  (`header-allpages.jpg`, `header-frontpage.jpg`, `footer-frontpage.jpg`). A missing or
  unreadable file prints a warning naming the expected path and the document still renders,
  never silently unbranded. `-LogoPath` keeps working and now sets the cover watermark; an
  image of another shape is fitted to the slot width at its own proportions with its bottom
  edge kept in place, and the fit is reported, so nothing is ever stretched.
- **Three deliberate departures from a byte copy of the template**: the footer date is the
  document's date rather than a live date field (a deliverable's date must not change every
  time it is opened); the Table of Contents sits on its own page, since the documents run
  to ten pages and more and the cover watermark occupies the bottom third of page one; and
  fonts are named, not embedded, exactly as in the template.
- **Test coverage**: gated on 7059 tests across 32 Pester containers (the new
  `tests/DocxBrand.Tests.ps1` asserts on the rendered documents' own parts: styles,
  numbering, section geometry, header and footer artwork, cover, Table of Contents, document
  properties, wording; `tests/DocxFinalize.Tests.ps1` covers the Word refresh contract),
  measured against the 6974 passing on the previous release.

### v0.9.207 -- Three card-ranking fixes from the second v0.9.206 run

- **A booked shared-mailbox conversion no longer also gets a no-Teams swap.** A receive-only
  mailbox whose conversion to a shared mailbox was already booked also received a card
  recommending a switch to the no-Teams suite -- on the reference run two seats each showed
  EUR 20.76 a year more than the conversion card itself stated, the two Tier 2 cards summed
  past the seat's own annual cost. The Business Premium security-downgrade card summed
  beside the same booked conversion and now stands down too. Only a conversion that is
  genuinely blocked keeps those options open; one whose figure is merely withheld (telephony
  evidence not collected) still counts as the booked path. The no-Teams option stays visible when the conversion
  itself is blocked (an archive, or a mailbox too large to convert).
- **An idle Cloud PC now gets its own assessment instead of none at all.** An account with
  no measured activity, on a suite with no cheaper prerequisite-carrying replacement
  (Business Premium with Cloud PC Enterprise), used to book nothing -- the no-activity check
  found no cheaper suite to move to, and the Cloud PC's own idle-usage assessment was
  suppressed alongside it. The Cloud PC assessment now leads the row and books the idle
  Cloud PC (EUR 452.40 on the reference seat, idle 399 days); the no-activity finding stays
  as a secondary review note. On a run where the Cloud PC usage report did not load, the
  data-collection notice no longer takes the primary slot from that finding.
- **An overlapping-assignment finding no longer outranks a money finding.** The
  same-license-assigned-twice card books no saving, but it could still win the primary slot
  ahead of a real finding, and it was counted in the Quick Wins subtotal alongside genuine
  savings -- on the reference run EUR 568.80 of Cloud PC downsizing money read as Tier 1
  because of it. It no longer wins the primary slot over a money finding and no longer
  contributes to the Quick Wins subtotal; any money that ever lands on that finding would
  surface in the existing Other Savings reconciliation row.
- **Test coverage**: gated on 6974 tests across 30 Pester containers, measured against the
  6938 passing on the previous release.

### v0.9.205 -- Receive-only mailboxes say what counts as activity, in fewer words

- **The recency fact on a receive-only card says what counts, not how the reports work.**
  Where the usage reports carry a row for the mailbox but no last-activity date, the card now
  reads "Received mail alone does not set Exchange's last-activity date; only sending or
  reading does, so the date of last real use is unknown." -- the same fact as before, in
  half the words, and still without a recommendation of its own.
- **Dormant and disabled-account cards word the received-mail note the same way.** The
  workload-history note on those cards now ends "N emails were received in the reporting
  period, but receipt alone does not set Exchange's last-activity date; only sending or
  reading does." in place of the longer sentence that said the same.
- **The never-signed-in receive-only card is five sentences plus the note, not eight.** The
  lead and its cause are one sentence -- "No interactive sign-in on record, but this mailbox
  received mail in the last 90 days, which needs no sign-in." -- the generic
  non-interactive-access explanation and the "Review account usage." closer are dropped, and
  the profile line, the recency fact, the conversion option, the Defender for Office 365 note
  and the workload line are unchanged. Every other never-signed-in card keeps its existing
  text.
- **An account that organised Teams meetings is no longer read as receive-only.** Organised
  meetings are direct human activity, but they are not part of the Teams activity total the
  receive-only test summed, so such an account could read "no other workload activity" and be
  offered a shared-mailbox conversion. The test now excludes any real Teams call, private chat or
  organised meeting, on every exit of that shape; where the conversion was booked for such an
  account, it no longer is.
- **Everything else is text only**: no other savings figure, tier or confidence moves.
- **Test coverage**: gated on 6800 tests across 30 Pester containers, measured
  against the 6795 passing on the previous release.

### v0.9.204 -- Free-viewer candidates are checked down to the data model, and the tenant row prices the capacity trade

- **A viewed report's own data model is now checked, not just the report.** Microsoft
  requires both a report and its data model to sit on Fabric F64+ or Premium P capacity
  before a view-only account can move to the free license. The Power BI activity log now
  resolves the data model behind each viewed report, and the workspace inventory says where
  each model lives. Where every model behind an account's viewed reports is confirmed on
  qualifying capacity, and the workspace inventory itself was read in full, the free-viewer
  finding moves from Medium to High confidence; the booked saving does not change.
- **A model on the wrong capacity keeps the seat in use, and names which workspace.** When a
  viewed report's data model sits in a Premium Per User workspace, or in one on shared
  capacity, on a trial capacity or on a capacity that is not active, the account cannot move
  to the free license, and the card names the model's own workspace and the measured cause as
  the reason, separately from a report that fails the same test on its own workspace.
- **What the audit cannot trace to a model stays a Medium hedge, and is counted.** A
  dashboard view records no data model at all, and a model the workspace inventory cannot
  place is the same kind of gap; both keep the finding at Medium confidence, and the card
  states how many such items it found.
- **The tenant-level row for seats stuck on shared capacity now prices the trade.** Alongside
  the seat count, it states the Power BI Pro spend those seats represent and, on a tenant
  that owns no qualifying capacity of its own, the smallest capacity that would qualify them
  for the free license and the seat count at which that capacity would pay for itself; a
  tenant that already owns qualifying capacity is told to move the content there instead.
  This row stays count-only -- no per-user saving moves.
- **The price list gained Microsoft Fabric F64 capacity, priced two ways** -- pay-as-you-go
  and a one- or three-year reservation, both West Europe EUR list estimates read from
  Microsoft's published Fabric pricing.
- **Test coverage**: gated on 6795 tests across 30 Pester containers, measured
  against the 6729 passing on the previous release.

### v0.9.203 -- Premium Per User seats are right-sized from the Power BI activity log

- **A new check reads what a Premium Per User seat actually did in Power BI.** Premium Per
  User is the most expensive per-user Power BI license Microsoft sells. The audit now
  classifies every account holding it, or its cheaper add-on, from the tenant's Power BI
  activity log over a window of up to 27 days. There are three outcomes on the report: no
  activity at all, activity that never touched a Premium Per User workspace, and activity
  the audit could not place. An account with activity in a Premium Per User workspace gets
  no card, because that is the whole test.
- **What justifies the license is the workspace, not the role.** Content in a Premium Per
  User workspace requires a Premium Per User license from everyone who opens it, so one
  successful event in such a workspace settles the question outright -- a passive view
  included. An attempt the log records as failed is not use of the product and counts
  towards nothing, so both the zero reading and the use reading rest on successful events
  (an event the log gives no status for counts as one). The converse is what makes this a
  finding. Premium Per User features cannot run in a shared-capacity workspace, and on
  Fabric F64 or higher and on Premium P capacity an author needs only Power BI Pro while a
  view-only account needs only Fabric (Free). So an account whose whole recorded footprint
  sits outside Premium Per User workspaces is offered the step-down to Power BI Pro, and
  the figure booked is that swap rather than the whole license. That step-down is offered
  only when every workspace the account used is classified as a shared or capacity
  workspace outside Premium Per User; activity confined to a personal workspace, or in
  a workspace the audit could not classify, stays an evidence gap with no saving. A view-only account whose
  every workspace already qualifies is told Fabric (Free) is a further step, once each
  report's semantic model is confirmed on that capacity. For the add-on there is no
  cheaper rung below it, so the card offers removing it while the Power BI Pro license
  underneath it stays.
- **A seat with no recorded activity is a reclaim candidate, and names the smaller step
  too.** Removing the license is the first option, and a Power BI Pro license the
  alternative for content on shared capacity if Power BI is still used occasionally -- on a
  seat that already holds Power BI Pro the card says so instead of offering to buy one. The
  annual price of the license is booked, at Review confidence, only where the activity log
  was read end to end. Where Microsoft's rate limit cut that read short the card stays
  visible and books nothing: an unread page can carry the one event that justifies the seat.
  And where the license is absent from the price list the card names that, rather than
  printing a zero that would read as a license costing nothing.
- **Where two Power BI licenses sit on one seat, one card prices both of them.** An account
  can hold the full Premium Per User license and the cheaper add-on at the same time, and
  the add-on then layers features the full license already carries -- so both verdicts name
  it and both figures include its price. An account can also hold Power BI Pro beside the
  add-on, and if nothing in Power BI was used at all the whole idle stack is removable: that
  card prices Pro and the add-on together and offers keeping Pro and dropping only the
  add-on as the smaller step. The Power BI Pro review that used to answer the Pro half of
  that stack now stands down, so the reader gets one answer instead of two that contradict
  each other. A license another finding already claims -- a Power BI Pro included in a
  Microsoft 365 E5 suite, or one an earlier card already proposes removing -- is left to
  that finding and never priced twice. Each price is read from the list on its own, and a
  license with no list price is named as unpriced and contributes nothing to the figure.
- **Where another Power BI finding already proposes part of the same change, only the
  remainder is booked.** A Premium Per User license beside a Power BI Pro license supplied
  by the account's suite already has its own finding, which prices swapping the full license
  for the cheaper add-on. That leaves the add-on's price still on the seat. So where this
  reading is the stronger one -- nothing in Power BI was used at all, and the whole license
  is removable -- it books what the other card does not, and says on the card that the rest
  is already proposed there. Where the other card already proposes the larger change, this
  one keeps the finding visible and books nothing rather than counting the same euros twice.
- **A personal workspace is a gap in the evidence, not a verdict.** Content in an account's
  own My workspace never sits on shared capacity, and the activity log records which
  workspace an operation touched but not which capability it used -- so whether Premium Per
  User features were used there cannot be read from the log at all. An account whose whole
  recorded footprint stayed in a personal workspace therefore books nothing and says that
  the account holder is the one who can settle it. Where a personal workspace sits beside
  shared ones, the step-down to Power BI Pro is still offered and the card counts only the
  shared workspaces it could actually check.
- **Every reading says that workspace capacity mode was read as it stands today.** The log
  records when the events happened; the workspace inventory records what each workspace is
  now, and a workspace can have moved between the two. That is why the step-down to Power BI
  Pro is offered for confirmation rather than as a settled fact, even though the saving is
  booked. And where a workspace the account used is missing from the tenant workspace
  inventory, or sits on a capacity the Power BI admin API did not return, the card says so
  and books nothing. The audit does not know that content sits outside Premium Per User; it
  knows it could not check.
- **Two existing Power BI reviews give way where the new one has better evidence.** The
  generic shelfware check inferred Power BI use for a Premium Per User holder from Office
  and SharePoint activity, which says nothing about Power BI itself. The license-only review
  for a tenant that owns Power BI Premium capacity asked the reader to consider which
  workspaces the account uses. Both questions are now answered from measured events, so
  where the activity log was collected those two cards stand down in favour of the new one.
  Where it was not collected, both stay exactly as before. The two checks that read a
  license overlap rather than activity -- Premium Per User beside a suite-supplied Pro, and
  beside a standalone Pro -- are unchanged, so an account holding both licenses keeps that
  separate finding, which prices the redundant Power BI Pro, while this one prices the
  Premium Per User license itself.
- **Test coverage**: gated on 6729 tests across 30 Pester containers, measured
  against the 6623 passing on the previous release.

### v0.9.202 -- Power BI evidence reaches the report, and consumers without a license are named

- **What each account actually did in Power BI is now on the report.** The per-user CSV
  gains four columns: the account's Power BI role (viewer, author or none), how many
  activity events were recorded for it, the date of the most recent one, and which clients
  it used -- Power BI on the web, on mobile, inside Teams. The heatmap and the remediation
  plan show the same four facts as a "Power BI activity" block on the account's detail
  view. Where the activity log was never collected the columns say "Unmeasured" and the
  block is hidden, because nothing collected is not the same fact as nothing done. The same
  answer is given where the log was collected only in part -- Microsoft's rate limit can cut
  a read short -- for the accounts that did not appear in the pages that were read: a partial
  log proves what an account did, never that it did nothing. Accounts that DO appear keep
  their facts either way, and "no activity recorded" is stated only off a log read end to end.
- **A new check names accounts using Power BI content without a Power BI license.** An
  enabled account with no Power BI Pro, no Premium Per User and no individual trial
  license, recorded acting on content in a workspace on shared capacity, is a licensing
  compliance gap. A suite that includes Power BI Pro clears the account -- unless that
  service plan has been switched off for it, which the card states as the reason the
  account holds no Power BI license. Microsoft's rule is that a free license may consume
  shared content only from a workspace on Fabric F64 or higher, or on Premium P capacity,
  and that publishing, sharing or editing needs a paid license on any capacity. The card
  names the workspaces, says which of the two applies to that account, and offers either
  assigning a license or moving the content to qualifying capacity. The compliance cost is
  the annual price of the license actually owed, and nothing on an account holding no
  license at all, or one already flagged for license removal elsewhere in the assessment:
  buying a license for an account nobody licensed is not a realistic remediation, so the
  finding is stated without a figure.
- **Which license that check asks for depends on the content, not on a default.** Content
  in a Premium Per User workspace needs a Premium Per User license from every person who
  opens it, so that card asks for Premium Per User and prices it there rather than quoting
  the cheaper Power BI Pro. Free capacity buys free viewing but never free authoring, so an
  account with no Power BI license that publishes or edits in a workspace on Fabric F64 or
  higher is named too. Neither of those two cards offers moving the content to qualifying
  capacity: for one that is a different decision entirely, and for the other it has already
  happened. And where the account's own suite carries Power BI Pro with only the service
  plan switched off, the card offers turning it back on, or removing the access, and books
  nothing -- the license is already paid for, so quoting a price would ask the customer to
  buy a second copy of it.
- **That check never accuses on data the audit could not read.** Personal workspaces,
  content on qualifying capacity the account only viewed, and workspaces the tenant
  inventory could not answer for are all left out of the count, so the number on the card
  is a floor rather than an estimate. A paid suite the license catalogue cannot answer for
  clears the account instead of flagging it, and so does a switched-off Power BI plan on an
  account holding two suites that carry it -- the audit can see that the plan is off
  somewhere on the account but not which of the two it belongs to, and the other may still
  license it. Only successful operations count, so a refused view accuses
  nobody, and activity recorded against an application rather than a person is no longer
  attributed to any account. Guests are absent from the per-user cards and reported as a
  tenant-level count instead, because a guest's Power BI license can be assigned by their
  home organisation, which this audit cannot see. A partly read activity log keeps the
  finding and says the count may be low; a license change inside the evidence window drops
  the card to Review confidence and stops it asserting what the account held when the
  events happened.
- **Three more suites are recognised as already including Power BI Pro.** The set of suites
  that bundle Pro is now read from the license catalogue instead of a hand-kept list, which
  adds Developer E5 and the two Education A5 suites. A Power BI Pro sitting next to one of
  those used to read as a standalone license; the Power BI overlap and right-sizing checks
  now both see it as bundled.
- **The Power BI right-sizing cards are shorter, and say when the account was last in
  Power BI.** Each fact is one short sentence, so both dashboards break them into readable
  lines, and the two view-only cards now print the date of the last recorded Power BI
  activity and how long ago that was. Internal API operation names no longer appear in
  customer text. Where a card proposes a license change and that license comes from a
  group, the note names only the group that assigns the Power BI license -- it used to list
  every group assigning anything to the account, which reads as five changes for one
  license.
- **Test coverage**: gated on 6623 tests across 30 Pester containers, measured
  against the 6449 passing on the previous release.
