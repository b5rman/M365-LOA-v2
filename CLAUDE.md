# M365-LOA v0.8

M365 License Optimization Audit tool. Audits Microsoft 365 license usage across a tenant via Microsoft Graph API and produces per-user optimization assessments. Targets consultants and IT admins running license reviews on large tenants.

<!-- AUTO-MANAGED: project-description -->
- Primary language: PowerShell — `M365-LOA.ps1` is the v0.7.1 monolithic baseline; `M365-LOA-v08.ps1` is the v0.8 modular orchestrator (complete)
- Node.js layer: `generate-report.js` — EASI-branded Word document (.docx) generator from LOA summary JSON; uses `docx` npm package; CLI: `node generate-report.js <input.json> <output.docx> [--cover <img>] [--header <img>]`
- Database layer: Supabase Postgres (eu-central-1) accessed via Supabase JS client (`@supabase/supabase-js`)
- Data sources: 13+ Microsoft Graph usage-report endpoints, Exchange Online, Entra ID
<!-- END AUTO-MANAGED -->

<!-- AUTO-MANAGED: build-commands -->
## Commands

- **Node deps**: `npm install` — requires `package.json` locally (`package.json` is gitignored, not distributed)
- **Pester tests**: `pwsh -Command "Invoke-Pester -Path ./tests"` — 95 tests across 7 files
- **Run audit**: `pwsh -File M365-LOA-v08.ps1 [-ReportPeriod D90] [-InactiveSignInDays 30] [-SkipEXO] [-VerboseLog] [-NoHeatmap]`
<!-- END AUTO-MANAGED -->

<!-- AUTO-MANAGED: architecture -->
## Architecture

