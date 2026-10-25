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
| Purview audit log (Graph Audit Search) | Graph v1.0 (`security/auditLog/queries`) | Per-user counts of canvas-app launches, flow authoring events, Copilot Studio agent activity and Microsoft 365 Copilot interactions over the reporting period (capped at 180 days), read in weekly searches and carried to thirteen CSV columns after `Unassessed Licence Claimed (EUR)`: counts, dates and Copilot host names only, never file names, URLs or message content, and the Copilot columns only for accounts that hold a Copilot licence. No assessment reads these columns yet, and the customer-facing workbook leaves them out |
| Cloud PC Provisioning | Graph v1.0 | Provisioned Windows 365 Cloud PCs per user |
| Cloud PC Usage Reports | Graph Beta | Remote connection hours over the report's own recent window (aggregated; not scoped by -ReportPeriod) |
| Assigned Licenses | Graph v1.0 | SKU IDs and disabled plans per user |
| Subscribed SKUs | Graph v1.0 | Tenant license inventory |

### Optimization Checks

168 checks across 71 scenario files (including two tenant-level findings), plus compliance cost tracking -- the full catalogue, check by check, is in [SCENARIOS.md](SCENARIOS.md).

| Area | Checks |
|---|---|
| Tier 0 — Unlicensed & Non-Human Accounts | 10 |
| Tier 1 — Quick Wins | 22 |
| Tier 2 — Right-Sizing Opportunities | 45 |
| Activity & Behavioral Analysis | 35 |
| Security & Compliance Coverage | 13 |
| Administrative & Compliance | 13 |
| Dormancy & Automation Detection | 9 |
| Usage Observations (standalone licenses only) | 4 |
| Operational Review | 11 |
| Cloud PC Optimization | 4 |
| Tenant-Level Optimization | 2 |
| **Total** | **168** |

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
| AuditLogsQuery.Read.All | Purview audit log (Graph Audit Search): per-user Power Apps launches, flow and agent authoring events and Copilot interactions. Reads audit records to count activity and does not retain, log or export file names, URLs, message content or any raw audit content. Existing app registrations must re-run the setup script and re-consent before this data is collected; without it the collection is skipped with a warning and the audit-log columns stay blank. Microsoft's page for reading a search's status names `ThreatIntelligence.Read.All` instead, which this audit does not request: the first live run settles the route, and a refused status read shows as a warning naming the permission, never as a zero |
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
| `-SkipAuditLog` | Off | Skip the Purview audit log collection (Power Apps, Power Automate and Copilot activity, read through Graph audit search). With the switch no audit search is submitted and the audit-log CSV columns stay blank (unread) |
| `-AuditLogWaitMinutes` | 15 | Minutes the run may spend reading the submitted audit log searches back once the sign-in log stage has finished (1-180). No new request starts after that limit; a request already running can end later (the Graph SDK's own timeout per call is 5 minutes). What was read is kept; what was not read stays unread (a blank cell), never zero, and a warning names each area that was not read completely |
| `-AuditLogMaxInFlight` | 40 | Most audit log searches submitted at once (1-50). Microsoft's baseline is at least 50 queued or running searches per tenant, shared with other applications, and the default stays below it |
| `-PowerPlatformAuditCoverageConfirmed` | Off | The operator's statement that the customer confirmed that every relevant production environment logs to Purview for the audit window; obtain that confirmation from the customer before passing the switch. The run writes the statement to its log. It is necessary, not sufficient, for an absence of activity to be read as a measured zero: audit ingestion confirmed on, a complete read and an observed pipeline are needed too. Without it only observed activity is reported |
| `-SkipCompliance` | Value of `-SkipEXO` | Skip Security & Compliance posture collection (DLP, sensitivity labels, retention) |
| `-VerboseLog` | Off | Enable DEBUG-level logging for per-user/per-scenario tracing |
| `-NoHeatmap` | Off | Skip automatic heatmap HTML generation after CSV export |
| `-RestorePrivacySetting` | Off | Restore the tenant report privacy setting (`displayConcealedNames = true`) at run completion. Leave off for every run except the engagement's last — `displayConcealedNames` changes take time to propagate into Graph usage reports, so restoring after every run would return hashed UPNs on the *next* run. Pass this switch only on the final run of an engagement (GDPR: the unhidden state should not outlive the engagement) |
| `-KeepHashedUPNs` | Off | Skip unhiding user data in Graph usage reports (leave `displayConcealedNames` as-is). By default the setting is unhidden automatically, same as v0.7.1. Pass this switch to opt OUT on a run where hashed/pseudonymized UPNs are acceptable or required |
| `-PriorReportPath` | (none) | Previous run's main CSV for delta analysis |

Two notes on the audit log switches:

- Each run submits one audit search per week of the window for each of the three areas (Power Apps, Power Automate, Copilot): 39 searches for D90, 78 for D180, against the tenant's daily allocation of at least 200 searches in a rolling 24 hours, which every other audit search in the tenant shares. A run that reaches it reads the weeks it could not search as unread, never as zero.
- Do not pass `-PowerPlatformAuditCoverageConfirmed` on a tenant before the probe (`tools/Invoke-AuditLogProbe.ps1`) has confirmed the operation names there. Without the switch no absence can count as a measured zero; with it an absence can (the switch is necessary, not sufficient), and an operation name that is wrong would then show as a measured zero.

## Output Files

The full pipeline generates up to 13 files with a timestamp suffix — all generated
automatically by the orchestrator; each post-processor is wrapped in try/catch so one
failing does not stop the audit or the others:

| # | File | Description |
|---|------|-------------|
| 1 | **M365_LicenseOptimization_{ts}.csv** | Main per-user report: usage data, platform flags, intensity scores, capability levels, cost, assessment text, pre-computed `Estimated Annual Savings (EUR)` and `Estimated Compliance Cost (EUR)` columns, plus the unconditional `Archive Size (MB)` field after `Guest Invitation` |
| 2 | **M365_ServicePlanDetail_{ts}.csv** | Granular SKU and service plan breakdown per user with provisioning status |
| 3 | **M365_SkuInventory_{ts}.csv** | Tenant-level license inventory with friendly names, consumed/available counts, pricing, subscription status, and expiry dates, and the month a license was withdrawn from sale (`Retired`) |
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

1. Download Microsoft's CSV from the [Product names and service plan identifiers for licensing](https://learn.microsoft.com/en-us/entra/identity/users/licensing-service-plan-reference)
   page. The file can have any name and sit in any folder.
2. Run `tools/Update-SkuFriendlyNames.ps1 -CsvPath <path to the CSV>` without `-Apply` first.
   This run only reports what it would change. Add `-ReportPath <file.md>` to save the report.
3. Review the report, then run the same command again with `-Apply`.
4. Once the names are in and the prices reviewed, update the `Last updated` date in the `_meta`
   line of `M365SkuData.json`. The 90-day staleness warning reads that date; the tool leaves it
   alone.

What the tool does:

- It adds part numbers that are missing from the catalogue's product names.
- It never renames or removes an entry. Microsoft's CSV can lag the Learn page, so a name that
  differs is only reported, and a licence Microsoft no longer lists can still be held by a tenant.
- It reports near-duplicate spellings (differences in spacing or a trailing underscore) instead
  of adding them.
- It touches only the product names. The hand-maintained suite contents, capabilities and
  aliases are never changed.

```powershell
.\tools\Update-SkuFriendlyNames.ps1 -CsvPath "$HOME\Downloads\Product names and service plan identifiers for licensing.csv"
.\tools\Update-SkuFriendlyNames.ps1 -CsvPath "$HOME\Downloads\Product names and service plan identifiers for licensing.csv" -Apply
```

Add each new part number's price row to `M365SkuPricing.csv` in the same change (monthly EUR,
excluding VAT, list price, annual commitment billed annually; `0.00` only for a genuinely free
licence). A licence without a price row is read as paid at an unknown price, unless its part number
or product name marks it as a trial or free licence: either way it adds nothing to the cost or the
savings the audit reports, so the tool warns about every addition that has none.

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
  AuditLogCollection.psm1                # Purview unified audit log (Graph Audit Search): per-user Power Apps, Power Automate and Copilot activity counts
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
scenarios/                               # 71 per-scenario .ps1 files, each returns a hashtable
                                          # definition (Tag, Category, Tier, Confidence, Priority, Evaluate)
