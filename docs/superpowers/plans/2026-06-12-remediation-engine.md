# Remediation Engine Implementation Plan (Plan 1 of 3)

> **Status: ✅ Completed and shipped in v0.9.0** (refined in v0.9.1). Historical implementation record — the engine lives at `modules/RemediationEngine.psm1` + `remediation/RemediationActions.json`. Note: per v0.9.1 the deliverables no longer render effort hours / payback bands (fixed-price model); the engine still computes them internally.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build `modules/RemediationEngine.psm1` + `remediation/RemediationActions.json` — the pure transform that turns an audit's per-user CSV rows into a phased remediation plan object (work packages, effort hours, payback bands), fully Pester-tested.

**Architecture:** The engine is a pure function layer: CSV row objects + SKU inventory rows + action metadata in, one plan hashtable out. No I/O except loading its own JSON/config. Renderers (Plan 2: HTML dashboard, Plan 3: docx proposal) consume the plan object and stay thin. Spec: `docs/superpowers/specs/2026-06-12-remediation-plan-design.md`.

**Tech Stack:** PowerShell 7 module + Pester 5 (project conventions: ASCII-only strings, `--` separators, advisory tone, `Export-ModuleMember`, locale-robust decimal parsing).

**Conventions that apply to every task** (from CLAUDE.md / memory):
- Run the FULL suite, not just the new file: `pwsh -Command "Invoke-Pester -Path ./tests"` — must stay green (432 + new).
- ASCII only in .ps1/.psm1 strings (euro sign via `$([char]0x20AC)` if ever needed; the engine emits numbers, not currency strings).
- Commit after each task with a `feat:`/`test:` conventional message.

---

### Task 1: RemediationActions.json — the per-tag metadata file

**Files:**
- Create: `remediation/RemediationActions.json`
- Test: `tests/RemediationEngine.Tests.ps1` (new file, first Describe)

- [ ] **Step 1: Write the failing test**

Create `tests/RemediationEngine.Tests.ps1`:

```powershell
# RemediationEngine.Tests.ps1 -- Pester tests for the remediation plan engine (v0.9).
# Spec: docs/superpowers/specs/2026-06-12-remediation-plan-design.md
BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force
    $script:actionsPath = "$PSScriptRoot\..\remediation\RemediationActions.json"
}

Describe 'RemediationActions.json schema' {
    BeforeAll {
        $script:raw = Get-Content $script:actionsPath -Raw | ConvertFrom-Json
    }

    It 'Has a Settings block with a positive ConfirmationOverheadMin' {
        [int]$script:raw.Settings.ConfirmationOverheadMin | Should -BeGreaterThan 0
    }

    It 'Every action entry carries the required fields with valid values' {
        foreach ($p in $script:raw.Actions.PSObject.Properties) {
            $a = $p.Value
            $a.Action          | Should -Not -BeNullOrEmpty -Because "$($p.Name) needs Action"
            [int]$a.Phase      | Should -BeIn @(1, 2, 3) -Because "$($p.Name) Phase must be 1/2/3"
            [int]$a.EffortBaseMin    | Should -BeGreaterOrEqual 0 -Because "$($p.Name)"
            [int]$a.EffortPerUserMin | Should -BeGreaterOrEqual 0 -Because "$($p.Name)"
            $a.RiskClass       | Should -BeIn @('Low', 'Medium', 'High') -Because "$($p.Name)"
            $a.Steps           | Should -Not -BeNullOrEmpty -Because "$($p.Name) needs Steps"
        }
    }

    It 'Phase 2 entries carry a VerificationQuestion' {
        foreach ($p in $script:raw.Actions.PSObject.Properties) {
            if ([int]$p.Value.Phase -eq 2) {
                $p.Value.VerificationQuestion | Should -Not -BeNullOrEmpty -Because "$($p.Name) is verification-gated"
            }
        }
    }

    It 'Compliance-lane entries are Phase 3' {
        foreach ($p in $script:raw.Actions.PSObject.Properties) {
            if ($p.Value.PSObject.Properties['Lane'] -and $p.Value.Lane -eq 'Compliance') {
                [int]$p.Value.Phase | Should -Be 3 -Because "$($p.Name) compliance work is structural"
            }
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -Command "Invoke-Pester -Path ./tests/RemediationEngine.Tests.ps1 -Output Detailed"`
Expected: FAIL — module `RemediationEngine.psm1` not found (Import-Module throws). That is the correct first failure; the JSON tests cannot run yet.

- [ ] **Step 3: Create a minimal module so the JSON tests can run**

Create `modules/RemediationEngine.psm1` (grows in later tasks):

```powershell
# RemediationEngine.psm1 - Pure transform: audit CSV rows -> phased remediation plan object.
# Consumed by M365-RemediationPlan.ps1 (HTML) and M365-RemediationDoc.ps1 (docx) -- Plan 2/3.
# Spec: docs/superpowers/specs/2026-06-12-remediation-plan-design.md

Export-ModuleMember -Function @()
```

- [ ] **Step 4: Create `remediation/RemediationActions.json`**

Complete content (single source of truth; tags not listed here intentionally fall through to the unplanned-findings appendix — that is the loud-lockstep safety net):