```
M365-LOA.ps1              # Monolithic PowerShell audit script (v0.7.1 baseline)
M365-LOA-v08.ps1          # v0.8 thin orchestrator — imports modules, loads scenarios
modules/
  Classes.psm1            # Core types: [UserContext], [Recommendation] (import with `using module`); Recommendation.Metadata = @{} extensible bag for inter-scenario data (e.g., FlaggedSkus)
  ScenarioEngine.psm1     # Import-Scenarios, Invoke-Scenarios, Get-PrimaryCategory
  Helpers.psm1            # Write-Log, Invoke-GraphWithRetry, Download-GraphReport*, SKU resolution utils [COMPLETE]
  Connection.psm1         # Connect-LOA — Graph + EXO auth, module validation, LOA-Connection.json [FROZEN]
  GraphCollection.psm1    # Get-GraphReports, Build-ReportLookups — parallel runspace download of 11 reports + beta Copilot report [COMPLETE]; Copilot API: `beta/copilot/reports/getMicrosoft365CopilotUsageUserDetail`
  SkuInventory.psm1       # Get-TenantSkuInventory — SKU maps, Cloud PC usage, pricing gaps, license assignment states [COMPLETE]
  ExoCollection.psm1      # Get-ExoData — MDO policy coverage (Safe Links/Attachments/AntiPhish), domain scope [COMPLETE]
  EntraCollection.psm1    # Get-EntraData — PIM roles, admin roles, CA policies, Intune managed devices [COMPLETE]
  OutputWriter.psm1       # Build-UserRow, Export-LicenseOptimizationCsv, Export-SkuInventoryCsv, Export-LicenseGroupsCsv, Export-ServicePlanDetailCsv [COMPLETE]
  SummaryEngine.psm1      # Build-ExecutiveSummary, Export-ExecutiveSummaryCsv [COMPLETE]
  UserContext.psm1        # Build-UserContext — builds typed [UserContext] from all lookup tables (extracted from Section 9a) [COMPLETE]
scenarios/                # Per-scenario .ps1 files; each returns a hashtable definition
  010-DisabledAccount.ps1 # Tag: DISABLED_ACCOUNT (Priority 10) — disabled/blocked accounts still licensed; sub-tags: INACTIVE_HOLD, SHARED_MAILBOX_HOLD, DISABLED_ACCOUNT_REVIEW, DISABLED_SHARED_MAILBOX
  020-SharedMailbox.ps1   # Tag: SHARED_MAILBOX (Priority 20) — active shared mailboxes; sub-cases: hold, >50 GB, MDO coverage, active archive, safe removal
  025-NonHumanPremium.ps1 # Tag: NON_HUMAN_PREMIUM (Priority 25, Tier 2, Confidence: High) — shared mailbox / room / equipment holding premium user suite (E3/E5/Business Premium); recommend Exchange Online Plan 2; defers to SHARED_MAILBOX and ROOM_EQUIPMENT; DependsOn: none
  030-NeverSignedIn.ps1   # Tag: NEVER_SIGNED_IN (Priority 30) — licensed users with no sign-in record; DependsOn: SignInData; sub-tag: AUTOMATION_ACCOUNT
  040-Dormant.ps1         # Tag: DORMANT (Priority 40) — no interactive sign-in beyond threshold; DependsOn: SignInData, ActivityData; sub-tags: STALE_SIGNIN, AUTOMATION_ACCOUNT, DORMANT_ADMIN
  050-NoActivity.ps1      # Tag: NO_ACTIVITY (Priority 50, Tier 1, Confidence: High) — licensed user with sign-in but zero activity across all workloads; DependsOn: SignInData, ActivityData; identity-only license guard (admin/PIM with only Entra P1/P2/EMS/ITP skipped); passive sync detection (BACKGROUND_SYNC sub-tag: ODSynced>0 but zero interactive activity — abandoned device); Cloud PC / recent sign-in path (DaysSinceSignIn<30 or HasCpcEnterprise → right-size to E1/E3 instead of removal, with compliance add-on cost calculation); cold storage escalation (COLD_STORAGE sub-tag: mailbox>10 GB or OD>50 GB with 0 activity); contextual notes: storage warning (>100 MB), Power Platform caveat (POWERAPPS/POWER_AUTOMATE flows invisible to activity reports), Copilot caveat (web Chat not in reports), compliance conflict warning (CA/MDO coverage loss); Confidence='Review' when Power Platform or Copilot caveats present
  060-AdminReview.ps1     # Tag: ADMIN_REVIEW (Priority 60, Tier 2, Confidence: Review) — admin accounts with app-bearing productivity SKUs; PIM-aware; DependsOn: none
  070-DuplicateDetection.ps1 # Tag: DUPLICATE / DUPLICATE_REVIEW (Priority 70, Tier 2) — standalone SKUs covered by assigned suite; 2-pass: alias + suite-covers-suite; uses UserDisabledPlansMap
  080-FrontlinePipeline.ps1  # Tag: FRONTLINE (Priority 80, Tier 2, Confidence: Medium) — premium suite (E3/E5/SPB/Business Premium) users with no desktop app usage; full guard suite: GUARD1 archive mailbox → FRONTLINE_RESCUE (E1 downgrade if <45 GB) or FRONTLINE_BLOCKED (F3 has zero archive rights); GUARD2 multi-PC activation → FRONTLINE_BLOCKED if >1 Windows/Mac activation; if =1 activation falls through to standard rec with Confidence='Review'/savings=0 (FRONTLINE REVIEW, not BLOCKED); GUARD3 CPC Enterprise → recommend E3 (not F3, lacks CPC prerequisites); GUARD4 storage gate (mailbox or OD >2048 MB skipped); F1 vs F3 selection (F1 when EmailTotal=0, OD=0, mailbox<5 MB); blocks full admins but not IsLowPrivAdmin; DependsOn: ActivityData; sub-tags: FRONTLINE_RESCUE, FRONTLINE_BLOCKED
  082-FrontlineComplianceBreach.ps1 # Tag: FRONTLINE_COMPLIANCE (Priority 82, Tier 3, Confidence: High) — F-series users (SPE_F1/M365_F1/DESKLESSPACK) with desktop Office activations (Windows/Mac); licensing violation — F-series only entitles web/mobile apps; skips users with co-assigned desktop-entitling SKU; reads lookups.Activations keyed by UPN; DependsOn: none
  085-SuiteInversion.ps1    # Tag: SUITE_INVERSION (Priority 85, Tier 2, Confidence: High) — E3 + qualifying add-ons exceed E5 cost; recommend E5 upgrade; DependsOn: none
  090-TeamsUnbundling.ps1   # Tag: TEAMS_UNBUNDLING (Priority 90, Tier 2, Confidence: Medium) — zero Teams activity on bundled suite (EEA tenants); suppresses when NON_HUMAN_PREMIUM already fired; DependsOn: none
  095-Shelfware.ps1         # Tag: SHELFWARE (Priority 95, Tier 2, Confidence: High) — Visio/Project/Power BI/Teams Premium add-ons with no activity; DependsOn: ActivityData
  100-CopilotAdoption.ps1   # Tag: COPILOT (Priority 100, Tier 2, Confidence: Medium) — 3-tier Copilot adoption pipeline; DependsOn: ActivityData; COPILOT_PREREQUISITE: Copilot assigned but no valid base license (E3/E5/Business Std/Premium/Edu A3/A5); COPILOT_RECLAIM: zero Copilot AND zero M365 workload activity → reclaim at full monthly cost (High confidence); COPILOT_WATCHLIST: zero Copilot but active M365 workloads → training candidate, at-risk spend (Medium confidence); COPILOT_ACTIVE: active in ≥1 app (Teams/Word/Excel/PowerPoint/Outlook/OneNote/Loop/Chat) → sets ctx.CopilotActiveApps; Teams Premium overlap: AI_ADDON_OVERLAP (0 meetings, High confidence, full TP savings) or AI_OVERLAP_REVIEW (meetings>0, Review confidence); Security Copilot: COPILOT_SECURITY (SOC/metered tool, informational); Copilot Studio: COPILOT_STUDIO (admin/developer tool; Medium if no sign-in, Review if active; fires only when no productivity Copilot); reads CopilotSecuritySkus/CopilotStudioSkus from tenant.SkuData with hardcoded fallbacks
  105-TeamsPhone.ps1        # Tag: TEAMS_PHONE (Priority 105, Tier 2, Confidence: Review) — Teams Phone PSTN entitlement or calling plan shelfware; DependsOn: none
  110-ComplianceGaps.ps1    # Tag: COMPLIANCE_GAP (Priority 110, Tier 3, Confidence: High) — CA policy, MDO, or PIM licensing compliance gaps; sub-tags: PIM_COMPLIANCE, RISK_CA_COMPLIANCE (risk-based CA without P2), CA_COMPLIANCE, MDO_COMPLIANCE, CA_MDO_COMBINED; unlicensed regular users excluded (H6); MDO gap suppressed when shared mailbox scenarios already handled (C3); IsRoomOrEquipment and IsPhoneResource exit early; DependsOn: none
  115-OverlappingLicense.ps1 # Tag: OVERLAPPING (Priority 115, Tier 2, Confidence: High) — direct + group license overlap or license error states; DependsOn: none
  116-CloudLicensingHealth.ps1 # Tag: CLOUD_LICENSING (Priority 116, Tier 3, Confidence: High) — trial licenses with days remaining or expired; sub-tag: TRIAL_LICENSE; gated by tenant.CloudLicensingLoaded; uses CloudLicensingData from SkuInventory; DependsOn: none
  120-ExoRightSizing.ps1    # Tag: EXO_RIGHTSIZE (Priority 120, Tier 2, Confidence: Medium) — EXO Plan 2 → Plan 1 downgrade candidates (no archive/hold); DependsOn: none
  125-GuestReview.ps1       # Tag: GUEST_REVIEW (Priority 125, Tier 1, Confidence: High) — guest user with paid license assigned; DependsOn: none
  130-LegacyServiceAccount.ps1 # Tag: LEGACY_SERVICE (Priority 130, Tier 2, Confidence: Medium) — POP3/IMAP/SMTP-only auth pattern; legacy service account candidate; DependsOn: ActivityData
  135-ForwardingMailbox.ps1  # Tag: FORWARDING_MAILBOX (Priority 135, Tier 2, Confidence: Medium) — mailbox forwards all mail externally with no direct usage; DependsOn: SignInData, ActivityData
  140-SecurityGap.ps1        # Tag: SECURITY_GAP / DEFENDER_REVIEW (Priority 140, Tier 3, Confidence: Review) — no or partial Defender coverage on Business SKUs; DependsOn: none
  142-ComplianceCoverageReview.ps1 # Tag: COMPLIANCE_COVERAGE (Priority 142, Tier 3, Confidence: Review) — Defender coverage present (MdoP1/MdeP1/MdeP2) but no Purview capabilities (DLP/AIP/eDiscovery/InsiderRisk); context-aware text for Business vs E3 vs generic; DependsOn: none
  145-BusinessDowngrade.ps1  # Tag: BIZ_DOWNGRADE / BIZ_BASIC_REVIEW (Priority 145, Tier 2, Confidence: Medium) — Business Standard users with web/mobile-only app usage; DependsOn: ActivityData
  150-CloudPcUtilization.ps1 # Tag: CPC_NEVER_SIGNED_IN / CPC_LOW_USAGE / CPC_DORMANT (Priority 150, Tier 2) — Cloud PC Enterprise assigned but never used, low hours, or dormant; DependsOn: none
  155-UnlicensedData.ps1    # Tag: UNLICENSED_DATA / INACTIVE_MAILBOX_FREE / UNLICENSED_OD_DATA (Priority 155, Tier 1, Confidence: High) — unlicensed users with orphaned mailbox/OneDrive at purge risk; Litigation Hold → INACTIVE_MAILBOX_FREE; DependsOn: none
  160-RoomEquipment.ps1     # Tag: ROOM_EQUIPMENT (Priority 160, Tier 2, Confidence: High) — Room/Equipment mailboxes unlicensed or carrying non-room SKUs alongside Teams Rooms; DependsOn: none
  165-ViralCleanup.ps1      # Tag: VIRAL_CLEANUP (Priority 165, Tier 2, Confidence: High) — viral/exploratory SKUs (TEAMS_EXPLORATORY, POWERAPPS_VIRAL, FLOW_P2_VIRAL, TEAMS_FREE) alongside paid suite; provisioning conflict risk; DependsOn: none
  170-StorageWarnings.ps1   # Tag: STORAGE_WARNING / MAILBOX_STORAGE / ONEDRIVE_STORAGE (Priority 170, Tier 2, Confidence: High) — mailbox near EXO Plan 1 (50 GB), Plan 2 (100 GB), or Kiosk (2 GB) ceiling; OneDrive near 1 TB ceiling; DependsOn: none
  175-PowerBIReview.ps1     # Tag: PBI_REVIEW / PBI_OVERLAP (Priority 175, Tier 2, Confidence: Review) — Power BI Premium Per User + Pro overlap (PPU is superset); DependsOn: none
  180-E5VoiceShelfware.ps1  # Tag: E5_VOICE (Priority 180, Tier 2, Confidence: Medium) — E5 Voice SKU with 0 Teams calls; recommend No-PSTN variant; suppresses when NON_HUMAN_PREMIUM or TEAMS_UNBUNDLING already fired; DependsOn: ActivityData
  185-BundleConsolidation.ps1 # Tag: BUNDLE (Priority 185, Tier 2, Confidence: High) — O365 E3 + EMS E3 + Win E3 → M365 E3; or O365 E5 + EMS E5 + Win E5 → M365 E5; DependsOn: none
  190-Arbitrage.ps1         # Tag: ARBITRAGE / E1_TO_BASIC / APPS_ARBITRAGE (Priority 190, Tier 2, Confidence: Medium) — E1 → Business Basic; Apps Enterprise → Apps Business (tenants ≤300 seats); DependsOn: ActivityData
  195-FrankensteinSuite.ps1 # Tag: FRANKENSTEIN / FRANKENSTEIN_FRONTLINE / FRANKENSTEIN_BUNDLE (Priority 195, Tier 2, Confidence: Medium) — F-series + add-ons exceed E3 cost; Business Basic + Apps exceed Business Standard cost; DependsOn: none
  200-EntraP2Downgrade.ps1  # Tag: ENTRA_P2_DOWNGRADE (Priority 200, Tier 2, Confidence: Medium) — standalone Entra ID P2 on non-admin with no PIM/Risk-CA → downgrade to P1; DependsOn: none
  205-ExchangeKiosk.ps1     # Tag: EXO_KIOSK (Priority 205, Tier 2, Confidence: Medium) — EXO Plan 1 OWA-only user with <2 GB mailbox → Exchange Kiosk; DependsOn: ActivityData
  210-ArchiveWaste.ps1      # Tag: ARCHIVE_WASTE / REDUNDANT_ARCHIVE / OVER_LICENSED_ARCHIVE (Priority 210, Tier 2, Confidence: High) — EOA add-on redundant on shared mailbox with Plan 2; or add-on assigned but no archive provisioned; DependsOn: none
  215-WindowsLicenseWaste.ps1 # Tag: WINDOWS_WASTE (Priority 215, Tier 2, Confidence: Medium) — standalone Win E3/E5 SKU with no Windows platform activations (Mac/mobile only); DependsOn: ActivityData
  220-VisioSeeded.ps1       # Tag: VISIO_SEEDED (Priority 220, Tier 2, Confidence: Medium) — Visio Plan 1 alongside M365/O365 suite that includes seeded Visio web app; low SP activity; DependsOn: ActivityData
  225-IntuneShelfware.ps1   # Tag: INTUNE_SHELFWARE (Priority 225, Tier 2, Confidence: Medium) — Intune-bearing SKU with zero enrolled devices; DependsOn: none
  230-DefenderOverlap.ps1   # Tag: DEFENDER_OVERLAP (Priority 230, Tier 2, Confidence: High) — standalone MDE/MDO add-on redundant with E5 suite; DependsOn: none
  232-EntraSuiteOverlap.ps1 # Tag: ENTRA_SUITE_OVERLAP / ENTRA_BUNDLE / INTUNE_SUITE_OVERLAP (Priority 232, Tier 2, Confidence: High) — Entra Governance redundant with Entra Suite; P2+Governance without Suite → consolidate to Suite; Intune Suite add-on on E3/E5 (Review confidence, savings=0 informational); DependsOn: none
  235-OneDriveKioskWaste.ps1 # Tag: OD_KIOSK_WASTE (Priority 235, Tier 2, Confidence: High) — F1/F3 user approaching 2 GB OneDrive Kiosk ceiling; DependsOn: none
  240-PowerBIProWaste.ps1   # Tag: PBI_PRO_WASTE (Priority 240, Tier 2, Confidence: High) — standalone Power BI Pro redundant with E5 suite; DependsOn: none
  245-SharePointMismatch.ps1 # Tag: SPO_PLAN_MISMATCH (Priority 245, Tier 2, Confidence: Review) — E3/E5 user with zero SharePoint activity; DependsOn: ActivityData
  250-AudioConfShelfware.ps1 # Tag: AUDIO_CONF_SHELFWARE (Priority 250, Tier 2, Confidence: Medium) — E5 Audio Conferencing entitlement with zero usage; DependsOn: ActivityData
  255-E3ToE1Downgrade.ps1   # Tag: E3_TO_E1 (Priority 255, Tier 2, Confidence: Medium) — E3 web/mobile-only user with <50 GB mailbox; DependsOn: ActivityData
  260-BizPremiumSecurityWaste.ps1 # Tag: BIZ_PREMIUM_WASTE (Priority 260, Tier 2, Confidence: Medium) — Business Premium with no Intune/CA usage; DependsOn: none
  265-F3ToF1Downgrade.ps1   # Tag: F3_TO_F1 (Priority 265, Tier 2, Confidence: Medium) — F3 user with zero email + zero OneDrive; DependsOn: ActivityData
  270-StaleActivation.ps1   # Tag: STALE_ACTIVATION (Priority 270, Tier 2, Confidence: Medium) — app activations exist but zero usage; DependsOn: ActivityData
  272-ExternalSharingReview.ps1 # Tag: EXTERNAL_SHARING (Priority 272, Tier 3, Confidence: Review) — >25 files shared externally (OD+SPO combined) with no Purview compliance coverage (DLP/AIP/eDiscovery/InsiderRisk); savings=0 informational; DependsOn: ActivityData
  275-StandaloneExoShelfware.ps1 # Tag: EXO_SHELFWARE (Priority 275, Tier 1, Confidence: High) — standalone EXO Plan with zero email activity; DependsOn: ActivityData
  276-StandaloneAppsReview.ps1  # Tag: STANDALONE_APPS (Priority 276, Tier 2, Confidence: Medium) — standalone desktop app SKU (OFFICESUBSCRIPTION/O365_BUSINESS/SMB_BUSINESS) on web/mobile-only user (no desktop activations); savings=0 informational; recommends F3/O365 E1 (Enterprise) or Business Basic/F3 (SMB); DependsOn: ActivityData
  278-BundleOpportunity.ps1    # Tag: BUNDLE_OPPORTUNITY (Priority 278, Tier 2, Confidence: High) — Exchange Kiosk+Apps or EXO Plan 1+Apps exceed Business Standard cost; consolidate to M365 Business Standard with real savings calc; gated: tenantFamily!=Enterprise AND BusinessFamilyConsumed<250; DependsOn: none
  280-UsageObservations.ps1  # Tag: USAGE_OBSERVATION (Priority 280, Tier 2, Confidence: Review) — per-workload usage observations for standalone (non-suite) license users; only fires when a concrete per-workload action is possible; DependsOn: ActivityData; sub-tags: NO_APP_CLIENT (workload activity but no M365 app client — delegated/forwarding/background), WEB_MOBILE_ONLY (desktop entitlement but web/mobile only), LOW_EXCHANGE (low email volume), LOW_TEAMS (low Teams volume); suite users excluded (can't remove single workload from suite); identity-only admin SKUs suppressed; all savings=0 (informational)
generate-report.js        # Node.js report generator; default assets: assets/easi-cover.jpg, assets/easi-header.jpg
lib/
  supabase.js             # Supabase JS client singleton
supabase-setup/           # SQL migration files (session memory, knowledge accumulation)
App registration/
  LOA-App-Registration-Setup.ps1  # Customer-run script: creates App Registration, cert, Graph+EXO perms, auditor package
  LOA-Customer-Permissions-Guide.md
  README.md
tests/
  Classes.Tests.ps1
  Helpers.Tests.ps1
  ScenarioEngine.Tests.ps1
  GraphCollection.Tests.ps1
  UserContext.Tests.ps1
  Scenarios.Tests.ps1
  StubModules.Tests.ps1
LOA_RulePack_M365.json    # Rule definitions
M365SkuData.json          # SKU reference data
M365SkuPricing.csv        # SKU pricing data
matrix/
  Microsoft-365-Matrix.csv  # M365 SKU/plan reference matrix
output/                   # Timestamped audit output (gitignored): *_LicenseOptimization.csv/.xlsx, *_SkuInventory.csv, *_LicenseGroups.csv, *_ServicePlanDetail.csv, *_ExecutiveSummary.csv, *_OptimizationHeatmap.html
M365-Heatmap.ps1          # v1.1.0 standalone HTML heatmap post-processor; auto-discovers M365_LicenseOptimization_*.csv, M365_ExecutiveSummary_*.csv, M365_LicenseGroups_*.csv, M365_SkuInventory_*.csv from output folder
```