remediation/
  RemediationActions.json                # Single source of truth: action metadata per savings/compliance tag
tools/
  Invoke-SeatSweep.ps1                   # Differential seat sweep: the full check set over 168,504 synthetic seats on two trees, every difference classified -- the gate for any change to a figure
  SeatSweep.Worker.ps1                   # Its per-tree worker (runs in a child pwsh, one per tree)
  SeatSweep.Compare.psm1                 # Its comparator and markdown summary
  SeatSweep.Grid.psd1                    # Its seat grid as data: license stacks, account shapes, traits, tenant axes
  Measure-AssessmentText.ps1             # Read-only measurement of assessment card length against the dashboards' sentence budget
  Invoke-LoaSuite.ps1                    # Runs the Pester suite in parallel shards (default 3); fails on any file that does not pass
  LoaSuite.psm1, LoaSuite.Worker.ps1     # Its planning and judging logic, and the per-shard worker
  LoaSuite.Timings.psd1                  # Per-file seconds the shards are balanced on (refresh with -UpdateTimings)
  Get-CiChangeScope.ps1                  # CI: a Markdown-only push skips the tests after a passing run, on a base that gained no code
  Invoke-AuditLogProbe.ps1               # First-run probe of the audit-log collector: one small collection against a tenant; prints counts and the operation and host labels Microsoft returns (exactly what: see the script's help)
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

Current: **v0.9.230** -- latest change below; the full history (235 entries) is in
[CHANGELOG.md](CHANGELOG.md).

### Unreleased

- **Power Automate flow authoring and Microsoft 365 Copilot use in the audit log are now confirmed,
  so they change assessments on every run that reads the log.** An account the log shows authoring a
  flow or using Copilot is not treated as idle: the no-activity removal does not fire, and the
  Copilot reclaim stands down. The F3-to-F1 and frontline F1 offers fall back or stop booking where
  the log shows flow authoring or agent building. An idle Copilot holder the log shows prompting
  reads as active, and Copilot use hosted in Teams counts as Teams activity. Power Apps canvas-app
  launches stay unconfirmed and change nothing. Two open questions stay out of every assessment: a
  guest's zero is never read in any activity type, though a guest's positive evidence still counts,
  and a Copilot Studio agent interaction is never read as use, since no probe has shown whose
  identity an autonomous agent carries; a member's zero still reads as zero, and building or
  publishing an agent does count. Verified: the full suite passed 14,055 tests across 81 files (zero
  failures, two skips); the seat sweep over 318,320 synthetic seats against the previous master
  passed, with 18,316 seats differing, every one explained; rows are higher on 3,532 seats and lower
  on 3,974, and no row is above the account's cost.

- **A Power Automate per user plan held beside Power Apps Premium is no longer put forward as a
  duplicate.** Microsoft lists Power Apps Premium's Power Automate rights as covering flows only
  within an app, a condition this audit cannot see. Where the duplicate was the only card booking
  that licence, the account's figure falls by up to its annual price; where a guest review,
  forwarding-mailbox, legacy-protocol or room card books the account, that card now carries the
  price. The no-activity card's Power Platform note names the Power Automate licences Microsoft
  sells; such a card reads at Review. Two Power Automate part numbers on no Microsoft list leave the
  catalogue's names and prices; an account holding one reads it as a paid licence at an unknown
  price, with no saving booked. Verified: 13,992 tests passed across 80 files (zero failures, two
  skips); the seat sweep over 318,320 synthetic seats moved no row higher, lowered 640 rows and
  withdrew 1,108 duplicate cards.

- **A new Power Apps Review card (check 105) questions a Power Apps Premium licence whose canvas-app
  launches, flow authoring and Copilot Studio agent use the confirmed audit log measures at zero,
  and books no saving.** It covers enabled member accounts (not guests, shared mailboxes, rooms or
  equipment; administrators included) where the customer confirms that every relevant production
  environment logs to Purview. This audit does not read model-driven app use or flow runs, so the
  licence may still be in use; the card names both gaps and points to the Power Platform admin
  center's Active users and All licensed users reports, and shows the list price for comparison
  only, or says none is on file. Microsoft 365 Copilot and Microsoft first-party agent interactions
  do not stop the card, and the Power Apps per app plan is not assessed. It stands down beside a
  device-account, sign-in, dormancy or no-activity finding, a booked whole-account route or another
  finding that already books the licence, and never leads over one that books money. Power Apps
  launches are not confirmed yet, so no real run shows the card or changes a figure. Verified: the full suite
  passed 13,967 tests across 79 files (zero failures, two skips); the seat sweep over 316,020
  synthetic seats added the card on 40 seats at no saving and moved no figure.

- **The audit log collector reads the Copilot identities a real tenant writes, and counts
  Microsoft's own agents as activity, not as paid Copilot use.** The first probe on a tenant whose
  log records found two identity forms the collector did not read: Copilot.M365Copilot. and
  MicrosoftAgent. identities. Copilot.M365Copilot. now counts as Microsoft 365 Copilot, beside the
  documented Copilot.MicrosoftCopilot. form. Interactions with Microsoft's own agents, inside
  Outlook, Word and PowerPoint, have a measure of their own. They count as a person at work, which
  stands down inactivity findings and the Copilot reclaim, but never as use of the paid Microsoft
  365 Copilot licence. An idle Copilot holder seen only through them gets the Copilot watchlist card
  at no saving, with the sentence "The interactions with Microsoft first-party agents show activity,
  but do not establish use of the paid Microsoft 365 Copilot license." A later change in
  this section confirms Copilot use, so this applies on real runs. Every run changes the collected data: the user CSV
  gains the column Microsoft First-Party Agent Interactions, and an alias interaction moves from
  Copilot Other Interactions into the Copilot counts it belongs to. The probe prints more: identity
  forms from fixed lists, everything else masked, and licence-type and actor categories. The licence
  type decides nothing.