```json
{
  "Settings": {
    "ConfirmationOverheadMin": 120
  },
  "Actions": {
    "DISABLED_ACCOUNT":        { "Action": "Reclaim licenses from disabled accounts", "Phase": 1, "EffortBaseMin": 30, "EffortPerUserMin": 3, "RiskClass": "Low", "Prerequisites": ["No litigation hold (already verified by the audit)"], "Steps": "Remove license assignments; document in change log; release seats to pool" },
    "DISABLED_ACCOUNT_REVIEW": { "Action": "Verify hold status, then reclaim disabled-account licenses", "Phase": 1, "EffortBaseMin": 45, "EffortPerUserMin": 5, "RiskClass": "Medium", "Prerequisites": ["Check litigation hold per mailbox (EXO was not connected during the audit)"], "Steps": "Verify hold status in EXO; remove license where no hold applies" },
    "DISABLED_SHARED_MAILBOX": { "Action": "Unlicense disabled shared mailboxes", "Phase": 1, "EffortBaseMin": 30, "EffortPerUserMin": 4, "RiskClass": "Low", "Prerequisites": ["Mailbox under 50 GB", "Standalone MDO P1 add-on where MDO coverage must remain"], "Steps": "Confirm size and MDO need; remove paid license; keep shared-mailbox object" },
    "NEVER_SIGNED_IN":         { "Action": "Reclaim never-used licenses", "Phase": 1, "EffortBaseMin": 30, "EffortPerUserMin": 3, "RiskClass": "Low", "Prerequisites": ["Confirm account is not pre-provisioned for planned onboarding"], "Steps": "Cross-check with HR onboarding list; remove or reassign license" },
    "GUEST_REVIEW":            { "Action": "Remove paid licenses from guest accounts", "Phase": 1, "EffortBaseMin": 20, "EffortPerUserMin": 4, "RiskClass": "Low", "Prerequisites": ["Confirm guest does not need licensed Power Platform access"], "Steps": "Review guest activity; remove paid SKU; B2B basic access remains" },
    "VIRAL_CLEANUP":           { "Action": "Remove viral/exploratory licenses", "Phase": 1, "EffortBaseMin": 20, "EffortPerUserMin": 2, "RiskClass": "Low", "Prerequisites": [], "Steps": "Remove viral SKUs that overlap the paid suite; prevents provisioning conflicts" },
    "DUPLICATE":               { "Action": "Remove suite-covered standalone licenses", "Phase": 1, "EffortBaseMin": 30, "EffortPerUserMin": 3, "RiskClass": "Low", "Prerequisites": ["Confirm no disabled service plans on the covering suite"], "Steps": "Remove the standalone SKU already included in the assigned suite" },
    "DUPLICATE_REVIEW":        { "Action": "Review and remove likely-duplicate licenses", "Phase": 1, "EffortBaseMin": 45, "EffortPerUserMin": 5, "RiskClass": "Medium", "Prerequisites": ["Resolve unmapped SKU coverage manually first"], "Steps": "Verify coverage of unmapped SKUs; remove confirmed duplicates" },
    "OVERLAPPING":             { "Action": "Remove direct assignments shadowed by group licensing", "Phase": 1, "EffortBaseMin": 30, "EffortPerUserMin": 2, "RiskClass": "Low", "Prerequisites": [], "Steps": "Remove direct assignment; group assignment remains authoritative" },
    "DEFENDER_OVERLAP":        { "Action": "Remove Defender add-ons covered by E5", "Phase": 1, "EffortBaseMin": 30, "EffortPerUserMin": 3, "RiskClass": "Low", "Prerequisites": [], "Steps": "Remove standalone Defender SKU included in the E5 suite" },
    "PBI_PRO_WASTE":           { "Action": "Remove Power BI Pro covered by E5", "Phase": 1, "EffortBaseMin": 20, "EffortPerUserMin": 2, "RiskClass": "Low", "Prerequisites": [], "Steps": "Remove standalone Power BI Pro; E5 entitlement remains" },
    "PBI_OVERLAP":             { "Action": "Resolve Power BI PPU/Pro overlap", "Phase": 2, "EffortBaseMin": 30, "EffortPerUserMin": 6, "RiskClass": "Medium", "Prerequisites": ["Confirm the PPU add-on billing model is not intentional"], "VerificationQuestion": "Is the Pro + PPU combination a deliberate add-on billing choice?", "Steps": "Confirm billing intent; swap to PPU add-on or remove redundant Pro" },
    "ARCHIVE_WASTE":           { "Action": "Remove redundant archive add-ons", "Phase": 1, "EffortBaseMin": 20, "EffortPerUserMin": 2, "RiskClass": "Low", "Prerequisites": [], "Steps": "Remove EOA add-on where Plan 2 archive rights already exist" },
    "REDUNDANT_ARCHIVE":       { "Action": "Remove redundant archive add-ons", "Phase": 1, "EffortBaseMin": 20, "EffortPerUserMin": 2, "RiskClass": "Low", "Prerequisites": [], "Steps": "Remove EOA add-on where Plan 2 archive rights already exist" },
    "OVER_LICENSED_ARCHIVE":   { "Action": "Remove unprovisioned archive add-ons", "Phase": 1, "EffortBaseMin": 20, "EffortPerUserMin": 2, "RiskClass": "Low", "Prerequisites": ["Confirm archive genuinely not needed"], "Steps": "Remove EOA add-on never provisioned for the mailbox" },
    "ENTRA_SUITE_OVERLAP":     { "Action": "Consolidate Entra licensing", "Phase": 1, "EffortBaseMin": 30, "EffortPerUserMin": 3, "RiskClass": "Low", "Prerequisites": [], "Steps": "Remove Governance add-on covered by Entra Suite, or consolidate P2+Governance to Suite" },
    "ENTRA_BUNDLE":            { "Action": "Consolidate Entra licensing", "Phase": 1, "EffortBaseMin": 30, "EffortPerUserMin": 3, "RiskClass": "Low", "Prerequisites": [], "Steps": "Consolidate P2 + Governance to the Entra Suite SKU" },
    "VISIO_SEEDED":            { "Action": "Remove Visio Plan 1 covered by seeded web app", "Phase": 2, "EffortBaseMin": 20, "EffortPerUserMin": 3, "RiskClass": "Low", "Prerequisites": [], "VerificationQuestion": "Does the user need Visio desktop features beyond the seeded web app?", "Steps": "Confirm web-app sufficiency; remove standalone Visio Plan 1" },

    "DORMANT":                 { "Action": "Reclaim dormant-user licenses", "Phase": 2, "EffortBaseMin": 60, "EffortPerUserMin": 5, "RiskClass": "Medium", "Prerequisites": ["Manager confirmation per user", "Check leave/seasonal status with HR"], "VerificationQuestion": "Is this user on leave, seasonal, or departed?", "Steps": "Confirm status with manager/HR; offboard or reclaim license" },
    "STALE_SIGNIN":            { "Action": "Review stale sign-in accounts", "Phase": 2, "EffortBaseMin": 45, "EffortPerUserMin": 4, "RiskClass": "Medium", "Prerequisites": ["Workload activity exists -- verify the access route"], "VerificationQuestion": "How is this user accessing workloads without recent interactive sign-in?", "Steps": "Identify access route (delegation, background sync); right-size or keep" },
    "NO_ACTIVITY":             { "Action": "Reclaim zero-activity licenses", "Phase": 2, "EffortBaseMin": 60, "EffortPerUserMin": 5, "RiskClass": "Medium", "Prerequisites": ["Manager confirmation per user", "Check Power Platform / Copilot web usage manually (invisible to reports)"], "VerificationQuestion": "Does this user work outside the tracked M365 workloads?", "Steps": "Confirm with manager; remove or right-size license" },
    "AUTOMATION_ACCOUNT":      { "Action": "Convert automation accounts to workload identities", "Phase": 2, "EffortBaseMin": 60, "EffortPerUserMin": 15, "RiskClass": "Medium", "Prerequisites": ["Identify the owning team and the automated process"], "VerificationQuestion": "What process uses this account, and can it run as a workload identity?", "Steps": "Identify owner; migrate to app registration/managed identity; reclaim license" },
    "FRONTLINE":               { "Action": "Downgrade web/mobile-only users to F-series", "Phase": 2, "EffortBaseMin": 90, "EffortPerUserMin": 6, "RiskClass": "Medium", "Prerequisites": ["F-series eligibility (screen size / shared-shift device) per Microsoft terms", "User confirmation of no desktop need"], "VerificationQuestion": "Does this user need desktop Office or exceed F-series storage limits?", "Steps": "Confirm eligibility and usage; reassign to F3/F1; monitor first month" },
    "FRONTLINE_RESCUE":        { "Action": "Downgrade archive-holding users to E1/Business Basic", "Phase": 2, "EffortBaseMin": 90, "EffortPerUserMin": 8, "RiskClass": "Medium", "Prerequisites": ["Archive under 50 GB", "Compliance add-on costs netted in the audit figures"], "VerificationQuestion": "Is the archive still required, and does the user need desktop apps?", "Steps": "Confirm archive need; move to E1/BB with archive add-on path" },
    "EXO_RIGHTSIZE":           { "Action": "Downgrade EXO Plan 2 to Plan 1", "Phase": 2, "EffortBaseMin": 30, "EffortPerUserMin": 3, "RiskClass": "Low", "Prerequisites": ["No archive/hold requirement"], "VerificationQuestion": "Will this mailbox need archive or hold features in the next 12 months?", "Steps": "Confirm no archive/hold need; swap Plan 2 for Plan 1" },
    "E3_TO_E1":                { "Action": "Downgrade web/mobile-only E3 users to E1", "Phase": 2, "EffortBaseMin": 60, "EffortPerUserMin": 5, "RiskClass": "Medium", "Prerequisites": ["Mailbox under 50 GB", "User confirmation of no desktop need"], "VerificationQuestion": "Does this user need desktop Office apps?", "Steps": "Confirm usage; reassign E1; verify mail/OneDrive intact" },
    "F3_TO_F1":                { "Action": "Downgrade zero-email F3 users to F1", "Phase": 2, "EffortBaseMin": 45, "EffortPerUserMin": 4, "RiskClass": "Medium", "Prerequisites": ["Zero email and OneDrive usage confirmed over 90 days"], "VerificationQuestion": "Will this user need mailbox or OneDrive access?", "Steps": "Confirm zero usage pattern; reassign F1" },
    "EXO_KIOSK":               { "Action": "Downgrade OWA-only mailboxes to Exchange Kiosk", "Phase": 2, "EffortBaseMin": 30, "EffortPerUserMin": 3, "RiskClass": "Low", "Prerequisites": ["Mailbox under 2 GB", "OWA-only access pattern"], "VerificationQuestion": "Does this user ever use a desktop/mobile mail client?", "Steps": "Confirm OWA-only; swap to Kiosk; verify 2 GB headroom" },
    "BIZ_DOWNGRADE":           { "Action": "Downgrade Business Standard to Business Basic", "Phase": 2, "EffortBaseMin": 45, "EffortPerUserMin": 4, "RiskClass": "Medium", "Prerequisites": ["Web/mobile-only usage confirmed"], "VerificationQuestion": "Does this user need desktop Office apps?", "Steps": "Confirm usage; reassign Business Basic" },
    "BIZ_BASIC_REVIEW":        { "Action": "Downgrade Business Standard to Business Basic", "Phase": 2, "EffortBaseMin": 45, "EffortPerUserMin": 4, "RiskClass": "Medium", "Prerequisites": ["Web/mobile-only usage confirmed"], "VerificationQuestion": "Does this user need desktop Office apps?", "Steps": "Confirm usage; reassign Business Basic" },
    "ENTRA_P2_DOWNGRADE":      { "Action": "Downgrade standalone Entra P2 to P1", "Phase": 2, "EffortBaseMin": 30, "EffortPerUserMin": 2, "RiskClass": "Low", "Prerequisites": ["No PIM eligibility or risk-based CA dependence"], "VerificationQuestion": "Is this user planned for PIM or risk-based CA scope?", "Steps": "Confirm no P2 feature dependence; swap to P1" },
    "WINDOWS_WASTE":           { "Action": "Reclaim Windows licenses from non-Windows users", "Phase": 2, "EffortBaseMin": 30, "EffortPerUserMin": 3, "RiskClass": "Low", "Prerequisites": ["No Windows device planned for the user"], "VerificationQuestion": "Will this user receive a Windows device?", "Steps": "Confirm platform usage; remove standalone Windows SKU" },
    "SHELFWARE":               { "Action": "Reclaim unused add-on licenses", "Phase": 2, "EffortBaseMin": 30, "EffortPerUserMin": 3, "RiskClass": "Low", "Prerequisites": ["Zero add-on activity confirmed over the report period"], "VerificationQuestion": "Is the add-on (Visio/Project/Power BI/Teams Premium) planned for upcoming work?", "Steps": "Confirm no planned use; remove add-on" },
    "E5_VOICE":                { "Action": "Swap unused-voice E5 to No-PSTN variant", "Phase": 2, "EffortBaseMin": 45, "EffortPerUserMin": 3, "RiskClass": "Low", "Prerequisites": ["Zero Teams calling activity confirmed"], "VerificationQuestion": "Is Teams Phone planned for this user?", "Steps": "Confirm zero calling; swap to the no-PSTN E5 variant" },
    "AUDIO_CONF_SHELFWARE":    { "Action": "Swap to no-PSTN-conferencing variant", "Phase": 2, "EffortBaseMin": 45, "EffortPerUserMin": 3, "RiskClass": "Low", "Prerequisites": ["Zero audio-conferencing usage confirmed"], "VerificationQuestion": "Does this user dial into meetings via PSTN?", "Steps": "Confirm zero PSTN conferencing; swap variant" },
    "TEAMS_UNBUNDLING":        { "Action": "Move zero-Teams users to Teams-free suite (EEA)", "Phase": 2, "EffortBaseMin": 90, "EffortPerUserMin": 4, "RiskClass": "Medium", "Prerequisites": ["EEA unbundled SKU availability for the suite", "Zero Teams activity confirmed"], "VerificationQuestion": "Is Teams genuinely unused, or used via another account/route?", "Steps": "Confirm zero Teams usage; swap to the without-Teams suite variant" },
    "CPC_DORMANT":             { "Action": "Reclaim dormant Cloud PC licenses", "Phase": 2, "EffortBaseMin": 30, "EffortPerUserMin": 4, "RiskClass": "Medium", "Prerequisites": ["User confirmation that the Cloud PC is no longer needed"], "VerificationQuestion": "Is the Cloud PC still needed for this user's work pattern?", "Steps": "Confirm with user; deprovision Cloud PC; reclaim license" },
    "CPC_NEVER_SIGNED_IN":     { "Action": "Reclaim never-used Cloud PC licenses", "Phase": 2, "EffortBaseMin": 30, "EffortPerUserMin": 4, "RiskClass": "Low", "Prerequisites": [], "VerificationQuestion": "Was this Cloud PC provisioned for a need that never materialized?", "Steps": "Confirm; deprovision; reclaim license" },
    "CPC_LOW_USAGE":           { "Action": "Review low-usage Cloud PCs", "Phase": 2, "EffortBaseMin": 30, "EffortPerUserMin": 4, "RiskClass": "Medium", "Prerequisites": ["Usage pattern review with the user"], "VerificationQuestion": "Does the usage pattern justify the Cloud PC size/SKU?", "Steps": "Review hours; downsize or reclaim" },
    "COPILOT_RECLAIM":         { "Action": "Reclaim unused Copilot licenses", "Phase": 2, "EffortBaseMin": 30, "EffortPerUserMin": 3, "RiskClass": "Low", "Prerequisites": ["Zero Copilot and zero M365 activity confirmed"], "VerificationQuestion": "Is this user expected to adopt Copilot after training?", "Steps": "Confirm no adoption path; reclaim and reassign to the waitlist" },
    "COPILOT_WATCHLIST":       { "Action": "Copilot adoption intervention or reassignment", "Phase": 2, "EffortBaseMin": 60, "EffortPerUserMin": 5, "RiskClass": "Medium", "Prerequisites": ["Adoption/training decision per user"], "VerificationQuestion": "Train this user or reassign the Copilot seat?", "Steps": "Run adoption check-in; train or reassign the seat" },
    "NEVER_ACTIVATED":         { "Action": "Review never-activated desktop entitlements", "Phase": 2, "EffortBaseMin": 45, "EffortPerUserMin": 4, "RiskClass": "Medium", "Prerequisites": ["Verify alternative Office routes (Cloud PC, Citrix)"], "VerificationQuestion": "Does this user access Office via a route outside the activation reports?", "Steps": "Confirm route; right-size to E1/Business Basic if web-only" },
    "STALE_ACTIVATION":        { "Action": "Review stale desktop activations", "Phase": 2, "EffortBaseMin": 30, "EffortPerUserMin": 3, "RiskClass": "Low", "Prerequisites": [], "VerificationQuestion": "Are the activated devices still in use?", "Steps": "Review device list; deactivate stale installs; right-size if usage stays zero" },
    "LEGACY_SERVICE":          { "Action": "Right-size legacy-protocol service accounts", "Phase": 2, "EffortBaseMin": 60, "EffortPerUserMin": 10, "RiskClass": "Medium", "Prerequisites": ["Identify the consuming system (POP3/IMAP/SMTP)"], "VerificationQuestion": "Which system uses this account, and can it move to a cheaper plan or connector?", "Steps": "Identify consumer; move to Kiosk/Plan 1 or modern auth alternative" },
    "FORWARDING_MAILBOX":      { "Action": "Replace forward-only mailboxes", "Phase": 2, "EffortBaseMin": 45, "EffortPerUserMin": 6, "RiskClass": "Medium", "Prerequisites": ["Confirm the forward target and business owner"], "VerificationQuestion": "Can this forward-only mailbox become a free shared mailbox or transport rule?", "Steps": "Confirm owner; convert to shared mailbox or transport rule; reclaim license" },
    "NON_HUMAN_PREMIUM":       { "Action": "Right-size non-human accounts to EXO Plan 2", "Phase": 2, "EffortBaseMin": 30, "EffortPerUserMin": 4, "RiskClass": "Low", "Prerequisites": ["Confirm no suite feature is in use by the resource"], "VerificationQuestion": "Does this resource mailbox use anything beyond email/calendar?", "Steps": "Confirm usage; swap suite for EXO Plan 2" },
    "EXO_SHELFWARE":           { "Action": "Reclaim zero-activity standalone Exchange licenses", "Phase": 2, "EffortBaseMin": 30, "EffortPerUserMin": 3, "RiskClass": "Low", "Prerequisites": ["Zero email activity confirmed"], "VerificationQuestion": "Is this mailbox needed for receive-only or future use?", "Steps": "Confirm with owner; remove license or convert to shared mailbox" },

    "INACTIVE_HOLD":           { "Action": "Convert held ex-employee mailboxes to Inactive Mailboxes", "Phase": 3, "EffortBaseMin": 120, "EffortPerUserMin": 20, "RiskClass": "High", "Prerequisites": ["Legal/records-owner approval per mailbox", "Qualifying subscription for Inactive Mailbox conversion"], "Steps": "Obtain legal sign-off; delete account while hold is active (creates Inactive Mailbox); reclaim license" },
    "SHARED_MBX_CANDIDATE":    { "Action": "Convert distribution-style mailboxes to shared mailboxes", "Phase": 3, "EffortBaseMin": 60, "EffortPerUserMin": 15, "RiskClass": "Medium", "Prerequisites": ["No litigation hold (verified by audit)", "Identify delegates/owners"], "Steps": "Convert to shared mailbox; assign delegates; reclaim license after conversion" },
    "SUITE_INVERSION":         { "Action": "Consolidate E3 + add-ons to E5", "Phase": 3, "EffortBaseMin": 120, "EffortPerUserMin": 10, "RiskClass": "Medium", "Prerequisites": ["Verify add-on usage", "Confirm EA/CSP E5 pricing"], "Steps": "Validate add-on consumption; execute suite swap; decommission add-ons" },
    "BUNDLE":                  { "Action": "Consolidate component SKUs to M365 bundles", "Phase": 3, "EffortBaseMin": 120, "EffortPerUserMin": 8, "RiskClass": "Medium", "Prerequisites": ["Renewal-date alignment for the component subscriptions"], "Steps": "Plan swap at renewal; assign bundle; decommission components" },
    "BUNDLE_OPPORTUNITY":      { "Action": "Consolidate standalone plans to Business Standard", "Phase": 3, "EffortBaseMin": 90, "EffortPerUserMin": 6, "RiskClass": "Medium", "Prerequisites": ["Business-family seat headroom (300-seat cap)"], "Steps": "Plan consolidation; assign Business Standard; remove standalone plans" },
    "FRANKENSTEIN":            { "Action": "Consolidate stacked add-ons to a suite", "Phase": 3, "EffortBaseMin": 90, "EffortPerUserMin": 8, "RiskClass": "Medium", "Prerequisites": ["Verify every stacked add-on is in use"], "Steps": "Map add-on stack to the covering suite; execute swap" },
    "FRANKENSTEIN_FRONTLINE":  { "Action": "Consolidate stacked add-ons to a suite", "Phase": 3, "EffortBaseMin": 90, "EffortPerUserMin": 8, "RiskClass": "Medium", "Prerequisites": ["Verify every stacked add-on is in use"], "Steps": "Map add-on stack to the covering suite; execute swap" },
    "FRANKENSTEIN_BUNDLE":     { "Action": "Consolidate stacked add-ons to a suite", "Phase": 3, "EffortBaseMin": 90, "EffortPerUserMin": 8, "RiskClass": "Medium", "Prerequisites": ["Verify every stacked add-on is in use"], "Steps": "Map add-on stack to the covering suite; execute swap" },
    "DEVICE_ACCOUNT":          { "Action": "Rescope CA/MDO policies for device accounts", "Phase": 3, "EffortBaseMin": 120, "EffortPerUserMin": 5, "RiskClass": "Medium", "Prerequisites": ["Inventory of kiosk/device accounts and their policy hits"], "Steps": "Create exclusion groups; rescope CA/MDO policies; document the exception model" },

    "COMPLIANCE_GAP":          { "Action": "Close licensing compliance gaps", "Phase": 3, "Lane": "Compliance", "EffortBaseMin": 90, "EffortPerUserMin": 5, "RiskClass": "High", "Prerequisites": ["Decision per population: license up or rescope the policy"], "Steps": "Review CA/MDO/PIM scope per user; buy entitlement or exclude from scope" },
    "PIM_COMPLIANCE":          { "Action": "Close PIM licensing gaps", "Phase": 3, "Lane": "Compliance", "EffortBaseMin": 60, "EffortPerUserMin": 5, "RiskClass": "High", "Prerequisites": ["Confirm PIM eligibility list is current"], "Steps": "Assign Entra P2 to PIM-eligible users or remove eligibility" },
    "CA_COMPLIANCE":           { "Action": "Close Conditional Access licensing gaps", "Phase": 3, "Lane": "Compliance", "EffortBaseMin": 60, "EffortPerUserMin": 4, "RiskClass": "High", "Prerequisites": ["Decision: license up (Entra P1) or rescope the policy"], "Steps": "Assign P1 or exclude population from CA scope" },
    "MDO_COMPLIANCE":          { "Action": "Close Defender for Office licensing gaps", "Phase": 3, "Lane": "Compliance", "EffortBaseMin": 60, "EffortPerUserMin": 4, "RiskClass": "High", "Prerequisites": ["Decision: license up (MDO P1) or rescope the policy"], "Steps": "Assign MDO P1 or exclude population from MDO policy scope" },
    "CA_MDO_COMBINED":         { "Action": "Close combined CA + MDO licensing gaps", "Phase": 3, "Lane": "Compliance", "EffortBaseMin": 90, "EffortPerUserMin": 5, "RiskClass": "High", "Prerequisites": ["Decision per population: license up or rescope"], "Steps": "Assign P1 + MDO P1 or rescope both policy sets" },
    "RISK_CA_COMPLIANCE":      { "Action": "Close risk-based CA licensing gaps", "Phase": 3, "Lane": "Compliance", "EffortBaseMin": 60, "EffortPerUserMin": 4, "RiskClass": "High", "Prerequisites": ["Decision: license up (Entra P2) or remove risk conditions"], "Steps": "Assign P2 or remove risk-based conditions for the population" },
    "INTUNE_ENROLLMENT_GAP":   { "Action": "Close Intune enrollment licensing gaps", "Phase": 3, "Lane": "Compliance", "EffortBaseMin": 60, "EffortPerUserMin": 4, "RiskClass": "High", "Prerequisites": ["Per device: license the user or retire the enrollment"], "Steps": "Assign Intune entitlement or remove the enrolled device" },
    "FRONTLINE_COMPLIANCE":    { "Action": "Resolve F-series desktop-activation violations", "Phase": 3, "Lane": "Compliance", "EffortBaseMin": 60, "EffortPerUserMin": 6, "RiskClass": "High", "Prerequisites": ["Decision per user: upgrade license or remove desktop installs"], "Steps": "Upgrade to a desktop-entitling SKU or deactivate desktop Office installs" }
  }
}
```