**v0.8 module pipeline order** (M365-LOA-v08.ps1 execution):
1. `Classes.psm1` — via `using module` (class resolution)
2. `ScenarioEngine.psm1` — scenario loader/runner
3. `Helpers.psm1` → `Connection.psm1` → `GraphCollection.psm1` → `SkuInventory.psm1` → `ExoCollection.psm1` → `EntraCollection.psm1`
4. `UserContext.psm1` — per-user context builder
5. `OutputWriter.psm1` → `SummaryEngine.psm1` — CSV output generation
6. Per-user loop: `Build-UserContext` → CA/MDO policy matching → `Invoke-Scenarios` → `Build-UserRow`
7. Post-processing: `M365-Heatmap.ps1` (optional HTML dashboard)

**Module return contracts** (hashtable keys):
- `Get-GraphReports` → raw report arrays keyed by report var name; `Build-ReportLookups` → indexed lookups
- `Get-TenantSkuInventory` → `SubscribedSkus`, `SkuIdToPartNumber`, `UserLicenseMap`, `UserDisabledPlansMap`, `LkpUserObj`, `LkpSignIn`, `LkpLicAssignment`, `GroupNameCache`, `GroupDirectOverlap`, `GroupLicenseInventory`, `SignInDataLoaded`, `AllUPNs`, `HighPrivRoles`, `LkpMailboxType`, `LkpLitigationHold`, `LkpArchiveStatus`, `LkpAutoExpandingArchive`, `LkpForwardingTarget`, `LkpDeliverAndForward`, `LkpMailboxPrimarySmtp`, `LkpSmtpToUpn`, `CloudPcUsageData`, `CloudPcUsageLoaded`, `LkpCloudPcUsageHours`, `LkpCloudPcDaysSinceSignIn`, `LkpCloudPcNeverSignedIn`, `LkpCloudPcStatus`, `LkpCloudPcType`, `SkuData` (hashtable: `SuiteIncludes`, `PremiumSuites`, `FreeSkuSet`, `PlanCapabilities`, `CopilotProductivitySkus`, `CopilotBusinessSkus`, `CopilotSecuritySkus`, `CopilotStudioSkus`, `CopilotBaseSkus`)
- `Get-ExoData` → `MdoCoverageByUpn`, `MdoPolicyDomains`, `MdoAllTenantSources`, `MdoCoverageChecked`
- `Get-EntraData` → `PimEligibleRoles`, `PimActiveRoles`, `AdminRoles`, `RoleTemplateMembers`, `RoleDefName`, `CaPoliciesIncludeAll`, `CaPoliciesScoped`, `RiskPoliciesIncludeAll`, `RiskPoliciesScoped`, `ManagedDeviceCount`, `ManagedDevicesLoaded`
- `Build-UserContext` → `[UserContext]` or `$null` (null when user is soft-deleted or absent from `SkuInventoryData.LkpUserObj`)
- `Build-UserRow` → `[PSCustomObject]` with 94 CSV columns matching monolith output format
- `Build-ExecutiveSummary` → array of `[PSCustomObject]` rows (Tier, Category, Users, Annual Amount, Pct of Spend); tenant-level rows include: Teams Rooms Pro→Basic optimization (capped at 25 Basic slots), Business 300-seat cap warning (fires at ≥255 consumed Business-family seats)
<!-- END AUTO-MANAGED -->