- **Copilot holders the confirmed audit log shows prompting are read as active, and the Watchlist
  wording no longer claims zero use.** A later change in this section confirms Copilot use, after
  two live runs on a tenant whose log records it, so the log-based changes below apply on real
  runs. A Microsoft 365 Copilot holder whom the confirmed log shows sending verified
  prompts is read as active, with no reclaim, even if the usage report shows no Copilot activity or
  was not available. The card says whether that report was read and what the log saw: Copilot
  interactions, dated active days, work-resource use, prompts and the three hosts used most. An idle
  Copilot holder whom the confirmed log shows at work in any confirmed kind gets the watchlist card,
  Copilot adoption to review, instead of no Copilot card. That card names the evidence and, beside
  Copilot interactions with no verified prompt, says that none of them is a verified prompt. Copilot
  interactions the confirmed log shows inside Teams count as Teams activity, so the no-Teams suite
  swap, the standalone Teams reclaim and the Exchange-only downgrade are not proposed for that user;
  cards held back for them show what any Teams user sees. A confirmed agent authoring event
  (building a Copilot Studio agent) keeps the seat off Microsoft 365 F1 while the current licence's
  Copilot Studio for Teams plan is switched on: frontline checks propose F3 instead, and the
  F3-to-F1 review shows its figure for comparison only, booking nothing. Agent or Copilot chat alone
  never does this. The guest review names a guest's Copilot and agent evidence once, beside any
  Power Apps or flow evidence its note names. Add-on shelfware cards name the audit-log evidence in
  a sentence of their own, at the same figure. The executive and text summaries gain a Copilot
  audit-log row (measured, or observed with its reason) and counts of Copilot holders by dated
  active days. The dashboard shows each holder's audit-log figures and, only when measured, the
  median Copilot interactions per active holder; a holder the log shows prompting counts as used in
  the Provisioned vs Used matrix. In the user CSV, the Copilot Days Active column is left blank when
  the log could not date every one of a holder's Copilot interactions; the interaction count is
  kept. The four wording changes below apply to every run, including runs without audit-log
  collection. Every Watchlist label reads "Copilot adoption to review", and no watchlist text in the
  summaries or on the dashboard says "zero Copilot usage" any more, because a holder on the
  watchlist may have no usage report or may show confirmed audit activity. The watchlist card says
  "No Copilot activity recorded in the usage report." where that report was read, and "Copilot usage
  could not be measured from the usage report" where it was not. The Word report's Copilot pipeline
  table again lists the pipeline lines its parser had dropped, and an older run's summary no longer
  lists the watchlist line twice. The dashboard's Copilot app gap lists say whether the usage report
  was read, and read "not reported" when it was not. A run whose only unmeasured Copilot cards are
  watchlist cards now reads as unmeasured on the dashboard, where it read as measured before.
  Nothing in the audit's Graph calls or permissions changes.

- **Per-user Power Apps, Power Automate and Copilot activity reaches the assessments only for a
  confirmed kind.** The kinds are Power Apps launches, Power Automate flow authoring and Copilot
  activity. A later change confirms a kind by naming it, after a first live run on a tenant whose
  log records it shows its records arrive as expected. A later change in this section
  confirms flow authoring and Copilot use; Power Apps launches are not confirmed yet. Once confirmed, a kind's positive counts are read as a person
  at work. The no-activity check no longer reads such an account as idle, so it raises no "no
  activity", background-sync or cold-storage card, and the mailbox-storage card counts it as in use.
  The legacy-service and forwarding-mailbox checks count it as a person at work beyond email. The
  Copilot reclaim no longer offers to remove the Copilot licence of a holder the log shows at work,
  guests included; that evidence never counts as Copilot use. For a person the log shows launching
  Power Apps or authoring flows, the frontline checks propose an F3 licence, which carries both, not
  Microsoft 365 F1, which has neither, where F3 costs less than the current licence. The F3-to-F1
  check puts that move forward for review, booking nothing. The guest review names a Power Apps
  launch or flow the log shows and asks which licence supports it; a guest the log shows at work in
  any confirmed kind moves to review where no dependency was found, naming the activity. Where cards
  mention Power Platform use, the note says what the log observed, or that it may not cover every
  environment when none was observed. Only where that absence is measured
  (-PowerPlatformAuditCoverageConfirmed passed, the area read completely and the log seen recording
  it) does the note's Power Platform question narrow to flow runs and model-driven apps, which this
  audit does not read. A positive count changes a card only when the collection loaded; an absence
  keeps every condition of the previous change. Nothing in the audit's Graph calls, permissions or
  collected columns changes.

- **The audit reads Power Apps, Power Automate and Copilot activity per user from the Microsoft
  Purview audit log.** It writes thirteen new columns at the end of the user CSV: six Power Platform
  columns, filled for every account, and seven Copilot columns, filled only for Microsoft 365
  Copilot licence holders. No assessment, card or figure reads them yet; the customer workbook omits
  them. In the count columns a blank cell means not read, and an observed count is always written.
  Power Apps Last Launch and Copilot Hosts are filled only beside a positive count. Copilot Prompts
  is 0 only when, besides the conditions in the next sentence, the account had Copilot interactions
  and every one of them was identified as Microsoft 365 Copilot and carried prompt metadata;
  otherwise a zero stays blank. A 0 is a measured zero, written only when audit ingestion is on, the
  area was read in full, the log was seen recording it, and the operator passed
  -PowerPlatformAuditCoverageConfirmed, saying the customer confirmed every relevant production
  environment logs to Purview for the audit window. A run that runs out of its -AuditLogWaitMinutes
  (15 by default) keeps the newest weeks and reads the rest as not read, never as zero. It needs
  one new read-only application permission, AuditLogsQuery.Read.All; existing setups re-run the
  setup script to grant it. Only counts, dates and host names are kept per user; file names, URLs,
  message content and raw audit records are not kept, logged or exported. Known limit: until a
  tenant's first live run confirms the operation names and the search-status permission, do not pass
  -PowerPlatformAuditCoverageConfirmed there; that first run is tools/Invoke-AuditLogProbe.ps1,
  which the tenant owner runs once. The probe prints counts and Microsoft's own operation and host
  labels, and nothing that identifies the tenant or a person; it does not change the tenant's report
  privacy setting.

