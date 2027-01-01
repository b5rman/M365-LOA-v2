# M365 License Optimization Assessment

A consultant-led assessment of Microsoft 365 licence use. A read-only run collects usage, sign-in,
licence, mailbox, security and compliance data from a customer's tenant, assesses every licensed
account against 172 checks, and produces the per-user assessments, the executive summary and the
Word and HTML deliverables a consultant reviews with the customer. Every assessment is advisory: it
names the option and the evidence, and the decision stays with the customer.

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
# One-time setup in the customer's tenant (Global Administrator) -- creates the app registration and LOA-Connection.json
& '.\App registration\LOA-App-Registration-Setup.ps1'

# Run the assessment (PowerShell 7.7 or later; output in <script folder>\output)
.\Invoke-M365LOA.ps1

# A 30-day usage window and a different output folder
.\Invoke-M365LOA.ps1 -ReportPeriod D30 -OutputFolder "C:\Assessments"
```

Everything the run needs (modules, permissions, roles) is listed under
[Requirements](#requirements); every parameter under [Usage](#usage).

## What It Does

The run reads Microsoft 365 usage reports, sign-in activity, licence assignments, subscriptions,
mailbox and archive data, admin roles, Conditional Access, Defender for Office 365 and Purview
configuration, call records, Power BI activity and the Purview audit log. It joins everything per
account, evaluates each account against the scenario checks, and writes the results. Nothing in the
tenant is changed, apart from the usage-report privacy setting described under [Notes](#notes).

### Data Sources

| Source | API | Purpose |
|--------|-----|---------|
| Usage reports (11) | Graph v1.0 Reports | Office 365 active users, Microsoft 365 apps, activations, email activity and apps, mailbox usage, Teams activity and devices, OneDrive activity and usage, SharePoint activity: last activity and volumes per service |
| Copilot usage | Graph v1.0 (`copilot/reports`) | Per-user Copilot activity across apps, and the tenant's Copilot user-count trend |
| Users, sign-in activity and licence assignment states | Graph v1.0 | Last interactive and non-interactive sign-in, direct vs group-based assignment |
| Non-interactive sign-in log | Graph beta (`auditLogs/signIns`) | 7-day profile of up to 300 candidate accounts: automation vs a person's device |
| Subscribed SKUs, subscriptions | Graph v1.0 | Tenant licence inventory, expiry dates, trial state |
| Cloud Licensing | Graph beta (`admin/cloudLicensing`) | Allotments, waiting members, assignment errors |
| Groups | Graph v1.0 | Licensing groups and their members |
| Admin and PIM roles | Graph v1.0 | Directory role assignments, eligible and active PIM roles |
| Entra governance | Graph v1.0 | PIM for Groups eligible and time-bound members and owners, who approves PIM activations (Entra roles and PIM-managed groups), access review reviewers and reviewed users, and access package assignments, so the Entra ID P2 to P1 downgrade can see whether an account depends on Entra ID P2 |
| Conditional Access | Graph v1.0 | Which policies cover which accounts, including guests |
| Intune managed devices | Graph v1.0 | Enrolled and stale devices per user |
| Intune app protection | Graph v1.0 and beta | App protection and app configuration policies and who they are assigned to, so a downgrade that removes Intune can see whether app protection without device enrollment depends on it |
| Cloud PC | Graph v1.0 and beta | Provisioned Windows 365 Cloud PCs; remote connection hours over the report's own recent window (not scoped by `-ReportPeriod`) |
| PSTN and Direct Routing calls | Graph v1.0 (`getPstnCalls`, `getDirectRoutingCalls`) | Domestic vs international call volume for calling-plan right-sizing |
| Mailboxes, recipients, archives | Exchange Online | Mailbox type, litigation hold, archive status and size, auto-expanding archive, forwarding |
| Defender for Office 365 policies | Exchange Online | Safe Links, Safe Attachments, anti-phishing and preset-policy coverage per mailbox |
| DLP, sensitivity labels, retention | Security & Compliance PowerShell | Purview capability in use |
| Power BI activity log | Power BI Admin REST (`activityevents`, `capacities`, `groups`) | Author vs viewer per Power BI licence holder, capacity placement, Premium Per User workspace use; capped at 27 days (Microsoft keeps 28) |
| Purview audit log | Graph v1.0 (`security/auditLog/queries`) | Per-user Power Apps launches, flow and agent authoring, Copilot interactions; counts, dates and Copilot host names only |

The audit-log evidence lands in fourteen CSV columns after `Unassessed Licence Claimed (EUR)`.
Several assessments use it as evidence that a person is at work; the customer-facing workbook leaves
the columns out, and the seven `Copilot ...` columns are filled only for accounts that hold a Copilot
licence (`Microsoft First-Party Agent Interactions` is filled for every account).

### Optimization Checks

172 checks across 72 scenario files (including two tenant-level findings), plus compliance cost tracking -- the full catalogue, check by check, is in [SCENARIOS.md](SCENARIOS.md).

| Area | Checks |
|---|---|
| Tier 0 — Unlicensed & Non-Human Accounts | 12 |
| Tier 1 — Quick Wins | 23 |
| Tier 2 — Right-Sizing Opportunities | 45 |
| Activity & Behavioral Analysis | 36 |
| Security & Compliance Coverage | 13 |
| Administrative & Compliance | 13 |
| Dormancy & Automation Detection | 9 |
| Usage Observations (standalone licenses only) | 4 |
| Operational Review | 11 |
| Cloud PC Optimization | 4 |
| Tenant-Level Optimization | 2 |
| **Total** | **172** |

## Requirements

### PowerShell 7.7

**PowerShell 7.7 or later is required** -- install it from Microsoft
([Installing PowerShell on Windows](https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows))
and run with `pwsh`, not Windows PowerShell 5.1 (`powershell.exe` or right-click "Run with PowerShell").
Older PowerShell 7 versions are not supported: on PowerShell 7.7 (.NET 11) a double converts to a decimal
exactly, so a money figure that passes through a double can read differently below it, and the test suite
runs on 7.7 only. The orchestrator, every post-processor in `postprocess\`, `tools\Invoke-AuditLogProbe.ps1`
and `tools\Export-LoaRuntime.ps1` stop before anything runs on an older PowerShell 7, with a message that
names the version found, the version needed and where to get it; under Windows PowerShell 5.1 they stop on
`#Requires -PSEdition Core`.

```powershell
pwsh -File .\Invoke-M365LOA.ps1
```

### PowerShell Modules

| Module | Required | Purpose |
|--------|----------|---------|
| Microsoft.Graph.Authentication | Yes | Graph connection |
| Microsoft.Graph.Users | Yes | User and licence data |
| Microsoft.Graph.Reports | Yes | Usage report downloads |
| Microsoft.Graph.Identity.DirectoryManagement | Yes | SKU inventory, admin roles |
| ExchangeOnlineManagement | Optional | Mailbox, archive, Defender for Office 365 and Purview data; without it those checks are skipped. Version 3.7.2 is recommended: 3.9.x has a known `Connect-IPPSSession` regression and the run warns about it |
| ImportExcel | Optional | The two Excel workbooks; without it they are not written, and every other output still is. Required with `-OutputProfile Secure`, which stops before connecting when it is missing |