- [ ] **Step 5: Run the schema tests**

Run: `pwsh -Command "Invoke-Pester -Path ./tests/RemediationEngine.Tests.ps1 -Output Detailed"`
Expected: PASS (4 tests).

- [ ] **Step 6: Run the FULL suite, then commit**

Run: `pwsh -Command "Invoke-Pester -Path ./tests"` — expected 436 passed, 0 failed.

```bash
git add remediation/RemediationActions.json modules/RemediationEngine.psm1 tests/RemediationEngine.Tests.ps1
git commit -m "feat: remediation action metadata + engine scaffold (v0.9 plan 1, task 1)"
```

---

### Task 2: Loaders — Import-RemediationActions, Get-EngagementConfig, ConvertTo-RemDecimal

**Files:**
- Modify: `modules/RemediationEngine.psm1`
- Test: `tests/RemediationEngine.Tests.ps1` (append Describes)

- [ ] **Step 1: Write the failing tests** (append to `tests/RemediationEngine.Tests.ps1`)

```powershell
Describe 'Import-RemediationActions' {
    It 'Loads Settings and Actions as hashtable-addressable data' {
        $data = Import-RemediationActions -Path $script:actionsPath
        $data.Settings.ConfirmationOverheadMin | Should -BeGreaterThan 0
        $data.Actions.ContainsKey('DISABLED_ACCOUNT') | Should -BeTrue
        $data.Actions['DISABLED_ACCOUNT'].Phase | Should -Be 1
    }
    It 'Throws a clear error for a missing file' {
        { Import-RemediationActions -Path 'Z:\does\not\exist.json' } | Should -Throw '*RemediationActions*'
    }
}

Describe 'Get-EngagementConfig' {
    It 'Returns the default rate when no config file exists' {
        $cfg = Get-EngagementConfig -ScriptRoot $TestDrive
        $cfg.HourlyRateEUR | Should -Be 125
    }
    It 'Reads HourlyRateEUR from LOA-Engagement.json when present' {
        '{ "HourlyRateEUR": 150 }' | Set-Content (Join-Path $TestDrive 'LOA-Engagement.json')
        (Get-EngagementConfig -ScriptRoot $TestDrive).HourlyRateEUR | Should -Be 150
    }
    It 'Falls back to the default on malformed config without throwing' {
        'not-json{{' | Set-Content (Join-Path $TestDrive 'LOA-Engagement.json')
        (Get-EngagementConfig -ScriptRoot $TestDrive).HourlyRateEUR | Should -Be 125
    }
    It 'Ignores a non-positive configured rate' {
        '{ "HourlyRateEUR": 0 }' | Set-Content (Join-Path $TestDrive 'LOA-Engagement.json')
        (Get-EngagementConfig -ScriptRoot $TestDrive).HourlyRateEUR | Should -Be 125
    }
}

Describe 'ConvertTo-RemDecimal (locale-robust CSV amounts)' {
    It 'Parses European format' { ConvertTo-RemDecimal '1.234,56' | Should -Be 1234.56 }
    It 'Parses simple comma decimal' { ConvertTo-RemDecimal '114,96' | Should -Be 114.96 }
    It 'Parses US format' { ConvertTo-RemDecimal '1,234.56' | Should -Be 1234.56 }
    It 'Parses plain dot decimal' { ConvertTo-RemDecimal '114.96' | Should -Be 114.96 }
    It 'Returns 0 for empty/null' {
        ConvertTo-RemDecimal '' | Should -Be 0
        ConvertTo-RemDecimal $null | Should -Be 0
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `pwsh -Command "Invoke-Pester -Path ./tests/RemediationEngine.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Import-RemediationActions` not recognized.