- **The Purview Suite FLW is Microsoft 365 F5 Compliance under a new name, so the audit now counts
  it as carrying Exchange Online Archiving and withdraws its unsupported EUR 6.00 price.** Before,
  the audit's catalogue treated the Purview Suite FLW as a separate product with no archive and a
  list price of EUR 6.00 a month that no Microsoft page supports. Microsoft's Modern Work Plan
  Comparison for enterprise, published 1 October 2026, lists the Purview Suite FLW where Microsoft
  365 F5 Compliance stood, and Microsoft's Purview service description carries only the new name.
  Microsoft's plan list for F5 Compliance includes Exchange Online Archiving, so the audit now
  treats the suite as it treats F5 Compliance: wherever a held F5 Compliance keeps a mailbox's
  archive, a held Purview Suite FLW does too. The room assessment keeps it with its Microsoft 365 F3
  base; the guest review prices a replacement that includes the archive before handing it back; the
  inactive-mailbox, storage and Kiosk cards read its archive; and a standalone Exchange Online
  Archiving add-on held beside it is reported as included in it (EUR 31.20 a year). The price is
  withdrawn: the part number the catalogue gave the suite appears on no Microsoft page (the
  product's real identifier is F5 Compliance's), so a licence under that part number is now reported
  as paid at an unknown price, and the run's pricing-gap warning names it. On an account holding it,
  no duplicate card names the Purview Suite FLW as the redundant licence, because an unpriced
  licence is never put forward. Whole-account figures (disabled, dormant, never-signed-in,
  forwarding, legacy-protocol, guest, shared-mailbox and room cards) no longer include EUR 72.00 a
  year for it. Where the guest review books no figure on a guest holding it, because the replacement
  it prices costs more than the account's known cost, the F3-to-F1 review (EUR 76.32 a year, Review)
  and the OneDrive Kiosk notice appear beside that guest, as they do beside any licence without a
  price. Microsoft 365 F5 Compliance keeps its name in the audit, because Microsoft's licensing
  reference still lists the part number under that name. None of the 40 real audit runs holds the
  Purview Suite FLW part number, so no delivered assessment changes. Verified at release scale, the
  full suite passed 10,599 tests across 73 files with zero failures and two skips; the previous
  version recorded 10,589 across 73 files, so 10 tests are new. A seat sweep against the previous
  version on 223,288 synthetic seats (two new licence stacks: the Purview Suite FLW on Microsoft 365
  F3 alone and beside an Exchange Online Archiving add-on) passed, differing on 6,916 seats, all
  holding the Purview Suite FLW. 4,040 rows are lower, by EUR 289,647.84 in total, because the
  withdrawn EUR 72.00 a year is no longer in the whole-account figures and the room assessment keeps
  the suite for its archive. 516 rows are higher, by EUR 15,220.80, because a standalone Exchange
  Online Archiving add-on beside the suite is now reported as included in it (EUR 31.20 a year) and
  guest rows are no longer netted off by it. No row is above the account's cost, and there are no
  errors.

- **The Microsoft Purview Suite is no longer reported as included in a frontline compliance add-on
  or in Enterprise Mobility + Security E5.** Before, the Microsoft Purview Suite (formerly
  Microsoft 365 E5 Compliance, EUR 10.40 a month) was reported as a duplicate "included in"
  Microsoft 365 F5 Compliance (EUR 7.40 a month), F5 Security + Compliance and Security and
  Compliance for Firstline Workers, and as "fully covered by" Enterprise Mobility + Security
  (EMS E5). Each of those cards booked EUR 124.80 a year at High confidence. None of those licences
  includes the suite: Microsoft's own service-plan lists show the suite and F5 Compliance each carry
  plans the other lacks, and EMS E5 carries two of the suite's 23 plans (Defender for Cloud Apps and
  Azure Information Protection Premium P2). Now those cards no longer appear. The same mechanism reported the Purview Suite (FLW) as included
  in F5 Compliance (EUR 72.00 a year), the second known limit of v0.9.230. Nothing is claimed
  between the two now (the Purview Suite FLW is Microsoft 365 F5 Compliance renamed: the entry
  above). The Purview Suite FLW and the Purview Suite for Business beside EMS E5 no longer
  produce a card either. Also no
  longer booked, by design: F5 Compliance beside Security and Compliance for Firstline Workers
  (Microsoft's plan list for that add-on lacks four of F5 Compliance's plans), EUR 88.80 a year
  before. Unchanged and still reported: beside Microsoft 365 E5, which includes every plan of the
  suite, the Purview Suite (EUR 124.80), the Purview Suite for Business (EUR 72.00), F5 Compliance
  (EUR 88.80) and F5 Security + Compliance (EUR 144.00) are
  still reported as included; F5 Compliance beside F5 Security + Compliance, which carries all of F5
  Compliance's plans, still books EUR 88.80. Where one of the withdrawn cards had been netted off a
  later finding on the same account (the guest review, the forwarding-mailbox conversion, the
  legacy-protocol replacement and the room assessment), that finding now books its full figure; the
  account total does not rise. None of the 40 real audit runs holds any of the licences named here,
  or EMS E5, so no delivered assessment changes. Verified at release scale, the full suite passed
  10,589 tests across 73 files with zero failures and two skips; the previous version recorded
  10,543 across 72 files, so 46 tests are new. A seat sweep against the previous version on 217,360
  synthetic seats (twelve new licence stacks) differed on 5,974 seats, all on seven licence stacks.
  5,128 duplicate cards were withdrawn and 846 reworded (the Purview Suite for Business beside
  Microsoft 365 E5, same figure). 2,636 rows are lower, by EUR 290,025.60 in total; no row is
  higher, none is above the account's cost, and there are no errors. A second sweep on four stacks
  added after review (F5 Security + Compliance, and Security and Compliance for Firstline Workers,
  each beside the Purview Suite (FLW) and the Purview Suite for Business; 3,952 seats) withdrew
  3,408 duplicate cards of EUR 72.00 that no Microsoft page supports either, with 1,744 rows lower
  by EUR 125,568.00 in total and no row higher. Every other seat books the same money as before.
- **The Copilot reclaim now stands down beside a booked shared-mailbox removal, so the Copilot
  licence is booked once.** Before, on a shared mailbox that held a Microsoft 365 Copilot licence,
  had no mail and no workload activity, and already had its licence removal booked by the
  shared-mailbox assessment, the Copilot reclaim booked the Copilot annual cost a second time beside
  that removal. Where the removal was the whole account, the Savings Breakdown added up to more than
  the account's cost. Where the removal was the swap that keeps a Defender for Office 365 P1 add-on,
  the two figures were added together and capped at the account's cost, which wiped out the Defender
  remainder the swap had promised to leave. Now the removal books the licence once and the Copilot
  reclaim stands down, because a shared mailbox cannot use Copilot. The stand-down is savings-aware:
  where the shared-mailbox assessment keeps the licence and books nothing (a litigation hold, a
  mailbox over 50 GB, an active archive, or a mailbox size that was not measured), the Copilot
  reclaim still appears. The information cards are unchanged: Copilot active, Copilot watchlist,
  Copilot prerequisite missing, the Teams Premium overlap review, Security Copilot and Copilot
  Studio appear as before. On a synthetic seat with Business Premium and Copilot Business at
  EUR 458.52 a year, the removal books EUR 458.52 for the whole account, or EUR 437.76 beside
  Defender for Office 365 scope; before, the reclaim added EUR 229.32 beside it. No delivered
  assessment was affected: none of the 1,431 shared-mailbox rows across 49 real runs held a Copilot
  licence with no activity. Verified at release scale, the full suite passed 10,543 tests across 72
  files with zero failures and two skips; the previous version recorded 10,536, so 7 tests are new.
  A seat sweep against the previous version on 201,552 synthetic seats differed on 16 seats, all of
  them an idle shared mailbox holding Copilot Business, with or without Teams Premium beside it. On
  those seats the Copilot reclaim card is gone, and 8 rows are lower by exactly EUR 20.76 each, the
  Defender for Office 365 remainder the swap had promised to leave (EUR 166.08 in total). The other
  8 rows keep their figure and lose only the double count in their Savings Breakdown. No row is
  higher, none is above the account's cost, and there are no errors. Every other seat books the same
  money as before.