If a required module is missing, the run **stops with an error** listing the `Install-Module`
commands to run; install them and run again.

### Node.js and Word

The two Word deliverables are built with Node.js and the `docx` package. Node.js must be on the
path; the first run installs `docx` (exactly version 9.6.1) into the repository's `node_modules`
folder if it is missing, and a run on which that fails ends as incomplete. Microsoft Word is
optional: when it is installed, it refreshes each document's
Table of Contents after generation (see [Notes](#notes)).

### Graph API Permissions

**Existing registrations need renewed admin consent before the next assessment.**
Choose one upgrade route.

- Rerun setup on the existing registration and grant consent. Setup preserves existing permissions and certificates, adds a new certificate and generates a new audit package.
- In the Entra admin center, open the registration's API permissions, add the Microsoft Graph **application** permission `Member.Read.Hidden` and grant admin consent. This route keeps the current certificate and package. The package's `App-Registration-Details.txt` lists permissions at setup time and will still show the old list. The audit uses the connection file and checks the current consent.

Start a fresh session after consent. The assessment can still run without verified access. In that case, hidden groups and groups whose visibility could not be established may have incomplete membership, even if a query returns no members. The audit uses this read permission for groups only. The permission also allows reading hidden administrative unit memberships.

The setup script grants these application permissions. All are read-only except
`ReportSettings.ReadWrite.All`.

| Permission | Required For |
|------------|-------------|
| User.Read.All | User properties and assigned licences |
| Group.Read.All | Licensing group names and members |
| Member.Read.Hidden | Hidden group memberships for assignments and policy scope |
| Organization.Read.All | Subscribed SKUs, subscriptions |
| ReportSettings.ReadWrite.All | Microsoft 365 usage reports hide user names by default; this permission lets the run show real names so usage can be matched to accounts (see [Notes](#notes)) |
| Reports.Read.All | The usage and Copilot reports |
| AuditLog.Read.All | Sign-in activity and the non-interactive sign-in log |
| Directory.Read.All | Required alongside `AuditLog.Read.All` for the non-interactive sign-in log (Graph checks tenant licensing on that call). The sign-in log needs Entra ID P1/P2; without it, or without consent, profiling is skipped and the dormancy and automation assessments keep their hedged wording |
| Policy.Read.All | Conditional Access policies |
| RoleManagement.Read.Directory | Admin and PIM role assignments, and who approves PIM activations of Entra roles |
| PrivilegedEligibilitySchedule.Read.AzureADGroup | PIM for Groups eligible members and owners, read to see whether an account depends on Entra ID P2 before its downgrade to P1 is assessed |
| PrivilegedAssignmentSchedule.Read.AzureADGroup | PIM for Groups time-bound members and owners, for the same check |
| RoleManagementPolicy.Read.AzureADGroup | Who approves PIM for Groups activations, for the same check |
| AccessReview.Read.All | Access review reviewers and reviewed users, for the same check |
| EntitlementManagement.Read.All | Access package assignees, for the same check. Without any of these five the run continues with a warning, but the Entra ID P2 to P1 downgrade (and the Entra Suite consolidation of the same Entra ID P2) books no saving until consent is granted, because the dependency could not be checked. Azure-resource PIM is not read |
| CloudLicensing.Read.All | Trial state, assignment errors, waiting members. A beta preview API: a 403 here does not by itself mean consent failed, and the run continues without it |
| DeviceManagementManagedDevices.Read.All | Intune managed devices |
| DeviceManagementApps.Read.All | Intune app protection and app configuration policies, read to see whether app protection without device enrollment depends on Intune. Without it the run continues with a warning, but the Business Premium to Business Standard, E3 to E1 and Exchange-only downgrade cards book no saving until consent is granted, because the app-protection dependency could not be checked |
| CloudPC.Read.All | Windows 365 Cloud PCs and their usage |
| CallRecords.Read.All | PSTN and Direct Routing call records; the calling-plan checks fall back without it |
| AuditLogsQuery.Read.All | The Purview audit log searches. Counts activity only and keeps no file names, URLs, message content or raw audit records. Without it the collection is skipped with a warning and the audit-log columns stay blank. Microsoft's page for reading a search's status names `ThreatIntelligence.Read.All` instead, which is not requested: a refused status read shows as a warning naming the permission, never as a zero |
| Exchange.ManageAsApp (Office 365 Exchange Online) | Signing in to Exchange Online and Security & Compliance PowerShell as the app |

Existing app registrations pick up a permission added in a later release by running the setup
script again and granting consent.

### Roles and the Fabric setting

Alongside the permissions, the setup script assigns read-only roles. These are role assignments,
not OAuth scopes, so they need no new consent; a re-run leaves existing assignments in place.

| Role or setting | Required For |
|-----------------|-------------|
| View-Only Configuration (Exchange Online) | Defender for Office 365 policy rules and the organisation's archive auto-expansion setting |
| View-Only Recipients (Exchange Online) | Mailbox type, litigation hold and archive status |
| View-Only Retention Management (Security & Compliance) | Purview retention policies. This role exists only in the Security & Compliance role store, so the script grants it through a role group, `M365-LOA Retention Readers`, with the app as a member. Without it retention reads as not measured and the assessments that depend on it keep their hedged wording |
| Security Reader (Entra ID) | Read access to security data |
| Fabric tenant setting "Service principals can access read-only admin APIs", scoped to the `M365-LOA Fabric Admin API` security group | The Power BI activity log. A Fabric administrator enables it in the admin portal; the setup script creates the group and prints the steps. Without it the Power BI activity check is skipped and the SKU-only Power BI checks remain |

## Setup

Authentication is certificate-based only: there is no interactive sign-in and no parameter for
the app identity or certificate. The setup script creates a dedicated app registration with a
certificate and writes `LOA-Connection.json`, which the run finds on its own in one of four places:
the script folder, the current folder, or an `M365-LOA-Audit-Package` folder under either.
`Connection.psm1` stops the run if the file is missing or lacks `ClientId`, `TenantId` or
`CertificateThumbprint`. To use a different app registration or certificate, edit those three
values in the file.

Each setup run writes a timestamped log to a `Logs` folder next to the script; if that folder
cannot be written, the run says so and carries on without a log. The log holds the tenant's own
ids, so it stays on the machine that ran the setup and is not part of the auditor package. The run
ends with a banner that names any permission or role it could not grant or could not confirm;
`App-Registration-Details.txt` in the package has the line for each. The package also holds the
certificate as a password-protected PFX file: use a long, random password when the setup script
asks for it, and send that password by a different channel than the package.

## Usage

```powershell
# Default run: 90-day usage window, dormancy after 30 days without sign-in, output in <script folder>\output
.\Invoke-M365LOA.ps1

# Treat accounts as dormant after 60 days without sign-in, and write to another folder
.\Invoke-M365LOA.ps1 -InactiveSignInDays 60 -OutputFolder "C:\Assessments"

# Without Exchange Online (Graph only) -- also skips Security & Compliance unless -SkipCompliance:$false is passed
.\Invoke-M365LOA.ps1 -SkipEXO

# Compare with a previous run
.\Invoke-M365LOA.ps1 -PriorReportPath "C:\Assessments\M365_LicenseOptimization_20260201.csv"

# Per-user debug logging, no heatmap
.\Invoke-M365LOA.ps1 -VerboseLog -NoHeatmap

# The engagement's final run: close out the tenant privacy setting at the end (restore it and check it)
.\Invoke-M365LOA.ps1 -RestorePrivacySetting
```

### Parameters

| Parameter | Default | Description |
|-----------|---------|-------------|
| `-ReportPeriod` | D90 | Usage window: D7, D30, D90, D180 |
| `-WordStyle` | Classic | Both Word reports use the July text cover, Axiforma, purple headings and shaded tables. Select `Current` for artwork and a table of contents. Secure runs omit Word documents. |
| `-AssessmentTextMode` | Reviewed | Select `Legacy` to retain the original presentation and 127-column CSV. |
| `-OutputFolder` | `<script folder>\output` | Folder for output files (created if missing) |
| `-OutputProfile` | Standard | `Standard` or `Secure`. `Secure` writes a separate run folder with three customer deliverables, prints a concise console and needs the ImportExcel module; see [Standard and Secure output profiles](#standard-and-secure-output-profiles) |
| `-InactiveSignInDays` | 30 | Days without sign-in before an account counts as dormant (1-365) |
| `-SignInMaxConcurrency` | 4 | Simultaneous non-interactive sign-in log queries (1-8). Lower it only if a tenant returns throttling errors on that endpoint; raising it does not help, because Microsoft's rate limit for this data sets the ceiling |
| `-SkipEXO` | Off | Run without Exchange Online (no mailbox type, litigation hold or Defender for Office 365 data) |
| `-SkipArchiveSize` | Off | Skip the archive-size stage. Existing or unknown archives stay blank and marked unmeasured; an archive proven absent stays unmarked |
| `-MaxArchiveMailboxes` | 2000 | Cap on the archive mailboxes to measure. If more are selected, the whole archive-size stage is skipped before any mailbox statistics call |
| `-SkipPbiActivity` | Off | Skip the Power BI activity log. The Power BI activity check is skipped; the SKU-only Power BI checks remain |
| `-SkipAuditLog` | Off | Skip the Purview audit log (Power Apps, Power Automate and Copilot activity). No audit search is submitted and the audit-log columns stay blank (unread) |
| `-AuditLogWaitMinutes` | 90 | Minutes the run may spend reading the audit searches back once the sign-in log stage has finished (1-180). No new request starts after that; a request already running can end later (the Graph SDK's own timeout per call is 5 minutes). What was read is kept; what was not read stays blank, never zero, and a warning names each area not read completely |
| `-AuditLogMaxInFlight` | 40 | Most audit searches submitted at once (1-50). Microsoft's baseline is at least 50 queued or running searches per tenant, shared with other applications |
| `-PowerPlatformAuditCoverageConfirmed` | Off | The consultant's statement that the customer confirmed every relevant production environment logs to Purview for the audit window; get that confirmation before passing it. The run logs the statement. It is necessary, not sufficient, for an absence of activity to count as a measured zero: audit ingestion confirmed on, a complete read, an observed pipeline and a confirmed area are needed too (an area is confirmed only once a probe run has proved its operation names) |
| `-SkipCompliance` | Value of `-SkipEXO` | Skip the Security & Compliance stage (DLP, sensitivity labels, retention) |
| `-VerboseLog` | Off | DEBUG-level logging per user and per scenario |
| `-NoHeatmap` | Off | Skip the heatmap HTML |
| `-RestorePrivacySetting` | Off | Close out the usage-report privacy setting (`displayConcealedNames = true`) when the run completes, or aborts after connecting: it is turned back on if needed and read back. A close-out that cannot be verified fails the run. Use it only on the engagement's final run (see [Notes](#notes)) |
| `-KeepHashedUPNs` | Off | Do not turn user-name hiding off while collecting, for a run where hidden user names are acceptable or required. With `-RestorePrivacySetting` too, nothing is unhidden and the close-out still runs |
| `-PriorReportPath` | (none) | A previous run's main CSV, for the delta file |

**Assessment and remediation text**

New audits use `Reviewed` by default. Use a new output folder to keep prior deliverables intact. The setting controls both Standard and Secure reports. The audit evaluates the same rules and uses the same prices, account totals, target licences and remediation assignments in both modes.

The original CSV fields stay in their existing order, including `Assessment` and `All Tags`. Reviewed mode appends two fields after column 127, `Azure Virtual Desktop Evidence`.

| Column | Contents |
| --- | --- |
| 128 · `Assessment Summary` | A short account overview. Conditions, alternatives and excluded amounts qualify the estimate. |
| 129 · `Assessment Details` | One supporting segment per tagged finding, in its original order, including repeated findings. |

Use the existing numeric columns for totals. Keep the original `Assessment` field for integrations. The dashboard can expand the evidence, and Excel places the two text fields next to each other. A filtered view may show only the applicable details. If an account has an unsupported finding, the summary stays blank and the evidence remains available. Older exports still render without these columns. Both new fields can contain account information and need the same protection as the original assessment. Demo mode is a display aid. Use synthetic data for shareable examples.

The remediation dashboard and Word proposal show checks before actions. When rebuilding these reports separately, pass `-AssessmentTextMode Reviewed` to both `postprocess/M365-RemediationPlan.ps1` and `postprocess/M365-RemediationDoc.ps1`. The two scripts default to Legacy. Progress is keyed to the original run and action. Both Word scripts accept `-WordStyle Classic` (default) or `-WordStyle Current` independently of the assessment wording. Supplying a custom `-LogoPath` selects Current when no style is specified. Both styles run the Word finalisation step. Both documents display headline amounts in whole euros (for example €4.479). The assessment report also shows the reconciliation total to the cent (€4.479,25).

For consumers that require exactly 127 columns, run the audit with `-AssessmentTextMode Legacy`. To render an existing reviewed export with the older presentation, work on a copy in a separate folder, omit the two appended fields and use Legacy for both remediation scripts. No historical export needs to be updated.

**Audit-log options**

- Each run submits one audit search per week of the window for each of the three areas (Power Apps, Power Automate, Copilot): 39 searches for D90, 78 for D180, against the tenant's daily allocation of at least 200 searches in a rolling 24 hours, which every other audit search in the tenant shares. A run that reaches it reads the weeks it could not search as unread, never as zero.
- Do not pass `-PowerPlatformAuditCoverageConfirmed` on a tenant before the probe (`tools/Invoke-AuditLogProbe.ps1`) has confirmed the operation names there. Without the switch no absence can count as a measured zero; with it an absence can (the switch is necessary, not sufficient), and an operation name that is wrong would then show as a measured zero.

### Regenerate an archived assessment

Run the following from the source checkout with PowerShell 7.7 and the normal reporting dependencies. Replace the sample stamp with the exact date and time shared by the audit files.

```powershell
$archive = @{
    SourceFolder = './output'
    RunStamp = '20260721_124546'
    Destination = './output/review'
}
./Invoke-LOAReportRegeneration.ps1 @archive -Mode Reproduce
./Invoke-LOAReportRegeneration.ps1 @archive -Mode Reassess
```

- **Reproduce** is the default. It requires the original remediation HTML and keeps its packages, membership and financial results.
- **Reassess** runs current remediation mapping and subscription eligibility against archived findings. It retains the original account savings and prices. It omits target licensing when historical alternatives cannot be priced reliably.
- Both modes use the matching LicenseOptimization, SkuInventory and ExecutiveSummary CSV files and the OptimizationSummary text file. They read archived data without connecting to the tenant or executing license scenarios. Keep runs in separate folders. An optional `-PresentationFolder` supplies reviewed heatmap wording and, for reproduction, reviewed plan wording with matching results. Older archives may lack evidence for current summaries. The wording source must cover the same accounts as the archived heatmap. When that heatmap is absent, the audit CSV determines which accounts belong in the dashboard.
- Regeneration uses the same Word and Excel defaults as a live audit. Choose `-WordStyle Current` to opt into the newer house template.
- Each result goes into its own folder after validation. Existing results remain available. **Validation** contains the exact reconciliation and file hashes. For otherwise eligible products with a known positive price and unverified billing, reports show the number of unassigned seats and ask for billing confirmation. Products without a confirmed positive price are excluded from this follow-up. Reproduce discloses amounts already counted by the original assessment, including any gaps in price or seat evidence. **Secure** output publishes only the two HTML files and customer workbook. Treat all generated files as customer data.

### Consultant check for Conditional Access references

The separate checkout tool `tools/Invoke-CaReferenceDiagnostic.ps1` checks direct user,
group and role template assignments in enabled, report-only and disabled policies. It
works without previous LOA reports. It does not check effective access or role membership.

```powershell
pwsh -NoProfile -File ./tools/Invoke-CaReferenceDiagnostic.ps1 -CheckOnly
pwsh -NoProfile -File ./tools/Invoke-CaReferenceDiagnostic.ps1 -DevPackage $package -Live
```

The default is offline. For an explicit owner-run scan, set `$package` to an existing
trusted package folder with its certificate-based connection configuration. The command
uses the existing application grants and a separate process. It sends Graph GET requests
only, leaves the reporting privacy setting alone and creates no customer deliverable.
The scan stops scheduling work at 285 seconds. It allows up to 300 seconds overall,
250 logical reads and 100 pages per list. Attempts count tool dispatches, excluding
any retries inside the SDK. A parent process enforces the deadline if an SDK call
blocks. The tool validates continuation links before dispatch and rejects an unexpected
final destination. It cannot prevent or observe every redirect inside the SDK.

Exit 0 means the offline check passed or the requested scan completed, even with
findings. Exit 2 means partial coverage. Exit 1 means a prerequisite, connection or
cleanup could not be verified. An unresolved reference does not establish a deletion.

The console shows an anonymous summary with one next check per shared cause.
Aliases apply only to that scan. The tool cannot attribute directory findings to
account Reviews. No current scenario supplies the necessary structured evidence.
An incomplete scan can leave policy rechecks pending near the request limit.

For private details use `-Live -ShowPrivate` on a trusted, unrecorded local console.
Add `-PolicyAlias P001` to focus on an affected policy and see its original user,
group and role assignment arrays. Confirm the policy key locally each time.
Native output redirection blocks this mode. Transcripts, pipes, host recording
and screenshots can still capture the screen. Keep all output confidential.
The command has no file or clipboard export.

## Output Files

Ranked report sections use a fixed English sort order for ties. Remediation packages keep their phase and exact savings or compliance cost rank, followed by the displayed action title, underlying action and tags. Category tiles use displayed savings, account count, then category name. Word and Excel use the paired heatmap order for tied categories. A blank amount remains distinct from €0. Detailed account exports keep their source order. Regeneration can change timestamps and document metadata even when the displayed order is identical.

The customer workbook wraps the full assessment summary beside the estimate and adjusts row height to fit, up to Excel’s row limit. Select an underlined summary or supporting finding to read it on **Full Findings** when it exceeds the space available. The detailed workbook uses compact account rows and retains long values in their cells. Select a cell to read its full contents in the formula bar.

A full run writes up to 15 files with a timestamp suffix. The orchestrator builds the internal
workbook and then runs the five post-processors itself. Each post-processor is wrapped in
try/catch, so one that fails logs a warning and does not stop the others. This list is the
`Standard` profile; `-OutputProfile Secure` does not produce files 4, 13 and 15 and keeps the
others in a run folder (see
[Standard and Secure output profiles](#standard-and-secure-output-profiles)).

| # | File | Description |
|---|------|-------------|
| 1 | **M365_LicenseOptimization_{ts}.csv** | The per-user assessment data: usage, platform flags, intensity, capability levels, cost, assessment text, `Estimated Annual Savings (EUR)`, `Estimated Compliance Cost (EUR)`, archive size and the audit-log evidence (127 columns in Legacy, 129 in Reviewed) |
| 2 | **M365_ServicePlanDetail_{ts}.csv** | SKU and service plan per user, with provisioning status |
| 3 | **M365_SkuInventory_{ts}.csv** | Tenant licence inventory: friendly names, consumed and available counts, prices, subscription status, expiry dates, the month a licence was withdrawn from sale (`Retired`), and the paid and trial seats where the subscriptions show them (`Seat Split`; only seats shown to be paid enter the unassigned pool) |
| 4 | **M365_OptimizationSummary_{ts}.txt** | Readable summary: tiered savings, cost analysis, assessment distribution, Copilot reclaim pipeline, data collection warnings, and the manual checklist from the rule pack |
| 5 | **M365_ExecutiveSummary_{ts}.csv** | Executive summary rows: Tier 1, Tier 2 and Other savings by category and tier, each tier with its subtotal; a section's line for savings from other findings on review-only accounts and the Other savings total appear when they are not zero (the Tier 2 detail views follow its subtotal and are not added); pool and tenant-level savings; the unassigned seats not counted as paid (`Capacity`, no amount); and product, Copilot, admin, risk, security posture, spend and Cloud PC rows |
| 6 | **M365_LicenseGroups_{ts}.csv** | Entra ID licensing groups with membership type, member count and assigned SKUs |
| 7 | **M365_CopilotTrend_{ts}.csv** | *(when the tenant's Copilot trend report returns rows)* Copilot user-count trend, read by the heatmap |
| 8 | **M365_OptimizationLog_{ts}.log** | The run log |
| 9 | **M365_LicenseOptimization_{ts}.xlsx** | Internal Excel workbook with up to 18 worksheets (see below) |
| 10 | **M365_LicenseDelta_{ts}.csv** | *(with `-PriorReportPath`)* Changes since the previous run: users, cost, assessments, dormancy and Copilot adoption |
| 11 | **M365_OptimizationHeatmap_{ts}.html** | Interactive dashboard with up to 8 tabs: Overview, Assessments by Category, by SKU and by User, License Groups, Workload Usage Matrix, Licenses & Subscriptions (when there is something to show) and Copilot Adoption (when Copilot is present); with a decision framework overlay and a tile legend |
| 12 | **M365_LicenseAssessment_{ts}.xlsx** | Customer-facing Excel workbook: a copy of file 9 in assessment language, with category colours, tabs rebuilt by primary category, zero-cost and informational rows left out of the summary, and the audit-log columns left out |
| 13 | **M365_AssessmentReport_{ts}.docx** | The Word assessment includes an executive financial summary, findings by category, compliance costs and disclaimers |
| 14 | **M365_RemediationPlan_{ts}.html** | Interactive remediation dashboard: a phased work plan (Phase 1 quick wins, Phase 2 verification-gated right-sizing, Phase 3 structural projects) plus a compliance-investment lane, package cards with savings, risk and renewal-deadline chips, per-user drill-down, progress tracking saved in the browser (with export, import and reset), and markers for users in more than one package |
| 15 | **M365_RemediationProposal_{ts}.docx** | Printable remediation proposal in the same template: payback summary, a page per phase with package tables and per-package steps, prerequisites and verification questions, a compliance-investment section, an appendix for savings-bearing findings not yet mapped to a package, and an editable closing page for the next-step quotation |

Both remediation deliverables are pure transforms over the CSVs (built by
`modules/RemediationEngine.psm1` and `remediation/RemediationActions.json`): they regenerate from
any past output folder without connecting to the tenant, and carry no effort-hours or payback
pricing (that is quoted separately as a fixed-price engagement).

### Sharing Deliverables Outside the Engagement

The HTML heatmap (file 11) embeds real display names, UPNs and per-user assessment text and has
no anonymised variant -- do not send it, or a screenshot of it, outside the engagement team. The
remediation plan HTML (file 14) also embeds real data by default, and its in-browser `?demo=1`
view only masks names on screen (the page source is unchanged, so it is not safe to hand over as a
file). Running `postprocess/M365-RemediationPlan.ps1` with `-DemoOutput` writes a second, separate
file with every identifier replaced before the page is written -- that file is the only
deliverable in this pipeline that is safe to share outside the engagement.

#### Excel Worksheets (file 9)

| Sheet | Content |
|-------|---------|
| Executive Summary | Tiered savings, key metrics, unassigned licence inventory |
| User Report | Every account, with conditional formatting |
| Admin Review, Dormant, Stale Sign-In, Disabled Account, Guest Account Review, Shared Mailbox, Automation Account, Never Signed In, Compliance Gap, Unlicensed CA Scope | *(each only when accounts match)* One tab per category, colour-coded |
| Service Plans | SKU and service plan per user |
| SKU Inventory | Tenant licence inventory with prices and expiry highlighting |
| Group Licensing | *(when group-based licensing is in use)* Groups with assigned licences, member counts, disabled plans |
| Cost by Department | Cost per department with a bar chart |
| Assessments | Summary per category with costs and a pie chart |
| Intensity Analysis | *(when usage data is available)* Workload intensity per user (Exchange, Teams, OneDrive, SharePoint) |

## Output Pipeline

The diagram shows the default `Standard` profile; the `Secure` profile is described under
[Standard and Secure output profiles](#standard-and-secure-output-profiles), after the diagram.

```
Invoke-M365LOA.ps1  (orchestrator)
│
├── Stages 1-4  Connection, usage reports, data collection
│
├── Stage 5     CSV and text output  (OutputWriter.psm1 + SummaryEngine.psm1)
│   ├── M365_LicenseOptimization_<ts>.csv
│   ├── M365_SkuInventory_<ts>.csv
│   ├── M365_LicenseGroups_<ts>.csv
│   ├── M365_ServicePlanDetail_<ts>.csv
│   ├── M365_ExecutiveSummary_<ts>.csv
│   ├── M365_CopilotTrend_<ts>.csv           (when trend rows exist)
│   └── M365_OptimizationSummary_<ts>.txt
│
└── Stage 6     Post-processing -- all in the same PowerShell session
    ├── modules/ExcelWriter.psm1              ← data already in memory
    │   └── M365_LicenseOptimization_<ts>.xlsx  (up to 18 sheets)
    │
    │   The five post-processors below are each wrapped in try/catch
    │   (a failure logs a warning and the rest still run)
    │
    ├── postprocess/M365-Heatmap.ps1          ← reads the CSVs
    │   └── M365_OptimizationHeatmap_<ts>.html
    │
    ├── postprocess/M365-SummaryXLS.ps1       ← reads the XLSX → customer-facing copy
    │   └── M365_LicenseAssessment_<ts>.xlsx
    │
    ├── postprocess/M365-AssessmentDoc.ps1    ← reads the .txt, the heatmap and the SKU inventory (calls report/generate-report.js)
    │   └── M365_AssessmentReport_<ts>.docx
    │
    ├── postprocess/M365-RemediationPlan.ps1  ← reads the CSVs → phased remediation dashboard
    │   └── M365_RemediationPlan_<ts>.html
    │
    └── postprocess/M365-RemediationDoc.ps1   ← reads the CSVs (calls report/remediation-doc.js)
        └── M365_RemediationProposal_<ts>.docx

─── Standalone, run by hand ─────────────────────────────────────────────────

postprocess/M365-MakeXLS.ps1 (reads the CSVs → rebuilds the XLSX without a new run)
└── M365_LicenseOptimization_<ts>.xlsx
```

An output folder can hold many runs. Each post-processor, MakeXLS included, builds from one run:
every other input comes from the same run as the chosen report or summary (the same time stamp in
the file name, in the same folder), and a section whose optional file that run did not write is left
out. A missing required file stops the script and names it: a report or summary you pass, the
workbook given with `-SourceXlsx`, and for MakeXLS the executive summary of the newest report. Run
by hand, pick the run with `-ReportCsv` (dashboard and remediation), `-SummaryFile` (Word
assessment) or `-SourceXlsx` (customer Excel); without it the newest file of that kind starts the
report, and MakeXLS always starts from the newest report CSV. A file whose name was changed carries
no time stamp the scripts recognise, so only files you pass explicitly are read with it.

### Standard and Secure output profiles

`Standard` (the default) is the pipeline above. `Secure` creates a run folder with a unique name
under the output folder, holding a `working` folder and a `deliverables` folder:

| File | Standard | Secure |
|------|----------|--------|
| Heatmap dashboard, HTML (file 11; not with `-NoHeatmap`) | Output folder | `deliverables` |
| Customer-facing Excel summary (file 12) | Output folder | `deliverables` |
| Remediation plan, HTML (file 14) | Output folder | `deliverables` |
| Assessment report, Word (file 13) | Output folder | Not produced |
| Remediation proposal, Word (file 15) | Output folder | Not produced |
| Summary text (file 4) | Output folder | Not produced |
| The CSVs, run log and full workbook (files 1-3 and 5-10) | Output folder | `working` |

`Secure` also prints a concise console (most progress lines go to the verbose stream or are not
printed) and needs the ImportExcel module: without it the run stops before it connects. If a
deliverable cannot be generated, the others are still tried and the run ends with an error after
the usual cleanup (the privacy close-out if requested, the disconnect), with the completed files
left in `deliverables`. Under `Standard`, a Word document (file 13 or 15) that cannot be generated
ends the run with `Assessment run INCOMPLETE`, a list of what failed and an error, after the CSVs,
the workbook and the dashboard are written; a failed dashboard, customer workbook or remediation
dashboard is logged as a warning and the run completes. Each profile validates the available reports before publication. A failed renderer cannot contribute a partial file. If account identities, findings or amounts fail reconciliation, the customer set is withheld and the run reports the error after cleanup. Archived regeneration requires all requested reports.
In both profiles the closing banner adds
an `Analysis gaps:` line when users were skipped after an error or scenario evaluations failed.
The runtime packaging contract is in [packaging/README.md](packaging/README.md).

## Performance

License processing happens in memory, with no Graph call per user. The run time depends on:

- **Usage report downloads and Exchange Online** -- these grow with tenant size.
- **Non-interactive sign-in profiling** -- one Graph query per candidate account, up to 300
  candidates and 3 pages each. Microsoft limits this resource to 5 requests per 10 seconds per app
  per tenant; the run sends four at a time paced to that average, so about 100 candidates take
  4-5 minutes. Tenants without Entra ID P1/P2, or without consent, skip the stage and add no time.
- **The Purview audit log** -- the searches run in the background during collection; once the
  sign-in stage has finished the run waits at most `-AuditLogWaitMinutes` (90 by default) to read them back.
- **Archive sizes** -- one statistics call per selected archive mailbox, capped by
  `-MaxArchiveMailboxes`.

## Updating SKU Data

`data/M365SkuData.json` is the single source of SKU reference data: friendly names,
suite-to-service-plan mappings, plan capabilities, capability aliases, add-on bundles, premium
suite lists and coverage aliases. The run warns when the file is older than 90 days. To refresh
the friendly names:

1. Download Microsoft's CSV from the [Product names and service plan identifiers for licensing](https://learn.microsoft.com/en-us/entra/identity/users/licensing-service-plan-reference)
   page. The file can have any name and sit in any folder.
2. Run `tools/Update-SkuFriendlyNames.ps1 -CsvPath <path to the CSV>` without `-Apply` first.
   This run only reports what it would change. Add `-ReportPath <file.md>` to save the report.
3. Review the report, then run the same command again with `-Apply`.
4. Once the names are in and the prices reviewed, update the `Last updated` date in the `_meta`
   line of `data/M365SkuData.json`. The 90-day warning reads that date; the script leaves it alone.

What the script does:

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

Add each new part number's price row to `data/M365SkuPricing.csv` in the same change (monthly EUR,
excluding VAT, list price, annual commitment billed annually; `0.00` only for a genuinely free
licence). A licence without a price row is read as paid at an unknown price, unless its part number
or product name marks it as a trial or free licence: either way it adds nothing to the cost or the
savings the assessment reports, so the script warns about every addition that has none.

## Project Structure

```
Invoke-M365LOA.ps1                       # The orchestrator: imports modules, runs the per-user
                                          # scenario engine, runs the post-processors
Invoke-LOAReportRegeneration.ps1         # Rebuilds the reports of an archived run without connecting to a tenant
modules/
  Classes.psm1                           # Core types: UserContext, Recommendation
  ScenarioEngine.psm1                    # Scenario loader and runner (Import-Scenarios, Invoke-Scenarios)
  Helpers.psm1                           # Logging, Graph retry, SKU resolution, CSV-injection guards
  Connection.psm1                        # Microsoft Graph and Exchange Online authentication
  GraphCollection.psm1                   # Parallel usage-report and Copilot report download
  PstnCollection.psm1                    # Per-user PSTN and Direct Routing call profile
  PbiActivityCollection.psm1             # Power BI activity log and capacity inventory
  SignInLogCollection.psm1               # Non-interactive sign-in log profiling (beta, 7-day window)
  AuditLogCollection.psm1                # Purview audit log (Graph Audit Search): Power Apps, Power Automate and Copilot activity counts
  SkuInventory.psm1                      # SKU maps, mailboxes and archives, Cloud PC usage, prices, licence assignment states
  ExoCollection.psm1                     # Defender for Office 365 policy coverage
  EntraCollection.psm1                   # PIM and admin roles, Entra governance, Conditional Access, Intune devices and app protection policies
  CaConsultantDiagnostics.psm1           # Standard runs: one anonymous console explanation of unresolved Conditional Access assignments
  ComplianceCollection.psm1              # Purview: DLP policies, sensitivity labels, retention
  UserContext.psm1                       # Builds each account's UserContext from all lookups
  ExcelWriter.psm1                       # Internal XLSX workbook (up to 18 sheets)
  OutputWriter.psm1                      # CSV row builder and export (formula-injection-safe)
  SummaryEngine.psm1                     # Executive summary CSV and .txt summary
  TagDisplay.psm1                        # Shared tag labels and colours (heatmap and remediation dashboard)
  RemediationEngine.psm1                 # Phased remediation plan (pure CSV transform, no Graph)
  TargetLicense.psm1                     # Base-licence right-sizing model (pure CSV transform, no Graph)
  DocxFinalize.psm1                      # Word refresh of the two Word deliverables (Table of Contents, document properties)
  AssessmentText.psm1                    # Wording of the reviewed Assessment Summary and Assessment Details
  RemediationText.psm1                   # Aggregate wording of the remediation dashboard and proposal
  ReportSnapshot.psm1                    # Reporting-only figures and checks shared by the report builders
  SecureReports.psm1                     # Customer output policy of the Secure runtime (not used by a standard run)
scenarios/                               # 72 scenario files, each returns a hashtable
                                          # definition (Tag, Category, Tier, Confidence, Priority, Evaluate)
postprocess/
  M365-Heatmap.ps1                       # Interactive HTML dashboard
  M365-SummaryXLS.ps1                    # Customer-facing XLSX
  M365-AssessmentDoc.ps1                 # Word assessment (calls report/generate-report.js)
  M365-RemediationPlan.ps1               # Remediation dashboard HTML
  M365-RemediationDoc.ps1                # Remediation proposal (calls report/remediation-doc.js)
  M365-MakeXLS.ps1                       # Standalone: rebuild the XLSX from CSVs without a new run
report/
  docx-brand.js                          # The house Word template as code, shared by both Word builders
  generate-report.js                     # Word builder for the assessment (Node.js, docx 9.6.1)
  remediation-doc.js                     # Word builder for the remediation proposal
data/
  M365SkuData.json                       # SKU reference data (names, suite maps, capabilities, aliases)
  M365SkuPricing.csv                     # SKU monthly prices (EUR), editable CSV
  LOA_RulePack_M365.json                 # Manual checklist rules and documentation references
remediation/
  RemediationActions.json                # Action metadata per savings and compliance tag
App registration/
  LOA-App-Registration-Setup.ps1         # App registration and certificate setup
tools/
  Invoke-SeatSweep.ps1                   # Differential seat sweep: the full check set over 721,596 synthetic seats (721,200 core plus 396 policy controls) on two trees, every difference classified -- the gate for any change to a figure
  SeatSweep.Worker.ps1                   # Its per-tree worker (runs in a child pwsh, one per tree)
  SeatSweep.Compare.psm1                 # Its comparator and markdown summary
  SeatSweep.Grid.psd1                    # Its seat grid as data: licence stacks, account shapes, traits, tenant axes
  Invoke-LoaSuite.ps1                    # Runs the Pester suite in parallel shards (default 3); fails on any file that does not pass
  LoaSuite.psm1, LoaSuite.Worker.ps1     # Its planning and judging logic, and the per-shard worker
  LoaSuite.Timings.psd1                  # Per-file seconds the shards are balanced on (refresh with -UpdateTimings)
  Invoke-LoaScriptAnalysis.ps1           # PSScriptAnalyzer 1.25.0 gate (errors fail; warnings fail only with -FailOnWarning)
  Update-SkuFriendlyNames.ps1            # Adds missing SKU friendly names from Microsoft's CSV (see Updating SKU Data)
  Measure-AssessmentText.ps1             # Read-only measurement of assessment card length against the dashboards' sentence budget
  Invoke-AuditLogProbe.ps1               # First-run probe of the audit-log collector: one small collection against a tenant; prints counts and the operation and host labels Microsoft returns
  Get-CiChangeScope.ps1                  # CI: a Markdown-only push skips the tests after a passing run, on a base that gained no code
  Watch-PrComments.ps1                   # Development: reports new pull request comments
  Invoke-SeatSweepGate.ps1               # Fails or warns on a seat sweep's result
  SeatSweep.Ci.ps1, SeatSweep.Store.psm1 # The sweep as CI runs it: on request, reusing a stored verdict
  Compare-AssessmentOutputs.ps1          # Compares synthetic audit outputs of a commit and the working tree
  Export-AssessmentSnapshot.ps1          # Its capture worker
  AssessmentParity.ps1                   # Its comparison rules
  Measure-AssessmentSummaries.ps1        # Screens reviewed summaries for wording issues, printing no account text
  Export-LoaRuntime.ps1                  # Exports the runtime files for packaging
  Invoke-GovernanceProbe.ps1             # First-run probe of the Entra governance reads
  Invoke-MamPolicyProbe.ps1              # First-run probe of the Intune app protection reads
  Invoke-CaReferenceDiagnostic.ps1       # Consultant check: do the users, groups and roles named in Conditional Access policies still exist
tests/                                   # Pester test suite
  js/                                    # Node test suite for the two Word builders, 211 tests
.github/                                 # CI workflows (Pester suite, script analysis, on-demand seat sweep) and review guidelines
assets/                                  # Word artwork (header-allpages.jpg, header-frontpage.jpg, footer-frontpage.jpg); not tracked in git
PSScriptAnalyzerSettings.psd1            # Script analysis settings
README.md                                # This file: overview, setup, usage, outputs, current version
SCENARIOS.md                             # Full catalogue of the 172 checks
CHANGELOG.md                             # Full version history (newest first)
LICENSE                                  # Licence terms
```

## Notes

- Microsoft's usage data runs about 48 hours behind.
- **A usage report the run cannot read.** If a usage report arrives without a column the audit relies
  on, or most of the values in one of its number columns are not numbers, the run treats that report
  as not downloaded, lists it under the data collection warnings, and the assessments that need it
  are withheld or say that the data was not measured, as after a failed download. Blank cells are
  not counted, and a number column is judged only when it has at least ten filled cells, so a single
  odd value never drops a report. If that report is the email, Teams, OneDrive or SharePoint activity
  report, the run stops before the long collection and names the report and the columns it could not
  read.
- **Usage-report privacy setting.** Microsoft 365 usage reports hide user names by default
  (`displayConcealedNames`, a tenant-wide setting). The run turns that off so usage can be matched
  to accounts; pass `-KeepHashedUPNs` to leave it as it is. Pass `-RestorePrivacySetting` on the
  engagement's *final* run to turn hiding back on, or restore it in the Microsoft 365 admin center.
  Leave `-RestorePrivacySetting` off on earlier runs: the change takes time to reach the usage
  reports, so restoring after every run would give hidden names on the next one.
- **What the close-out does.** With `-RestorePrivacySetting` the run closes out before it
  disconnects, whether or not this run turned hiding off, including when the audit aborts after
  connecting. A run that itself asked to turn hiding off always sends the change to turn it on,
  because a read taken soon after may still show the old value; any other run reads the setting and
  changes it only if hiding is off. After a change it reads the setting back a limited number of
  times, waiting between reads. Only a read that shows hiding on counts. Otherwise the run ends with an
  error and says `Privacy close-out unverified`: check the setting by hand. The check covers the
  setting itself; when the usage reports follow it is Microsoft's own timeline. A run whose process
  is killed does no close-out.
- **Closing out an engagement -- privacy and data-handling checklist.** The `output` folder of a
  run (CSVs, workbooks, the heatmap and remediation HTML, the two Word documents) is customer data,
  and so is the run log beside it -- both name real users, mailboxes and licence assignments.
  Before the engagement is handed off as complete:
  - Run the final assessment with `-RestorePrivacySetting` so `displayConcealedNames` is restored
    (GDPR: the unhidden state should not outlive the engagement); if the run reports
    `Privacy close-out unverified`, check Microsoft 365 admin center > Settings > Org settings >
    Reports
  - Move or archive the `output` folder (CSVs, XLSX, HTML, Word documents, the run log) to wherever
    the engagement's customer data is kept, and remove it from any local or shared location it is
    not meant to stay in
  - Delete the app registration the setup script created (`M365 License Optimization Audit` by
    default) in the Microsoft Entra admin center, or at least its certificates, once the final run
    is done -- this is what ends the audit's access; each certificate also expires by itself three
    months after it was created, which is a backstop, not the close-out
  - Remove the certificate and its private key from every certificate store it was installed in,
    identified by its thumbprint (the `CertificateThumbprint` in `LOA-Connection.json`): the setup
    script leaves it in `Cert:\CurrentUser\My` on the machine where it ran, so the audit can be
    re-run, and the auditor's machine holds it too if the PFX was imported there
  - Delete or vault every copy of the PFX file and of the auditor package ZIP, and do not keep the
    PFX password next to them
  - Never send a standard deliverable, a screenshot of one, or the log file outside the engagement
    team -- see [Sharing Deliverables Outside the Engagement](#sharing-deliverables-outside-the-engagement)
    for the one file that is safe to hand over (the remediation plan's `-DemoOutput` file) and the
    one with no safe variant (the HTML heatmap)
- The non-interactive sign-in log feeds the evidence in the dormancy and automation assessments
  (030 and 040). It needs Entra ID P1/P2 and the consent above; without them those assessments
  keep their hedged wording and no scenario is skipped. The first candidate is queried on its own,
  so a tenant that cannot use the endpoint fails after one request; a progress bar shows
  "N / Total candidates" with an estimate of the time left.
- With `-WordStyle Current`, both Word deliverables read their artwork from `assets/` by the template's file names
  (`header-allpages.jpg`, `header-frontpage.jpg`, `footer-frontpage.jpg`); the folder is not
  tracked in git, and a missing file is reported on the console while the document still renders.
  The cover names the consultant when the optional `LOA-Engagement.json` (also untracked) carries
  `ConsultantName` and `ConsultantRole`; otherwise it names the organisation alone. Where Word is
  installed, Word refreshes and re-saves each document after it is written
  (`modules/DocxFinalize.psm1`), filling the Table of Contents so no update prompt shows on first
  open; without Word, Word fills it when the document is first opened and asks once whether to
  update the document's fields -- answer Yes.

## Version

Current: **v0.9.246**. Every release, newest first, is described in [CHANGELOG.md](CHANGELOG.md).

## License

Copyright (c) 2024-2026 B5rman. All rights reserved. See [LICENSE](LICENSE) for details.

## Optional consultant review

A normal audit needs no workbook. To collect a private review queue, use PowerShell 7.7 and choose a restricted, local, unsynced folder outside the checkout and report tree. Keep the private run and the new destination on the same drive.

```powershell
./Invoke-M365LOA.ps1 -ConsultantReviewRoot 'D:\Private reviews'
```

Record the exact private run folder printed by the audit. If the console lists a private workbook, open **ConsultantReview.xlsx** there. A **Review** label does not always have a workbook question. Check collection warnings even when there are no questions.

### Record an answer

Use the yellow cells on **Review queue**. Record only what the evidence establishes for that account during the audit period. Use plain text, up to 500 characters per field and 120 for **Source reference**. Do not start a line with `=`, `+`, `@` or `-`.

- **Confirmed** — choose **Yes** or **No** in **Answer**. Set **Disposition** to **Run period**. Enter the actual **Verified date** as **yyyy-MM-dd**, from the audit date through today. Select **Source category**, give a **Source reference** and describe the evidence in **Private note** (at least three characters).
- **Pending** — leave the answer and evidence fields blank. To explain a gap, choose **Needs more evidence** and give the reason in **Private note**.
- **Conflicting evidence** — if the evidence contradicts the assessment or could change the action, protection or amount, use the dispute option under **Disposition**. Stop and consult the assessment owner before sharing. A workbook answer cannot change licences, savings or compliance charges.

### Match a Conditional Access group

If **Investigations** appears, one investigation can cover several accounts. On **Investigations**, find the **Policy** and **Exclusion group** codes. Filter the queue’s **Known evidence** column for that pair. The **Investigations** sheet is read-only. The account count includes **Held** rows, which cannot be answered. Answer each eligible account separately.

The audit does not archive exclusion lists. Use the exclusion list from a policy record dated to the audit. Open PowerShell 7.7 in the original private run folder printed by the assessment, alongside the workbook. Keep the original folder name and location. Run this offline command for each candidate group and enter its object ID when prompted.

~~~powershell
& { $run = (Get-Item -LiteralPath .).Name; $id = [guid]::Empty; if ($run -cnotmatch '^[0-9a-f]{32}$' -or !(Test-Path -LiteralPath './manifest.json' -PathType Leaf)) { Write-Warning 'Open the original private run folder.' } elseif ([guid]::TryParse((Read-Host 'Archived group object ID'), [ref]$id) -and $id -ne [guid]::Empty) { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes("$run/$id"))).Substring(0,32).ToLowerInvariant() } else { Write-Warning 'Check the group object ID.' } }
~~~

Compare the result with **Group match code**. A match identifies the group for this audit only. It cannot establish membership. A code from a different run or a separate diagnostic cannot be used here.

For each account, use dated evidence of direct and nested membership on the audit date. In **Source category**, select **Administrator** or **Service record** to match the evidence. Record the verification date and private reference.

- **No** confirms only that the account was outside this group. Licence coverage remains open.
- **Yes** requires reconciliation. It blocks updated reports for the entire run. Check the compliance charge with the assessment owner before sharing.
- Leave the question **Pending** if the group cannot be matched or membership on the audit date cannot be established. Current membership alone is insufficient.

### Validate before publishing

Save the workbook and close Excel. Saving alone changes no report. For Standard, use the original report folder, audit stamp and private run folder. Choose a separate destination and keep it for all revisions.

```powershell
$review = @{
    Mode = 'Reproduce'
    SourceFolder = 'D:\Original reports'
    RunStamp = '20261223_120000'
    ConsultantReviewFolder = 'D:\Private reviews\<printed-run-id>'
    Destination = 'D:\Reviewed reports'
}
./Invoke-LOAReportRegeneration.ps1 @review -ValidateReviewOnly
```

Check the outcome and open questions. Validation alone publishes nothing. If the result is **Restricted** or **Reconcile**, stop and review the evidence with the assessment owner. Validation does not record a dispute. Applying a dispute or a confirmed **Yes** to group membership records a conflict that blocks all further publication for that run. Preserve the record and arrange a new assessment.

Only after successful validation, use the same PowerShell session to apply the answers.

```powershell
./Invoke-LOAReportRegeneration.ps1 @review
```

For Secure, follow the bundled guide. In a package with the review menu, choose **1** to start with a private review, **4** to run without one, or **2** to continue and validate. Use the same Windows account and extracted folder. Each audit, validation and Apply needs internet access for the licence check. Validation and Apply do not connect to the tenant.

For Secure command-line use, start a review-enabled audit from the extracted package.

```powershell
.\M365-LOA.exe -ConsultantReviewRoot "D:\Private reviews"
```

After editing and closing the workbook, replace the example folder with the actual private run folder printed by the audit.

```powershell
.\M365-LOA.exe --validate-review -ConsultantReviewFolder "D:\Private reviews\<printed-run-id>"
```

Only after successful validation, apply using the same private run folder. The same conflict rules apply as for Standard.

```powershell
.\M365-LOA.exe --apply-review -ConsultantReviewFolder "D:\Private reviews\<printed-run-id>" -Destination "D:\Reviewed reports"
```

### Corrections and unfinished reviews

Keep the original trusted installation, package, pricing file, dependencies and private record for unfinished reviews. An earlier workbook can fail validation after an upgrade. If the matching original cannot complete the review, preserve the original audit and ask the assessment owner about a fresh assessment. Never copy decisions between runs.

Use the refreshed workbook. To reopen a question, set **Status** to **Pending** and clear **Answer**, **Verified date**, **Source category**, **Source reference**, **Private note** and **Disposition**. Save, close and validate again. To change an accepted **Confirmed** or **Not applicable** entry, choose **C** in the Secure menu or supply the current revision and reason on Apply, for example `-SupersedeRevision 1 -CorrectionReason 'Evidence withdrawn'`. Never clear a genuine conflict to publish. A material dispute requires reconciliation and a new assessment. Withdraw affected copies already shared.

For a Secure menu interruption, keep all files intact and contact internal support. For a command-line retry, close Excel and repeat the interrupted Apply with the same destination and unchanged inputs. Preserve the journal and previous files. If the private failure record says the workbook changed, preserve edits separately and restore submitted.xlsx from the work folder matching the pending journal ID before retrying. Restore verified backups on missing or incompatible input. Do not edit the manifest or receipts. Repeating an unchanged submission returns the intact prior set.

Share copies of only the five Standard customer files or the three Secure files in the new deliverables folder. Secure omits Word. Keep the original, private archive, workbooks, work folders, receipts, backups and notes restricted under the engagement retention policy. Include all copies when authorized disposal is due. Never share an entire run directory.

Keep the trusted software version and pricing file used for each assessment until its review is complete. Pending pre-release R6 Standard reviews require their original checkout. If an upgrade reports changed inputs, return to that verified version or start a new assessment.