- [ ] **Step 3: Implement in `modules/RemediationEngine.psm1`** (replace the file body, keep the header comment)

```powershell
# RemediationEngine.psm1 - Pure transform: audit CSV rows -> phased remediation plan object.
# Consumed by M365-RemediationPlan.ps1 (HTML) and M365-RemediationDoc.ps1 (docx) -- Plan 2/3.
# Spec: docs/superpowers/specs/2026-06-12-remediation-plan-design.md

function ConvertTo-RemDecimal {
    # KEEP IN SYNC with Parse-Decimal in M365-Heatmap.ps1 -- same locale-robust contract:
    # European (1.234,56 / 114,96), US (1,234.56), plain (114.96), empty -> 0, never throws.
    param([string]$s)
    $s = ("$s" -replace '[€ ]', '').Trim()
    if (-not $s) { return [decimal]0 }
    $v = [decimal]0
    if ($s -match '^[\d.]+,\d{1,2}$') {
        $s2 = $s -replace '\.', '' -replace ',', '.'
        if ([decimal]::TryParse($s2, [System.Globalization.NumberStyles]::Any,
            [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $v }
    }
    $s = $s -replace ',', ''
    if ([decimal]::TryParse($s, [System.Globalization.NumberStyles]::Any,
        [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $v }
    return [decimal]0
}

function Import-RemediationActions {
    <#
    .SYNOPSIS
        Loads remediation/RemediationActions.json into hashtable-addressable form:
        @{ Settings = <psobject>; Actions = @{ TAG -> action definition } }.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "RemediationActions file not found: $Path"
    }
    $raw = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
    $actions = @{}
    foreach ($p in $raw.Actions.PSObject.Properties) { $actions[$p.Name] = $p.Value }
    return @{ Settings = $raw.Settings; Actions = $actions }
}

function Get-EngagementConfig {
    <#
    .SYNOPSIS
        Loads the OPTIONAL, GITIGNORED LOA-Engagement.json. The hourly rate is internal
        only -- it feeds payback banding and is never rendered in any deliverable.
        Missing or malformed config falls back to the default and never blocks a run.
    #>
    [CmdletBinding()]
    param([string]$ScriptRoot = $PSScriptRoot)
    $cfg = @{ HourlyRateEUR = [decimal]125 }
    $path = Join-Path $ScriptRoot 'LOA-Engagement.json'
    if (Test-Path -LiteralPath $path) {
        try {
            $j = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
            if ($j.PSObject.Properties['HourlyRateEUR'] -and [decimal]$j.HourlyRateEUR -gt 0) {
                $cfg.HourlyRateEUR = [decimal]$j.HourlyRateEUR
            }
        } catch {
            Write-Warning "LOA-Engagement.json unreadable -- using default rate. $($_.Exception.Message)"
        }
    }
    return $cfg
}

Export-ModuleMember -Function @(
    'ConvertTo-RemDecimal',
    'Import-RemediationActions',
    'Get-EngagementConfig'
)
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `pwsh -Command "Invoke-Pester -Path ./tests/RemediationEngine.Tests.ps1 -Output Detailed"`
Expected: PASS (15 tests).

- [ ] **Step 5: Full suite + commit**

Run: `pwsh -Command "Invoke-Pester -Path ./tests"` — all green.

```bash
git add modules/RemediationEngine.psm1 tests/RemediationEngine.Tests.ps1
git commit -m "feat: remediation engine loaders + locale-robust decimal parsing (task 2)"
```

---

### Task 3: Effort + payback math

**Files:**
- Modify: `modules/RemediationEngine.psm1`
- Test: `tests/RemediationEngine.Tests.ps1` (append)

- [ ] **Step 1: Write the failing tests**

```powershell
Describe 'Get-PackageEffortHours' {
    BeforeAll {
        $script:def = [PSCustomObject]@{ EffortBaseMin = 30; EffortPerUserMin = 3 }
    }
    It 'Computes base + per-user minutes as hours' {
        # 30 + 3*10 = 60 min = 1.0 h
        Get-PackageEffortHours -ActionDef $script:def -UserCount 10 | Should -Be 1.0
    }
    It 'Rounds UP to the next half hour' {
        # 30 + 3*11 = 63 min -> 1.5 h
        Get-PackageEffortHours -ActionDef $script:def -UserCount 11 | Should -Be 1.5
    }
    It 'Adds the confirmation overhead minutes' {
        # 30 + 3*10 + 120 = 180 min = 3.0 h
        Get-PackageEffortHours -ActionDef $script:def -UserCount 10 -ConfirmationOverheadMin 120 | Should -Be 3.0
    }
}