- **Six calling-plan licences are now recognised, and the country zone 1 pay-as-you-go plan is
  reported as unused on an account with zero PSTN calls.** Before, a Teams Phone holder beside one
  of them was told "no Microsoft Calling Plan detected", and none of them was ever reported as
  unused. The six are Microsoft Teams Calling Plan pay-as-you-go (country zone 1) and its US
  spelling, Microsoft Teams Domestic Calling Plan (240 min), Microsoft 365 Domestic Calling Plan
  (120 minutes) - US, TELSTRA Calling for O365 and the Skype for Business PSTN Usage Calling Plan.
  The country zone 1 pay-as-you-go fee (EUR 1.73 a month) is reported as unused on an account with
  zero PSTN calls in the call log, at EUR 20.76 a year with High confidence, exactly as the other
  priced calling plans are. Without the call log the card books nothing, at Review, as it already
  does for every calling plan. A pay-as-you-go calling plan grants a phone number and no calling
  minutes. On a Teams Phone account holding a pay-as-you-go plan without Communications Credits, the
  Teams Phone review now says so: the plan is named, the account has no outbound calling route on
  it, and the reader is asked whether Communications Credits are needed, or whether Direct Routing,
  Operator Connect or Teams Phone Mobile carries the calls. Beside Communications Credits or a plan
  with minutes, the pay-as-you-go plan counts as a calling plan, as before. This review books
  nothing. Communications Credits and the Skype for Business PSTN Usage Calling Plan are consumption
  billing: nothing is charged while idle, and neither is ever reported as unused. A calling plan
  with no list price on file (the 240-minute plan, the 120-minute US plan, the TELSTRA plan, the US
  pay-as-you-go plan and the two GCC plans) is now reported on an account with zero calls as a
  review item with no figure, naming the plan and that no list price is on file. Before, such a plan
  was not mentioned at all. The 240-minute and 120-minute domestic plans are not proposed as
  step-down targets from the 1,200-minute or international plan, because the call log counts calls,
  not minutes. On a room or equipment account, a calling plan among the six is treated as permitted
  beside Teams Rooms and is no longer counted as a saving. The note that a standalone Teams add-on
  needs a Teams-capable base now covers the pay-as-you-go plan as well. Verified at release scale:
  10,536 tests across 72 files (0 failed, 2 skipped). In the seat sweep of 203,840 synthetic seats
  against the previous release, 372 rows are higher by exactly EUR 20.76 each (the country zone 1
  pay-as-you-go fee reported as unused on an account with zero calls) and 64 room rows are lower by
  EUR 20.76 each (a calling plan on a room is no longer counted as a saving), every one on a seat
  holding one of the six plans, and no other seat in the sweep changed. No run to date holds any of
  the six plans, so existing assessments do not change.
- **Retired licences show the month they were withdrawn from sale.** On the heatmap's Licenses &
  Subscriptions tab, a licence Microsoft no longer sells carries a "Retired MM/YYYY" chip beside the
  Tenant subscription and Trial chips, with the footnote "Retired: a licence Microsoft stopped
  selling in the month shown.", shown only when the tenant holds such a licence. Three licences
  carry the month today: Teams Rooms Standard and Teams Rooms Premium (09/2022) and the legacy
  Dynamics 365 for Marketing user licence (09/2023). The SKU inventory CSV and the workbook's SKU
  Inventory sheet gain a last column, Retired, with the withdrawal date or blank. The executive
  summary row for accounts holding the legacy Marketing user licence, and its line in the text
  summary and the Word report, now name the month it was withdrawn from sale ("retired 09/2023")
  beside the existing renewal note. The dates live in the licence catalogue: a report from an older
  catalogue or inventory file shows no chip and reads exactly as before. No assessment, cost or
  saving changes. Gated on 10,510 tests across 71 files (0 failed, 2 skipped).
- **A whole-account removal that rests on sign-in evidence alone now includes the account's Dynamics
  365 app licences in its figure.** A removal card for an account that has never signed in, is
  dormant, is a dormant admin or is disabled now counts its priced Dynamics 365 app licences in its
  figure, because an account that shows no sign-in is not using any of them. On a disabled account
  those cards are the standard removal, the review card shown when Exchange Online data was not
  available and the inactive-mailbox conversion offered on a litigation hold. Each card says so in
  one sentence: "The account also holds N Dynamics 365 licence(s) (EUR X/yr), included in this
  figure because the account shows no sign-in on record." The last clause reads "because the account
  shows no recent interactive sign-in" on dormant cards and "because the account is disabled" on
  disabled ones. Every other assessment keeps the earlier rule. Cards that rest on activity evidence
  (no Microsoft 365 workload activity, a forwarding mailbox or a legacy-protocol service account),
  and the automation account, shared-mailbox conversion, stale sign-in, admin review and guest
  review cards, still count the Dynamics licence in the spend, leave it out of their figures and say
  so. A card whose figure the audit withholds because telephony use could not be measured (a Teams
  Phone or calling-plan licence while the call record could not be collected) keeps the earlier
  sentence and claims nothing. When another assessment on the same account has already booked the
  licence this way, a card that leaves it out (the guest review first of all) now says it is already
  included in the whole-account removal the other assessment books, and is not counted again,
  instead of "not in this figure". The account's Estimated Annual Savings (EUR) rises by the
  licences' yearly price, and the ceiling on its booked savings rises by exactly that amount and no
  more. A new per-user column, Unassessed Licence Claimed (EUR), shows what a sign-in-based removal
  booked on the account (blank or 0 elsewhere). The executive summary's Spend group gains a row,
  "Dynamics 365 app licences booked for removal: M account(s)", with the amount, and the Dynamics
  row's label adds ", of which EUR Y/yr on M disabled, dormant or never-signed-in account(s) is
  booked for removal". The text summary's SPEND COUNTED, NOT ASSESSED block carries the same line
  and a note, the Word report's "Spend Counted, Not Assessed" section names the booked amount as the
  one exception to "not savings", and the heatmap's spend tooltip says how much of the Dynamics
  amount is booked for removal. Total Annual M365 Spend does not move, because the licence was
  already counted there. The amount reaches Estimated Optimization Potential through the account's
  own row, so the reconciliation (Tier 1 + Tier 2 + Other savings + Unassigned pool + Tenant
  right-sizing) still adds up exactly. A later assessment that stands down beside a booked
  whole-account removal treats the Dynamics licence as claimed too, so nothing books it twice. A
  removal that waits on a litigation hold keeps its figure at Review, as before, with the Dynamics
  licence inside it. Measured against the previous version over 199,920 synthetic seats: 592 rows
  higher, each by exactly EUR 1,092.00 (Sales Enterprise), none lower, none above the account's cost
  plus the claimed amount, no errors, and four compliance cost figures on a guest holding only a
  Dynamics licence fell to 0, because the removal booked there already stands that cost down. Gated
  on 10,485 tests across 71 files (0 failed, 2 skipped).