<!-- AUTO-MANAGED: conventions -->
## Conventions

- **Supabase client**: Import from `lib/supabase.js` — do not instantiate directly; throws on missing env vars
- **Env vars**: `.env` is gitignored — never commit; required vars: `SUPABASE_URL`, `SUPABASE_ANON_KEY`
- **Node.js module format**: CommonJS (`"type": "commonjs"` in package.json)
- **PS class imports**: `using module .\modules\Classes.psm1` must be the very first statement in the file (before `param()`, `#Requires`, everything) — PowerShell resolves class types at parse time and will fail if `using module` appears after any other statement
- **PS function imports**: Use `Import-Module "$PSScriptRoot\modules\<Name>.psm1" -Force` for function-only modules
- **Scenario contract**: Each `scenarios/*.ps1` must return a hashtable with keys: `Tag`, `Category`, `Tier`, `Confidence`, `Priority`, `Evaluate` (scriptblock); `DependsOn` is optional
- **Connection.psm1**: Cert auth only — interactive login fallback removed; throws if `LOA-Connection.json` not found in 4 candidate paths or missing `ClientId`/`TenantId`/`CertificateThumbprint`; `UseCertAuth` flag removed from return hashtable
- **Connect-LOA call**: Always invoke with explicit `-Params @{SkipEXO=...; NoExcel=...; AutoInstallModules=...; KeepHashedUPNs=...; ClientId=...; TenantId=...; CertificateThumbprint=...; CertificatePath=...; CertificatePassword=...; ScriptRoot=...}` — bare `Connect-LOA` omits required keys and will fail at runtime
- **Module data passing**: All collection modules return a plain `@{}` hashtable; orchestrator unpacks and passes relevant keys to downstream modules
- **Graph retry**: Use `Invoke-GraphWithRetry` (Helpers.psm1) for all Graph API calls — handles 429/5xx with exponential backoff up to 5 retries
- **Assessment tone**: All recommendation text must be advisory ("consider whether", "review whether", "may be a candidate for") — never directive ("remove", "downgrade to"). The LOA presents options, not decisions
- **Pester tests**: Run with `pwsh -Command "Invoke-Pester -Path ./tests"` — 95 tests across 7 files covering Classes, Helpers, ScenarioEngine, GraphCollection, UserContext, Scenarios, StubModules
- **Logging**: `Write-Log` supports INFO/WARN/ERROR/DEBUG levels; DEBUG gated by `$script:VerboseLog`; `Initialize-LogFile` creates log with run header
<!-- END AUTO-MANAGED -->