Describe 'Get-PaybackBand' {
    # Bands: effortEUR / (annualSavings/12) months -> green <1, gold <3, grey <12, none otherwise
    It 'Returns green when payback is under a month' {
        # 12h * 125 = 1500 EUR effort; 21483/12 = 1790/mo -> 0.84 months
        Get-PaybackBand -EffortHours 12 -HourlyRateEUR 125 -AnnualSavingsEUR 21483 | Should -Be 'green'
    }
    It 'Returns gold when payback is under a quarter' {
        # 18h * 125 = 2250; 12000/12 = 1000/mo -> 2.25 months
        Get-PaybackBand -EffortHours 18 -HourlyRateEUR 125 -AnnualSavingsEUR 12000 | Should -Be 'gold'
    }
    It 'Returns grey when payback is under a year' {
        # 10h * 125 = 1250; 2400/12 = 200/mo -> 6.25 months
        Get-PaybackBand -EffortHours 10 -HourlyRateEUR 125 -AnnualSavingsEUR 2400 | Should -Be 'grey'
    }
    It 'Returns none when payback exceeds a year' {
        # 20h * 125 = 2500; 1200/12 = 100/mo -> 25 months
        Get-PaybackBand -EffortHours 20 -HourlyRateEUR 125 -AnnualSavingsEUR 1200 | Should -Be 'none'
    }
    It 'Returns none for zero savings (compliance lane)' {
        Get-PaybackBand -EffortHours 5 -HourlyRateEUR 125 -AnnualSavingsEUR 0 | Should -Be 'none'
    }
    It 'Exact one-month boundary lands in gold (bands are strict less-than)' {
        # 8h * 125 = 1000; 12000/12 = 1000/mo -> exactly 1.0 month
        Get-PaybackBand -EffortHours 8 -HourlyRateEUR 125 -AnnualSavingsEUR 12000 | Should -Be 'gold'
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `pwsh -Command "Invoke-Pester -Path ./tests/RemediationEngine.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not recognized.

- [ ] **Step 3: Implement** (add to `modules/RemediationEngine.psm1`, before `Export-ModuleMember`; add both names to the export list)

```powershell
function Get-PackageEffortHours {
    <#
    .SYNOPSIS
        hours = ceil-to-half-hour((EffortBaseMin + EffortPerUserMin * users + overhead) / 60).
        Deliberately coarse -- scoping-grade estimates; the proposal's methodology
        footnote says so explicitly.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$ActionDef,
        [Parameter(Mandatory)][int]$UserCount,
        [int]$ConfirmationOverheadMin = 0
    )
    $minutes = [double]$ActionDef.EffortBaseMin + ([double]$ActionDef.EffortPerUserMin * $UserCount) + $ConfirmationOverheadMin
    return [double]([math]::Ceiling($minutes / 30) * 0.5)
}

function Get-PaybackBand {
    <#
    .SYNOPSIS
        Payback band from INTERNAL effort cost vs annual savings. The euro effort figure
        is never returned or rendered -- only the band (option C decision in the spec).
        green < 1 month, gold < 1 quarter, grey < 1 year, none otherwise or zero savings.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][decimal]$EffortHours,
        [Parameter(Mandatory)][decimal]$HourlyRateEUR,
        [Parameter(Mandatory)][AllowNull()][decimal]$AnnualSavingsEUR
    )
    if ($AnnualSavingsEUR -le 0) { return 'none' }
    $months = ($EffortHours * $HourlyRateEUR) / ($AnnualSavingsEUR / 12)
    if ($months -lt 1) { return 'green' }
    if ($months -lt 3) { return 'gold' }
    if ($months -lt 12) { return 'grey' }
    return 'none'
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `pwsh -Command "Invoke-Pester -Path ./tests/RemediationEngine.Tests.ps1 -Output Detailed"` — PASS (24 tests).

- [ ] **Step 5: Full suite + commit**

```bash
git add modules/RemediationEngine.psm1 tests/RemediationEngine.Tests.ps1
git commit -m "feat: remediation effort model + payback banding (task 3)"
```

---

### Task 4: Build-RemediationPlan — grouping, phases, single-claimant rule

**Files:**
- Modify: `modules/RemediationEngine.psm1`
- Test: `tests/RemediationEngine.Tests.ps1` (append)

**Contract.** Input: `-UserRows` (objects shaped like the per-user CSV: `'User Principal Name'`, `'Display Name'`, `'Department'`, `'All Tags'` semicolon-joined in scenario-priority order, `'Estimated Annual Savings (EUR)'`, `'Estimated Compliance Cost (EUR)'`), `-ActionData` (from `Import-RemediationActions`), `-Config` (from `Get-EngagementConfig`), optional `-SkuRows` (Task 5). Output hashtable:

```
@{
  Phases         = @( @{ Number=1..3; Packages=@(<pkg>) } * 3 )   # always all 3, possibly empty
  ComplianceLane = @( <pkg with ComplianceCostEUR instead of SavingsEUR> )
  Unplanned      = @( @{ Tag; Users; SavingsEUR; ComplianceCostEUR } )
  Totals         = @{ SavingsEUR; EffortHours; UserCount; Band; ComplianceCostEUR }
}
# <pkg> = @{ Action; Tags=@(); Phase; RiskClass; Prerequisites=@(); Steps; VerificationQuestion;
#            Users=@(@{UPN; Name; Dept; SavingsEUR}); UserCount; SavingsEUR; EffortHours; Band; DeadlineDate }
```

Rules (from the spec): a user joins exactly ONE savings package — the first tag in `All Tags` (scenario-priority order) that has a non-Compliance action entry; their full per-user savings goes to that package (so phase sums == report total). Independently, their compliance cost goes to the package of their first Compliance-lane tag. A savings-bearing user with NO mapped tag lands in `Unplanned` (loud appendix). Identical `Action` strings within the same phase merge into one package (e.g. the three FRANKENSTEIN tags).

- [ ] **Step 1: Write the failing tests**