- **Dynamics 365 app licences and tenant-level subscriptions are now priced and counted in the
  spend, and never assessed.** They were shown as "unknown price" or left out of every total. No
  assessment books them, calls them paid or counts them in a saving, because the audit collects no
  usage for them and cannot judge them. It now shows what they cost. Dynamics 365 app licences
  assigned to users -- Business Central Essentials (EUR 69.30), Business Central Team Members
  (EUR 6.90) and Sales Enterprise (EUR 91.00), all per user per month, and the legacy Marketing user
  licence (EUR 0.00) -- are kept out of the account's Annual License Cost, the figure every
  assessment books against, and shown in a new per-user column, Unassessed Licence Cost (EUR), whose
  total joins Total Annual M365 Spend. A duplicate-licence finding beside one of them is now
  confident rather than hedged, at the same amount, because the licence's price is known.
  Tenant-level subscriptions, bought for the tenant and not assigned to a person, are priced at list
  price x 12 x the units bought: extra file storage (EUR 0.18 per GB, was EUR 0.16), Dataverse file
  capacity (EUR 1.73 per GB) and database capacity (EUR 34.70 per GB), both previously read as free,
  and the Customer Insights plan (EUR 1,473.00) and attach (EUR 866.50) per tenant. They are counted
  in the spend, never placed in the unassigned-licence pool and never added to any person's cost.
  Three subscriptions that already had a price -- the Copilot Studio tenant licence, the Power
  Automate per-process plan and a Windows 365 shared-use Cloud PC pool -- were counted in no total
  before and are now in the spend too. The executive summary gains a Spend group outside the savings
  reconciliation: a row per priced tenant-level subscription and their total, a row for the Dynamics
  365 app licences with the number of accounts holding them, and a count-only row for a tenant-level
  subscription with no list price. The savings headline and its subtotals (Tier 1 + Tier 2 + Other
  savings + Unassigned pool + Tenant right-sizing) are unchanged and still add up exactly; the
  headline's percentage of spend now has the whole bill underneath it, so it reads lower on a tenant
  that holds these licences. The text summary carries the same figures in a block headed "SPEND
  COUNTED, NOT ASSESSED", the Word report renders it, the heatmap's spend KPI includes the amounts
  and names them in its tooltip (when a run's executive summary is missing, the dashboard's fallback sums the
  per-user columns and cannot see the tenant-level amounts), and the licence inventory shows each tenant-level
  subscription's
  annual cost instead of an "unknown price" line. Accounts holding the legacy Dynamics 365 Marketing
  user licence, which Microsoft stopped renewing in September 2025, are counted on a tenant row of
  their own as a renewal question, never as a saving. On an account that holds a Dynamics 365 app
  licence, every assessment that adds up its licences leaves those licences out of its figure and
  says so in one sentence: "The account also holds N Dynamics 365 licence(s) (EUR X/yr) that this
  audit counts in spend and does not assess, so they are not in this figure." An account whose only
  licence is a Dynamics 365 licence is no longer described as holding free licences only or as
  carrying no financial impact. On an account with no Microsoft 365 cost of its own, the sentence
  ends "so no figure is quoted for it" (or "for them"), since its card carries no figure to be out
  of. Thirteen assessments changed their wording this way; their money did not move, except where a
  licence of unknown price had been read as possibly granting a mailbox (see below). The heatmap's
  Licenses & Subscriptions tab names a tenant subscription: its row carries a "Tenant subscription"
  mark, shows the units bought instead of assigned seats, with no availability or utilisation, and
  gives its annual cost on those units. The "paid seats in use" headline above the table no longer
  counts those units as seats, and the Unassigned Licenses tile's detail and guide say such
  subscriptions are never listed there and are counted in the spend. Two assessment outcomes move by
  design. A disabled shared mailbox holding a Dynamics 365 licence is now a confident finding rather
  than a hedged one, because the licence's price is known. A guest holding a Dynamics 365 licence
  beside an Enterprise Mobility + Security or Teams Rooms Pro licence (neither grants a mailbox) is
  now assessed as the same guest without the Dynamics licence: the earlier hedged figure read the
  unpriced licence as one that might grant the mailbox. Measured against the previous version across
  199,920 synthetic seats before release: 528 rows lower by exactly EUR 1.92 each (the storage price
  leaving a seat's cost), 438 rows higher (guests holding a Dynamics 365 licence beside a licence
  that grants no mailbox, each now equal to the same guest without it), none above the account's
  cost, and no errors. Every other seat holding a Dynamics 365 or tenant-level licence books the
  same money as before. Gated on 10,346 tests across 71 files (0 failed, 2 skipped).

- **The executive summary's headline now includes the Teams Rooms saving.** Estimated Optimization
  Potential counts the rooms on a paid Teams Rooms Pro licence that could use the free Teams Rooms
  Basic licence (free for up to 25 certified devices per tenant). Before, that saving sat on its
  own tenant row and in no total. The headline is now user rows, unassigned licences and Teams
  Rooms, and the subtotals, including a new "tenant right-sizing" total, add up to it exactly.
  Every deliverable that shows or rebuilds the headline agrees to the cent: the executive summary
  (CSV and text), the heatmap, the remediation plan and proposal, the Word report and the
  workbook's executive sheet. The new Phase 2 remediation action lists licences, not people, so no
  user count moves. A room's saving is the average price of the priced Pro rooms only. A room on a
  retired Teams Rooms Standard or Premium licence (both withdrawn from sale on 2022-09-01) with no
  list price is counted among the rooms that can move to Basic but never in the amount, and the
  summary says so on its row. A tenant whose Pro rooms are all unpriced sees the room count and no
  amount. Teams Rooms Basic devices "without Audio Conferencing" count against the same 25 free
  Basic slots. No per-user assessment changed, so no account's row moves, and no room assessment
  books a room's own Teams Rooms Pro cost, so nothing is counted twice. Of the 37 runs to date, 21
  hold a Teams Rooms Pro licence and would show the new headline term; none holds a retired
  Standard or Premium room licence. No synthetic seat sweep applies, since the change touches
  tenant-level totals rather than per-user cards.
  Gated on 10,030 tests across 69 files (0 failed, 2 skipped).