<!-- AUTO-MANAGED: patterns -->
## Patterns

- **Env loading**: `require('dotenv').config()` in JS files
- **Scenario Evaluate signature**: `param([UserContext]$ctx, [hashtable]$priorResults, [hashtable]$tenantCtx)` — return `[Recommendation]`, `[Recommendation[]]`, or `$null`
- **Recommendation tiers**: Tier 1 = full removal, Tier 2 = right-sizing, Tier 3 = compliance cost
- **Primary category selection**: Lowest `Priority` integer among fired recommendations wins
- **Build-UserContext skip conditions**: Returns `$null` (skip user) when `Is Deleted` is `True`/`Yes` in the ActiveUser report row, or when the UPN is absent from `SkuInventoryData.LkpUserObj`
- **Per-user CA/MDO matching**: Done in orchestrator per-user loop (not in Build-UserContext) because it requires iterating tenant-wide policy lists against each user's group membership and UPN domain
- **Savings cap**: OutputWriter caps per-user savings at AnnualCost to prevent Tier 2 accumulation exceeding total license cost; Tier 1 overrides with full AnnualCost
- **Post-processors**: M365-Heatmap.ps1, M365-SummaryXLS.ps1, M365-AssessmentDoc.ps1 are standalone scripts that read CSVs — OutputWriter must produce columns matching their data contract
- **Scenario DependsOn**: Declare data dependencies as `DependsOn = @('SignInData', 'ActivityData')` — engine gates evaluation when declared data is unavailable; omit or use `@()` for no dependencies
- **Secondary recommendation tags**: Scenarios may emit multiple `[Recommendation]` objects with different tags (e.g. 040-Dormant emits both DORMANT and AUTOMATION_ACCOUNT/DORMANT_ADMIN); primary category is determined by lowest Priority among fired results
- **TenantContext keys**: `SkuData`, `Lookups` (report lookups from Build-ReportLookups), `ReportPeriod`, `ExoConnected`, `AvailableData`, `InactiveSignInDays`, `MdoCoverageChecked`, `UserDisabledPlansMap`; `Lookups` must be passed or downstream scenarios that reference lookup tables will fail
- **Activity thresholds** (M365-LOA-v08.ps1 `$Thresholds`): ExchangeLow=50/High=500, TeamsLow=20/High=200, OneDriveLow=10/High=100, SharePointLow=10/High=100; these feed `EmailIntensity`/`TeamsIntensity`/etc. on UserContext
<!-- END AUTO-MANAGED -->