```powershell
Describe 'Build-RemediationPlan -- grouping and single-claimant rule' {
    BeforeAll {
        $script:actionData = Import-RemediationActions -Path $script:actionsPath
        $script:cfg = @{ HourlyRateEUR = [decimal]125 }
        function script:New-Row {
            param($UPN, $Tags, $Savings = '0', $Comp = '0')
            [PSCustomObject]@{
                'User Principal Name' = $UPN; 'Display Name' = $UPN.Split('@')[0]; 'Department' = 'IT'
                'All Tags' = $Tags
                'Estimated Annual Savings (EUR)' = $Savings
                'Estimated Compliance Cost (EUR)' = $Comp
            }
        }
    }

    It 'Assigns a user to the package of their FIRST mapped tag only' {
        $rows = @( (New-Row 'a@c.com' 'DISABLED_ACCOUNT;MAILBOX_STORAGE' '500') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $p1 = ($plan.Phases | Where-Object Number -eq 1).Packages
        $p1.Count | Should -Be 1
        $p1[0].UserCount | Should -Be 1
        $p1[0].SavingsEUR | Should -Be 500
    }

    It 'Phase savings sums equal the input total (no double counting)' {
        $rows = @(
            (New-Row 'a@c.com' 'DISABLED_ACCOUNT' '500')
            (New-Row 'b@c.com' 'DORMANT;EXO_RIGHTSIZE' '300')      # both mapped -> DORMANT claims all 300
            (New-Row 'c@c.com' 'SUITE_INVERSION' '200')
        )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $sum = ($plan.Phases | ForEach-Object { $_.Packages } | Measure-Object -Property SavingsEUR -Sum).Sum
        $sum | Should -Be 1000
        $plan.Totals.SavingsEUR | Should -Be 1000
    }

    It 'Skips informational tags and claims via the first MAPPED tag' {
        # USAGE_OBSERVATION is deliberately absent from RemediationActions.json
        $rows = @( (New-Row 'a@c.com' 'USAGE_OBSERVATION;DORMANT' '300') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        ($plan.Phases | Where-Object Number -eq 2).Packages[0].SavingsEUR | Should -Be 300
        $plan.Unplanned.Count | Should -Be 0
    }

    It 'Routes savings-bearing users with no mapped tag to Unplanned' {
        $rows = @( (New-Row 'a@c.com' 'SOME_FUTURE_TAG' '400') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $plan.Unplanned.Count | Should -Be 1
        $plan.Unplanned[0].Tag | Should -Be 'SOME_FUTURE_TAG'
        $plan.Unplanned[0].SavingsEUR | Should -Be 400
        ($plan.Phases | ForEach-Object { $_.Packages }).Count | Should -Be 0
    }

    It 'Ignores zero-value users with no mapped tag (no Unplanned noise)' {
        $rows = @( (New-Row 'a@c.com' 'USAGE_OBSERVATION' '0') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $plan.Unplanned.Count | Should -Be 0
    }

    It 'Routes compliance cost to the compliance lane independently of savings' {
        $rows = @( (New-Row 'a@c.com' 'DORMANT;CA_COMPLIANCE' '300' '74') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        ($plan.Phases | Where-Object Number -eq 2).Packages[0].SavingsEUR | Should -Be 300
        $plan.ComplianceLane.Count | Should -Be 1
        $plan.ComplianceLane[0].ComplianceCostEUR | Should -Be 74
        $plan.ComplianceLane[0].Band | Should -Be 'none'
    }

    It 'Merges tags sharing an Action into one package' {
        $rows = @(
            (New-Row 'a@c.com' 'FRANKENSTEIN' '100')
            (New-Row 'b@c.com' 'FRANKENSTEIN_FRONTLINE' '150')
        )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        $p3 = ($plan.Phases | Where-Object Number -eq 3).Packages
        $p3.Count | Should -Be 1
        $p3[0].UserCount | Should -Be 2
        $p3[0].SavingsEUR | Should -Be 250
        ($p3[0].Tags | Sort-Object) | Should -Be @('FRANKENSTEIN', 'FRANKENSTEIN_FRONTLINE')
    }

    It 'Applies the Phase 2 confirmation overhead exactly once per package' {
        $rows = @( (New-Row 'a@c.com' 'DORMANT' '300'), (New-Row 'b@c.com' 'DORMANT' '300') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        # DORMANT: base 60 + 2*5 + overhead 120 = 190 min -> ceil to 3.5 h
        ($plan.Phases | Where-Object Number -eq 2).Packages[0].EffortHours | Should -Be 3.5
    }

    It 'Always returns all three phases, empty ones included' {
        $plan = Build-RemediationPlan -UserRows @() -ActionData $script:actionData -Config $script:cfg
        $plan.Phases.Count | Should -Be 3
        ($plan.Phases | ForEach-Object { $_.Packages }).Count | Should -Be 0
        $plan.Totals.SavingsEUR | Should -Be 0
        $plan.Totals.EffortHours | Should -Be 0
    }

    It 'Computes a band per package and a combined total band' {
        $rows = @( (New-Row 'a@c.com' 'DISABLED_ACCOUNT' '21483') )
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $script:actionData -Config $script:cfg
        ($plan.Phases | Where-Object Number -eq 1).Packages[0].Band | Should -Be 'green'
        $plan.Totals.Band | Should -Be 'green'
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `pwsh -Command "Invoke-Pester -Path ./tests/RemediationEngine.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Build-RemediationPlan` not recognized.

- [ ] **Step 3: Implement** (add to the module; export `Build-RemediationPlan`)