- **Licences with no list price on file now carry one, and more licences read as free.** 23 licences
  now carry the approved retail price (EUR excluding VAT, annual commitment, annual payment), among
  them Microsoft 365 E7 (91.92) and Agent 365 (13.00). Each priced licence adds its cost to the
  account's annual figure and is counted by every removal and right-size assessment. Ten licences
  now read as free with an explicit 0.00 row: Business Apps, Microsoft 365 E3 Extra Features, the E5
  suite components, Microsoft 365 Lighthouse, the Copilot Studio user licence, the two
  Sustainability user licences, Rights Management Service Basic, Microsoft Business Center and Teams
  Rooms Basic without Audio Conferencing. A free licence beside an identity licence no longer stops
  the account reading as identity-only. The Entra Suite Step-Up for Entra ID P2 (7.80, replacing a
  0.00 placeholder) counts as a paid identity licence, and the Entra ID P2 downgrade keeps the P2 it
  requires. Teams Premium (8.70 for the current part number and its departmental spelling) has one
  claimant per seat whichever part number it carries: the shelfware assessment claims an idle seat
  first, and the Copilot overlap assessment stands down on it and also beside a booked
  shared-mailbox removal (before this change the overlap assessment booked the licence a second
  time, EUR 104.40 on top of that removal). The executive summary's Teams Rooms row counts Teams
  Rooms Pro without Audio Conferencing at 34.70 and Basic rooms without it against the 25 free Basic
  slots. Ten product names from Microsoft's licensing list join the catalogue, and the introductory
  Teams Premium part number is named "Microsoft Teams Premium Introductory Pricing". Tenant
  subscriptions are not priced per user, so the three Customer Insights offers stay unpriced: a
  per-tenant figure would book the whole subscription on one holder's removal card. Known limits:
  Microsoft 365 E7 is priced but not modelled, so an E7-only account can still receive
  conditional-access and Intune compliance findings that E7 covers (no run to date holds one); the
  departmental Power BI and Project spellings are priced but not read by the Power BI and Project
  assessments; and a Power BI author whose other licences are all free now receives the
  unlicensed-consumer compliance finding, correctly, since none of those licences carries Power BI
  Pro. Measured across 193,060 synthetic seats before release, against the code before this change:
  10,572 seats differ; the annual cost rises on 9,800 seats (EUR 2,376,931.20 in total); 6,708 rows
  book more (EUR 1,356,156.48 in total) and 392 rows book less (EUR 12,841.92, the P2 downgrade
  beside the Step-Up); 4,032 cards are added, 2,746 withdrawn and 7,592 reworded or re-figured. Of
  the 37 runs to date, 20 hold at least one newly priced licence and 17 hold a newly free one
  (Rights Management Service Basic in 17). Gated on 9,961 tests across 69 files (0 failed, 2
  skipped).

- **Four more places now read an unpriced trial or free licence as free.** A trial beside an
  identity licence no longer stops the account reading as identity-only. The no-activity assessment
  no longer puts that licence forward on the account, while the never-signed-in and dormant-account
  assessments still put it forward on the sign-in basis and say the account holds only
  identity-class paid licences, naming only the identity licence. The usage observations on a PIM
  holder stand down in the same way. An account holding only a trial gets no no-activity card. The
  never-signed-in and dormant shared-mailbox conversion cards no longer count a trial among the
  "licences with no price on record". A Teams Phone resource account beside a trial still reads
  as a resource account. Unchanged by design: the unattended-licence review's list of free add-ons
  (an explicit list plus a 0.00 price row), and the Power BI entitlement read, which answers
  "unknown" rather than "no" for an unpriced trial. The Entra ID P2 downgrade now stands down
  beside a duplicate-licence reclaim that already claims the same P2 (Entra Suite beside a standalone
  P2 booked EUR 142.44 on a EUR 109.68 licence). None of the 37 runs to date holds a trial without a
  0.00 price row, nor Entra Suite beside a standalone P2, so no real account changes today.
  Measured across 179,340 synthetic seats before release, against the code before this change: 12 rows book more (EUR 1,008.48 in total -- the P2
  downgrade or the duplicate reclaim that the no-activity card used to stand down, the figures the
  code already books beside a licence with a 0.00 price row) and 780 rows book less (EUR 25,552.80,
  the Entra Suite double claim); 852 cards are withdrawn, 20 added and 76 reworded. Gated on 9,924
  tests across 68 files (0 failed, 2 skipped).

- **A confirmed litigation hold no longer stands down the later assessments that leave the
  mailbox plan alone, and informational cards stand down beside a booked removal or replacement of
  the whole licence.** The dormant-account, never-signed-in and forwarding-mailbox assessments on
  such a mailbox still put the whole licence forward for removal at Review, since the removal waits
  on the hold. Before this change every later assessment on the same account stood down; now one
  whose change leaves the mailbox plan and archive untouched stays visible beside it: a duplicate
  licence, an idle add-on, a Teams, phone, Copilot, Cloud PC, Power BI, Visio, Windows, Entra or
  Defender licence, a suite consolidation, or a redundant archive add-on beside Exchange Online
  Plan 2. Assessments that change the mailbox plan (E3 to E1, Business Premium to Standard, Kiosk,
  standalone Exchange, F3 to F1, or an F-series stack folded into E3 or Business Premium) still stand
  down, and an unverified hold, with no Exchange data
  for the account, changes nothing. The row totals do not move, but the per-user Savings Breakdown
  can now list more than the licence cost on such an account; for example, a redundant archive
  add-on beside Exchange Online Plan 2 books EUR 31.20 beside the held removal. Beside an
  assessment that already puts the whole licence forward for removal or replacement (a guest
  review, a legacy-protocol replacement, a Mail Contact conversion, a shared-mailbox removal, a
  premium-suite downgrade, or a dormant-account, never-signed-in or no-activity removal), these
  informational cards no longer render: compliance coverage review, mailbox and archive storage
  warnings, Intune shelfware, OneDrive Kiosk risk, SharePoint underutilization, stale app
  activation, never activated, unattended licence review, standalone Apps review, usage
  observations and Purview underutilization. The Intune shelfware card also no longer renders
  beside a dormant or never-signed-in removal. The Windows licence review keeps one caveat beside
  such a route: a VDA-channel or Windows Enterprise E5 licence with no Windows activation may serve
  an on-premises virtual desktop that no report shows, so the card says the route would remove that
  licence and asks the reader to verify before acting; it states no figure. The Defender Suite
  consolidation no longer renders beside a booked move of an inactive account to Office 365 E1,
  because the suite needs the Microsoft 365 E3 base that move replaces; it still renders beside the
  Cloud PC right-size, which keeps an E3 base, and beside a right-size that is blocked. Known and
  not changed: on a held mailbox a no-activity removal still makes its later cards stand down, and
  the Intune enrollment-gap compliance cost still books beside a booked route. Measured across
  173,460 synthetic seats before release, against the code before this change: no row books more or
  less; 42,464 cards are withdrawn, 3,528 are added and 418 are reworded; 2,174 seats show a
  per-user Savings Breakdown above the licence cost, all on held mailboxes, while the row total is
  unchanged. On the held-mailbox cases measured, 2,466 later cards are newly booked and 224 are
  shown at zero. Gated on 9,843 tests across 67 files (0 failed, 2 skipped).

- Text only: no figure, tier or confidence changes, and the Never Signed In card names licences with
  no list price where it said "No financial impact", counting no saving for them (that sentence
  stays for licences recognised as free). Three more disabled-account cards (litigation hold,
  unverified Exchange Online, Defender-scoped shared mailbox) now name such licences too, as two did
  already. On the forward-only mailbox, Visio Plan 1, low Exchange, low Teams and Exchange Plan 2
  cards a zero count no longer reads as low: they say nothing was sent, received, viewed or recorded
  in the report period, and the forward-only and Visio Plan 1 cards say the report holds no row when
  it has none; positive counts keep their words. Known and not changed: the forward-only mailbox
  card still books its saving when the email activity report has no row for the mailbox (filed for
  an owner decision). Measured across 168,504 synthetic seats: 5,032 change wording, no figure
  moves. Gated on 9,469 tests across 65 files (0 failed, 2 skipped).

- On a licensed guest with a Power BI activity log, the Power BI Pro reclaim (the checks that put a
  standalone Power BI Pro forward because its holder only views content, or shows no activity) was
  put forward beside a guest review that already books handing back the whole licence stack, the
  Power BI Pro included. Example: a guest with a mailbox on Microsoft 365 E3 + Power BI Pro read
  579.24 + 145.20 on a 621.24 stack; the row came to 621.24 where the guest review's own figure is
  579.24, and it now reads 579.24. The reclaim stands down only where the guest review books a
  saving; beside one that books nothing, it stays. Measured across 162,840 synthetic seats: 12
  seats change, 8 book less (-336.00), none more. Gated on 9,198 tests across 62 files (0 failed, 2
  skipped).

- On a licence with no price above zero, free means an explicit 0.00 price row, a trial or free
  marker in the part number (`_TRIAL` or `vTrial`, or a closing `_VIRAL` or `_FREE`), or Microsoft's
  product name saying Trial, Free or Viral (for example Microsoft Teams Trial, Business Apps
  (free)). Any other licence with no price is read as paid at an unknown price. Where the
  disabled-account card read "free SKU only" for an account holding a paid licence with no list
  price, it now names that licence and books nothing for it, and the guest review's free card names
  such a licence instead of calling the assignment free. By owner ruling, an unpriced trial counts
  as free in what a card claims and cannot keep a paid licence in a figure: guests with a mailbox
  holding, for example, Windows 10/11 Enterprise E3 beside an unpriced trial are now put forward for
  removal at the licences' full cost, as already happened beside a licence with an explicit 0.00
  row. The duplicate-licence finding puts a duplicate forward for review, at the same figure, beside
  a named licence the catalogue holds no data for, but not beside a trial or free licence (as
  defined above); on a disabled shared mailbox with an archive, where nothing it holds is read as
  licensing the archive, its archive card now names a licence the catalogue holds no data for (a
  trial included) and says, at Review, that whether removing it would disable the archive could
  not be confirmed. Known limits: some free licences carry no marker and read as paid until they
  get a 0.00 price row; a few other checks still read an unpriced trial as paid; and the
  never-signed-in card still says "No financial impact" where no licence on the account has a
  list price (follow-ups). Measured across 159,300 synthetic seats: 2,968 change, 408 book more
  (+21,187.20), none less. Gated on 9,173 tests across 62 files (0 failed, 2 skipped).

- Microsoft's current Teams Premium licence (`M365_TEAMS_PREMIUM`) is recognised by the
  Teams-unbundling, Exchange-only and Copilot findings and by the licence right-sizing view; it is
  not priced yet, so no booked figure moves (148,072 synthetic seats: 912 change, none books more
  or less). The right-sizing view no longer counts the step to a no-Teams licence for such an
  account, so its opportunity drops by an amount that depends on the licence and how the account
  uses it -- EUR 38.88 a year on a Microsoft 365 E3 seat that uses the desktop apps, between
  EUR 11.64 and EUR 93.48 a year on the licences measured. The new
  `tools/Update-SkuFriendlyNames.ps1` adds the part numbers Microsoft's licensing list carries and
  the catalogue lacks, never renames or removes one, and warns about every addition without a
  price row.

- The Power BI Premium Per User, Visio and Defender add-on findings no longer count licences another assessment
  already removes or replaces: on a licensed guest the Power BI Premium Per User findings and the
  Visio reclaim stand down beside a booked guest review (the account came to its licence cost
  instead of the guest review's route), the Defender add-on consolidation stands down beside a
  dormant-account, never-signed-in or no-activity removal (its Savings Breakdown added past the
  licence), and all three stand down beside a shared mailbox's licence removal, conversion or
  premium-suite downgrade. Measured across 141,912 synthetic seats: 144 book less (-9,218.88), none
  more. Gated on 8,890 tests across 60 files (0 failed, 2 skipped).

- A standalone Power BI Pro beside a Microsoft 365 E5 whose own Power BI Pro is switched off is put
  forward for review, with the instruction to switch the suite's plan back on first, instead of as a
  confirmed duplicate at High: the assessment now recognises that switched-off plan, and counts it
  off only where no other licence still provides Power BI Pro. Beside Premium Per User, the swap to
  its cheaper add-on is no longer offered while the suite's Power BI Pro is off, and the Premium Per
  User activity cards no longer say the account already holds Power BI Pro. Measured across 146,288
  synthetic seats: 48 change, 12 book less (-1,353.60), none more. Gated on 8,865 tests across 60
  files (0 failed, 2 skipped).

- The Exchange Kiosk downgrade names the mail clients the email app usage report observed, instead
  of saying every such mailbox uses Outlook on the web only: a mailbox read through POP3 or SMTP is
  named as such (POP3 adds that Exchange Kiosk supports POP, though not IMAP), and a mailbox with no
  client observed no longer reads as web access. Wording only: across 136,080 synthetic seats 3,336
  Kiosk cards change and none book more or less. Gated on 8,749 tests across 58 files (0 failed, 2
  skipped).

- A forward-only mailbox's Mail Contact conversion is counted once: the forwarding finding counts
  only what the earlier findings leave of the licence (nothing, as a review, beside a dormancy removal),
  and the downgrades and reclaims that would change the same licences stand down beside a booked
  conversion (the first known limit of v0.9.230). No account's total moves, and where the conversion
  books, the Savings Breakdown no longer adds up past the licence. Measured across 141,912 synthetic
  seats: 5,788 change, none book more or less. Gated on 8,831 tests across 58 files (0 failed, 2
  skipped).

- The archive-storage warning says its 50 GB reference applies once other assessments' licence
  changes are made, where the licences assigned today still give the expanded archive. On a
  disabled shared mailbox, a held Exchange Online Archiving add-on whose own archive plan is on is
  kept in the cheaper Exchange Online (Plan 1) option instead of being priced as a purchase, at the
  same figure. Gated on 8,713 tests across 56 files (0 failed, 1 skipped).

- On a licensed guest, the guest review no longer has its saving counted a second time. On a guest
  using POP3, IMAP or SMTP the legacy-protocol finding books nothing beside a booked guest review
  (the third known limit of v0.9.230): it stays as a review of the protocol use and shows its own
  figure for comparison only, and a forwarding guest still comes to its whole licence cost once. The
  Business Premium, Business Standard and Defender add-on consolidations stand down beside a booked
  guest review too. Measured across 136,080 synthetic seats: 1,424 book less (-78,090.72), none
  more. Gated on 8,733 tests across 57 files (0 failed, 2 skipped).

### v0.9.230 -- Switched-off plans are read per licence, archiving is credited to the licences that provide it, and later findings stand down beside the legacy-protocol replacement

- A room that keeps a frontline compliance add-on with its Exchange Online plan also keeps a held
  Microsoft 365 F1, the add-on's licensing prerequisite. The shared-mailbox archive option is
  compared against the mailbox licence it replaces too, and the archive-storage warning names a kept
  add-on whose own archive plan is off. Release notes for the two F5 Compliance archive changes
  below are corrected. Gated on 8,707 tests across 56 files (0 failed, 1 skipped).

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

- **Verified at release scale.** The full suite passed 8,705 tests with zero failures and two skips.
  The sweep over 132,840 synthetic seats against v0.9.229 passed with no row above its licence cost:
  5,894 accounts book more (234,587.28 EUR), 8,860 book less (1,016,498.16 EUR). The three known
  limits are listed in [CHANGELOG.md](CHANGELOG.md).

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