```powershell
function Build-RemediationPlan {
    <#
    .SYNOPSIS
        Pure transform: per-user audit rows -> phased remediation plan object.
        Single-claimant rule: each user joins exactly ONE savings package (their first
        mapped non-Compliance tag in All Tags scenario-priority order), carrying their
        full capped per-user savings -- so phase sums always equal the report total.
        Compliance cost routes independently to the first Compliance-lane tag.
        Savings/compliance-bearing users with no mapped tag land in Unplanned (the
        loud appendix -- a new scenario must never silently vanish from proposals).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$UserRows,
        [array]$SkuRows = @(),
        [Parameter(Mandatory)][hashtable]$ActionData,
        [hashtable]$Config = @{ HourlyRateEUR = [decimal]125 }
    )

    $actions  = $ActionData.Actions
    $overhead = [int]$ActionData.Settings.ConfirmationOverheadMin
    $rate     = [decimal]$Config.HourlyRateEUR

    # Accumulators keyed by "<Phase>|<Action>" so same-Action tags merge
    $pkgAcc  = @{}   # key -> @{ Def; Phase; Tags(HashSet); Users(List) ; SavingsEUR }
    $compAcc = @{}   # same shape, ComplianceCostEUR instead of SavingsEUR
    $unplanned = @{} # tag -> @{ Users; SavingsEUR; ComplianceCostEUR }

    foreach ($row in $UserRows) {
        $tags = @("$($row.'All Tags')" -split '\s*;\s*' | Where-Object { $_ })
        if ($tags.Count -eq 0) { continue }
        $savings = ConvertTo-RemDecimal $row.'Estimated Annual Savings (EUR)'
        $comp    = ConvertTo-RemDecimal $row.'Estimated Compliance Cost (EUR)'
        $userObj = @{
            UPN  = "$($row.'User Principal Name')"
            Name = "$($row.'Display Name')"
            Dept = "$($row.'Department')"
            SavingsEUR = $savings
        }

        $savTag  = $tags | Where-Object { $actions.ContainsKey($_) -and -not ($actions[$_].PSObject.Properties['Lane'] -and $actions[$_].Lane -eq 'Compliance') } | Select-Object -First 1
        $compTag = $tags | Where-Object { $actions.ContainsKey($_) -and  ($actions[$_].PSObject.Properties['Lane'] -and $actions[$_].Lane -eq 'Compliance') } | Select-Object -First 1

        if ($savTag) {
            $def = $actions[$savTag]
            $key = "$($def.Phase)|$($def.Action)"
            if (-not $pkgAcc.ContainsKey($key)) {
                $pkgAcc[$key] = @{
                    Def = $def; Phase = [int]$def.Phase
                    Tags = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                    Users = [System.Collections.Generic.List[object]]::new()
                    SavingsEUR = [decimal]0
                }
            }
            [void]$pkgAcc[$key].Tags.Add($savTag)
            $pkgAcc[$key].Users.Add($userObj)
            $pkgAcc[$key].SavingsEUR += $savings
        } elseif ($savings -gt 0) {
            $t = $tags[0]
            if (-not $unplanned.ContainsKey($t)) { $unplanned[$t] = @{ Tag = $t; Users = 0; SavingsEUR = [decimal]0; ComplianceCostEUR = [decimal]0 } }
            $unplanned[$t].Users++; $unplanned[$t].SavingsEUR += $savings
        }

        if ($compTag) {
            $def = $actions[$compTag]
            $key = "C|$($def.Action)"
            if (-not $compAcc.ContainsKey($key)) {
                $compAcc[$key] = @{
                    Def = $def; Phase = [int]$def.Phase
                    Tags = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                    Users = [System.Collections.Generic.List[object]]::new()
                    ComplianceCostEUR = [decimal]0
                }
            }
            [void]$compAcc[$key].Tags.Add($compTag)
            $compAcc[$key].Users.Add($userObj)
            $compAcc[$key].ComplianceCostEUR += $comp
        } elseif ($comp -gt 0 -and -not $savTag) {
            $t = $tags[0]
            if (-not $unplanned.ContainsKey($t)) { $unplanned[$t] = @{ Tag = $t; Users = 0; SavingsEUR = [decimal]0; ComplianceCostEUR = [decimal]0 } }
            $unplanned[$t].Users++; $unplanned[$t].ComplianceCostEUR += $comp
        }
    }

    # Materialize packages as PSCustomObjects -- Measure-Object/Sort-Object property
    # resolution and the renderers (Plans 2/3) need real properties, not hashtable keys
    $newPackage = {
        param($acc, [bool]$isCompliance)
        $def = $acc.Def
        $ovh = if (-not $isCompliance -and [int]$def.Phase -eq 2) { $overhead } else { 0 }
        $hours = Get-PackageEffortHours -ActionDef $def -UserCount $acc.Users.Count -ConfirmationOverheadMin $ovh
        $sav = if ($isCompliance) { [decimal]0 } else { $acc.SavingsEUR }
        [PSCustomObject]@{
            Action = "$($def.Action)"
            Tags   = @($acc.Tags)
            Phase  = [int]$def.Phase
            RiskClass = "$($def.RiskClass)"
            Prerequisites = @($def.Prerequisites)
            Steps  = "$($def.Steps)"
            VerificationQuestion = if ($def.PSObject.Properties['VerificationQuestion']) { "$($def.VerificationQuestion)" } else { '' }
            Users  = @($acc.Users)
            UserCount = $acc.Users.Count
            SavingsEUR = $sav
            ComplianceCostEUR = if ($isCompliance) { $acc.ComplianceCostEUR } else { [decimal]0 }
            EffortHours = $hours
            Band = Get-PaybackBand -EffortHours $hours -HourlyRateEUR $rate -AnnualSavingsEUR $sav
            DeadlineDate = $null   # attached in the pool/deadline pass (Task 5)
        }
    }

    $phases = foreach ($n in 1..3) {
        $pkgs = @($pkgAcc.Values | Where-Object { $_.Phase -eq $n } |
            ForEach-Object { & $newPackage $_ $false } |
            Sort-Object -Property SavingsEUR -Descending)
        [PSCustomObject]@{ Number = $n; Packages = $pkgs }
    }
    $compliance = @($compAcc.Values | ForEach-Object { & $newPackage $_ $true } |
        Sort-Object -Property ComplianceCostEUR -Descending)

    $totSav   = [decimal](($phases | ForEach-Object { $_.Packages } | Measure-Object -Property SavingsEUR -Sum).Sum + 0)
    $totHours = [decimal](($phases | ForEach-Object { $_.Packages } | Measure-Object -Property EffortHours -Sum).Sum + 0)
    $totUsers = [int](($phases | ForEach-Object { $_.Packages } | Measure-Object -Property UserCount -Sum).Sum + 0)
    $totComp  = [decimal](($compliance | Measure-Object -Property ComplianceCostEUR -Sum).Sum + 0)

    return @{
        Phases = @($phases)
        ComplianceLane = $compliance
        Unplanned = @($unplanned.Values | ForEach-Object { [PSCustomObject]$_ } | Sort-Object -Property SavingsEUR -Descending)
        Totals = @{
            SavingsEUR = $totSav
            EffortHours = $totHours
            UserCount = $totUsers
            ComplianceCostEUR = $totComp
            Band = Get-PaybackBand -EffortHours $totHours -HourlyRateEUR $rate -AnnualSavingsEUR $totSav
        }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `pwsh -Command "Invoke-Pester -Path ./tests/RemediationEngine.Tests.ps1 -Output Detailed"` — PASS (34 tests).

- [ ] **Step 5: Full suite + commit**

```bash
git add modules/RemediationEngine.psm1 tests/RemediationEngine.Tests.ps1
git commit -m "feat: Build-RemediationPlan grouping, phases, single-claimant rule (task 4)"
```

---

### Task 5: Unassigned-pool package + renewal deadlines

**Files:**
- Modify: `modules/RemediationEngine.psm1` (extend `Build-RemediationPlan`)
- Test: `tests/RemediationEngine.Tests.ps1` (append)

**Contract.** `-SkuRows` are SkuInventory CSV rows: `'SkuPartNumber'`, `'Friendly Name'`, `'AppliesTo'`, `'Total'`, `'ConsumedUnits'`, `'Available'`, `'Monthly Unit Price (EUR)'`, `'Next Lifecycle Date'` (dd/MM/yyyy or empty), `'Subscription Status'`, `'Is Trial'`. A synthetic Phase-1 package "True-down unassigned licenses" aggregates SKUs with `Available > 0`, price `> 0`, `AppliesTo -ne 'Company'`. Savings = sum(Available x price x 12). Deadline = earliest parseable `Next Lifecycle Date` among contributing Enabled SKUs (dd/MM/yyyy, InvariantCulture, ParseExact). The package's `Users` list holds SKU pseudo-entries (`UPN` = partnumber, `Name` = friendly name, `SavingsEUR` = that SKU's reclaim value) so renderers reuse the same modal.

- [ ] **Step 1: Write the failing tests**

```powershell
Describe 'Build-RemediationPlan -- unassigned pool package' {
    BeforeAll {
        $script:actionData2 = Import-RemediationActions -Path $script:actionsPath
        $script:cfg2 = @{ HourlyRateEUR = [decimal]125 }
        function script:New-SkuRow {
            param($Part, $Friendly, $Avail, $Price, $AppliesTo = 'User', $Lifecycle = '', $Status = 'Enabled')
            [PSCustomObject]@{
                'SkuPartNumber' = $Part; 'Friendly Name' = $Friendly; 'AppliesTo' = $AppliesTo
                'Total' = 100; 'ConsumedUnits' = (100 - $Avail); 'Available' = $Avail
                'Monthly Unit Price (EUR)' = $Price
                'Next Lifecycle Date' = $Lifecycle; 'Subscription Status' = $Status; 'Is Trial' = 'False'
            }
        }
    }

    It 'Builds a Phase 1 pool package from paid unassigned seats' {
        $sku = @( (New-SkuRow 'SPE_E3' 'Microsoft 365 E3' 5 '33.10') )
        $plan = Build-RemediationPlan -UserRows @() -SkuRows $sku -ActionData $script:actionData2 -Config $script:cfg2
        $pool = ($plan.Phases | Where-Object Number -eq 1).Packages | Where-Object { $_.Tags -contains 'UNASSIGNED_POOL' }
        $pool | Should -Not -BeNullOrEmpty
        $pool.SavingsEUR | Should -Be ([decimal](5 * 33.10 * 12))
        $pool.UserCount | Should -Be 1   # one contributing SKU
    }

    It 'Filters free, zero-price, and AppliesTo=Company SKUs (mirrors exec-summary pool rule)' {
        $sku = @(
            (New-SkuRow 'FLOW_FREE' 'Power Automate Free' 50 '0')
            (New-SkuRow 'CDS_FILE_CAPACITY' 'Dataverse Capacity' 3 '10.00' 'Company')
        )
        $plan = Build-RemediationPlan -UserRows @() -SkuRows $sku -ActionData $script:actionData2 -Config $script:cfg2
        @(($plan.Phases | Where-Object Number -eq 1).Packages) | Should -BeNullOrEmpty
    }

    It 'Attaches the earliest Enabled renewal date as the deadline' {
        $sku = @(
            (New-SkuRow 'SPE_E3' 'Microsoft 365 E3' 5 '33.10' 'User' '27/06/2026')
            (New-SkuRow 'EXCHANGEENTERPRISE' 'Exchange Online (Plan 2)' 2 '7.10' 'User' '15/06/2026')
            (New-SkuRow 'OLD_SKU' 'Legacy' 1 '5.00' 'User' '01/01/2026' 'Suspended')  # ignored: not Enabled
        )
        $plan = Build-RemediationPlan -UserRows @() -SkuRows $sku -ActionData $script:actionData2 -Config $script:cfg2
        $pool = ($plan.Phases | Where-Object Number -eq 1).Packages | Where-Object { $_.Tags -contains 'UNASSIGNED_POOL' }
        $pool.DeadlineDate | Should -Be '15/06/2026'
    }

    It 'Pool savings are included in plan totals' {
        $sku = @( (New-SkuRow 'SPE_E3' 'Microsoft 365 E3' 5 '33.10') )
        $plan = Build-RemediationPlan -UserRows @() -SkuRows $sku -ActionData $script:actionData2 -Config $script:cfg2
        $plan.Totals.SavingsEUR | Should -Be ([decimal](5 * 33.10 * 12))
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `pwsh -Command "Invoke-Pester -Path ./tests/RemediationEngine.Tests.ps1 -Output Detailed"`
Expected: FAIL — pool package not produced.

- [ ] **Step 3: Implement** — inside `Build-RemediationPlan`, insert this block AFTER the user-row loop and BEFORE "# Materialize packages":

```powershell
    # -- Unassigned-pool true-down package (Phase 1, synthetic tag UNASSIGNED_POOL) --
    # Mirrors the exec-summary Pool-Waste rule: paid, user-assignable SKUs only.
    if ($SkuRows.Count -gt 0) {
        $poolSkus = [System.Collections.Generic.List[object]]::new()
        [decimal]$poolSavings = 0
        $poolDeadline = $null; $poolDeadlineDt = [datetime]::MaxValue
        foreach ($s in $SkuRows) {
            $avail = 0; [void][int]::TryParse(("$($s.'Available')" -replace '[^-\d]', ''), [ref]$avail)
            $price = ConvertTo-RemDecimal $s.'Monthly Unit Price (EUR)'
            if ($avail -le 0 -or $price -le 0) { continue }
            if ("$($s.'AppliesTo')" -eq 'Company') { continue }
            $skuSave = [decimal]($avail * $price * 12)
            $poolSavings += $skuSave
            $poolSkus.Add(@{ UPN = "$($s.'SkuPartNumber')"; Name = "$($s.'Friendly Name')"; Dept = "$avail unassigned seat(s)"; SavingsEUR = $skuSave })
            if ("$($s.'Subscription Status')" -eq 'Enabled' -and "$($s.'Next Lifecycle Date')") {
                $dt = [datetime]::MinValue
                if ([datetime]::TryParseExact("$($s.'Next Lifecycle Date')", 'dd/MM/yyyy',
                    [System.Globalization.CultureInfo]::InvariantCulture,
                    [System.Globalization.DateTimeStyles]::None, [ref]$dt) -and $dt -lt $poolDeadlineDt) {
                    $poolDeadlineDt = $dt; $poolDeadline = "$($s.'Next Lifecycle Date')"
                }
            }
        }
        if ($poolSkus.Count -gt 0) {
            $poolHours = [double]([math]::Ceiling((30 + 5 * $poolSkus.Count) / 30) * 0.5)
            $poolPackage = [PSCustomObject]@{
                Action = 'True-down unassigned licenses'
                Tags = @('UNASSIGNED_POOL')
                Phase = 1
                RiskClass = 'Low'
                Prerequisites = @('Confirm seats are not reserved for planned onboarding', 'Annual subscriptions true down at renewal -- act before the deadline')
                Steps = 'Reduce seat counts at the next renewal; reassign reclaimed seats before buying new ones'
                VerificationQuestion = ''
                Users = @($poolSkus)
                UserCount = $poolSkus.Count
                SavingsEUR = $poolSavings
                ComplianceCostEUR = [decimal]0
                EffortHours = $poolHours
                Band = Get-PaybackBand -EffortHours $poolHours -HourlyRateEUR $rate -AnnualSavingsEUR $poolSavings
                DeadlineDate = $poolDeadline
            }
        } else { $poolPackage = $null }
    } else { $poolPackage = $null }
```

(Note: `$poolPackage = $null` must also be initialized once before this whole block so the variable always exists.)

Then change the phase-materialization loop to append the pool package to Phase 1:

```powershell
    $phases = foreach ($n in 1..3) {
        $pkgs = @($pkgAcc.Values | Where-Object { $_.Phase -eq $n } |
            ForEach-Object { & $newPackage $_ $false })
        if ($n -eq 1 -and $poolPackage) { $pkgs = @($pkgs) + @($poolPackage) }
        $pkgs = @($pkgs | Sort-Object -Property SavingsEUR -Descending)
        [PSCustomObject]@{ Number = $n; Packages = $pkgs }
    }
```

(The totals block after it needs no change — it sums `$phases`.)

- [ ] **Step 4: Run tests to verify they pass**

Run: `pwsh -Command "Invoke-Pester -Path ./tests/RemediationEngine.Tests.ps1 -Output Detailed"` — PASS (38 tests).

- [ ] **Step 5: Full suite + commit**

```bash
git add modules/RemediationEngine.psm1 tests/RemediationEngine.Tests.ps1
git commit -m "feat: unassigned-pool true-down package with renewal deadlines (task 5)"
```

---

### Task 6: Real-data smoke + tag-coverage guard + wrap-up

**Files:**
- Modify: `tests/RemediationEngine.Tests.ps1` (append final Describe)

- [ ] **Step 1: Add a tag-coverage lockstep test** — every savings-bearing scenario tag that the engine SHOULD plan must be present in RemediationActions.json (this list is the curated design intent from the spec; new scenarios extend it deliberately):

```powershell
Describe 'RemediationActions coverage lockstep' {
    It 'Covers every remediation-relevant tag from the spec phase rules' {
        $data = Import-RemediationActions -Path $script:actionsPath
        $required = @(
            'DISABLED_ACCOUNT','DISABLED_ACCOUNT_REVIEW','DISABLED_SHARED_MAILBOX','NEVER_SIGNED_IN',
            'GUEST_REVIEW','VIRAL_CLEANUP','DUPLICATE','DUPLICATE_REVIEW','OVERLAPPING','DEFENDER_OVERLAP',
            'PBI_PRO_WASTE','PBI_OVERLAP','ARCHIVE_WASTE','REDUNDANT_ARCHIVE','OVER_LICENSED_ARCHIVE',
            'ENTRA_SUITE_OVERLAP','ENTRA_BUNDLE','VISIO_SEEDED',
            'DORMANT','STALE_SIGNIN','NO_ACTIVITY','AUTOMATION_ACCOUNT','FRONTLINE','FRONTLINE_RESCUE',
            'EXO_RIGHTSIZE','E3_TO_E1','F3_TO_F1','EXO_KIOSK','BIZ_DOWNGRADE','BIZ_BASIC_REVIEW',
            'ENTRA_P2_DOWNGRADE','WINDOWS_WASTE','SHELFWARE','E5_VOICE','AUDIO_CONF_SHELFWARE',
            'TEAMS_UNBUNDLING','CPC_DORMANT','CPC_NEVER_SIGNED_IN','CPC_LOW_USAGE',
            'COPILOT_RECLAIM','COPILOT_WATCHLIST','NEVER_ACTIVATED','STALE_ACTIVATION',
            'LEGACY_SERVICE','FORWARDING_MAILBOX','NON_HUMAN_PREMIUM','EXO_SHELFWARE',
            'INACTIVE_HOLD','SHARED_MBX_CANDIDATE','SUITE_INVERSION','BUNDLE','BUNDLE_OPPORTUNITY',
            'FRANKENSTEIN','FRANKENSTEIN_FRONTLINE','FRANKENSTEIN_BUNDLE','DEVICE_ACCOUNT',
            'COMPLIANCE_GAP','PIM_COMPLIANCE','CA_COMPLIANCE','MDO_COMPLIANCE','CA_MDO_COMBINED',
            'RISK_CA_COMPLIANCE','INTUNE_ENROLLMENT_GAP','FRONTLINE_COMPLIANCE'
        )
        foreach ($t in $required) {
            $data.Actions.ContainsKey($t) | Should -BeTrue -Because "spec phase rules list $t"
        }
    }
}
```

- [ ] **Step 2: Run the full suite**

Run: `pwsh -Command "Invoke-Pester -Path ./tests"` — all green (432 baseline + ~39 new).

- [ ] **Step 3: Real-data smoke (manual, not a Pester test)** — build a plan from the real 2026-06-12 output and eyeball the shape:

```powershell
pwsh -Command "
Import-Module ./modules/RemediationEngine.psm1 -Force
`$rows = Import-Csv ./output/M365_LicenseOptimization_20260612_101433.csv -Encoding UTF8
`$sku  = Import-Csv ./output/M365_SkuInventory_20260612_101433.csv -Encoding UTF8
`$a = Import-RemediationActions -Path ./remediation/RemediationActions.json
`$plan = Build-RemediationPlan -UserRows `$rows -SkuRows `$sku -ActionData `$a -Config (Get-EngagementConfig -ScriptRoot .)
'Total savings : ' + `$plan.Totals.SavingsEUR
'Total hours   : ' + `$plan.Totals.EffortHours
'Total band    : ' + `$plan.Totals.Band
foreach (`$ph in `$plan.Phases) { 'Phase ' + `$ph.Number + ': ' + `$ph.Packages.Count + ' package(s), ' + ((`$ph.Packages | Measure-Object -Property SavingsEUR -Sum).Sum) + ' EUR/yr' }
'Compliance lane: ' + `$plan.ComplianceLane.Count + ' package(s)'
'Unplanned tags : ' + ((`$plan.Unplanned | ForEach-Object { `$_.Tag }) -join ', ')
"
```

Expected: per-user savings total (excluding the pool package) reconciles with the report's user savings; `Unplanned` lists only informational/not-yet-curated tags — review that list and either accept (informational) or add entries to RemediationActions.json.

- [ ] **Step 4: Per-tranche review + final commit**

Per project workflow: run the code-reviewer agent on the cumulative diff, address findings, then:

```bash
git add -A
git commit -m "feat: remediation engine complete -- coverage lockstep + real-data smoke (task 6)"
```

Update CLAUDE.md (post-commit, per convention) with the new module, JSON, and test-count entries.

---

## Out of scope for this plan

- **Plan 2:** `M365-RemediationPlan.ps1` (HTML dashboard) + orchestrator Stage 6 wiring.
- **Plan 3:** `M365-RemediationDoc.ps1` (docx proposal via node `docx@^9.6.1`).
- `.gitignore` entry for `LOA-Engagement.json` lands in Plan 2 (alongside the wiring commit).
