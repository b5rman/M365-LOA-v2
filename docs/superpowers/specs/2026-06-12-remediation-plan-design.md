# Remediation Plan Deliverables — Design Spec

**Date:** 2026-06-12
**Status:** ✅ Shipped in v0.9.0; refined in v0.9.1 (effort/payback removed for a fixed-price model — see README changelog). Historical design record.
**Target:** M365-LOA v0.9 feature sprint

## Problem

The LOA assessment is advisory by design. Engagements stall after presentation: the
customer agrees with the findings but no one owns the next step, so license changes
never get executed. EASI wants the audit (engagement #1) to convert into a remediation
engagement (engagement #2) executed by EASI.

## Goal

Generate two **standalone** deliverables from an audit run — separate from the existing
assessment heatmap and assessment Word document:

1. `M365_RemediationPlan_<ts>.html` — a remediation dashboard for the proposal conversation
2. `M365_RemediationProposal_<ts>.docx` — a proto-statement-of-work the account manager
   can quote from

Both transform the audit's per-user findings into a **phased work plan with effort
estimates and payback framing**, without ever exposing EASI's hourly rate or an
engagement price (decision: option C — hours + payback bands; rate stays internal).

## Non-goals

- No executable remediation artifacts (scripts that change the tenant). Audit tool stays read-only.
- No engagement pricing in any generated output (no "engagement costs €X"). Internal rate
  computes payback bands only. Flipping to explicit pricing later = printing one more field.
- No new Graph collection. The engine consumes existing CSVs only, so a proposal can be
  produced from any past audit output folder without tenant access.
- No re-aggregation that disagrees with the assessment: phase savings sums must equal the
  report's deduped savings.

## Architecture

```
modules/RemediationEngine.psm1      # Pure transform: CSV rows in -> plan object out (fully Pester-tested)
M365-RemediationPlan.ps1            # Post-processor: plan -> M365_RemediationPlan_<ts>.html
M365-RemediationDoc.ps1             # Post-processor: plan -> M365_RemediationProposal_<ts>.docx (node docx@^9.6.1)
remediation/RemediationActions.json # Per-tag remediation metadata (single source of truth, tracked in git)
LOA-Engagement.json                 # GITIGNORED config: HourlyRateEUR (+ future batch factors)
```

- Both post-processors run automatically at the end of orchestrator Stage 6 (after the
  existing AssessmentDoc step) and are independently runnable against any output folder
  (same auto-discovery + `Resolve-RunFile` run-timestamp pairing as M365-AssessmentDoc.ps1).
- Both renderers consume the **same engine output object** so HTML and docx can never disagree.
- PowerShell 7 (`#Requires -Version 7.0` + UTF-8 BOM convention), ASCII-only strings,
  same XSS hardening (escHtml / ConvertTo-HtmlSafe) and CSP meta pattern as M365-Heatmap.ps1.

## Inputs

1. `M365_LicenseOptimization_<ts>.csv` — per-user rows: `All Tags` (column 95, structured),
   `Recommendation Category` (primary), `Estimated Annual Savings (EUR)`,
   `Estimated Compliance Cost (EUR)`, `Account Enabled`, UPN/display/department.
2. `M365_SkuInventory_<ts>.csv` — unassigned seats (Total/ConsumedUnits/price), renewal
   dates (`Next Lifecycle Date`, `Days Until Expiry`, `Is Trial`, `Subscription Status`)
   for true-down deadlines.
3. `remediation/RemediationActions.json` — see schema below.
4. `LOA-Engagement.json` (optional, gitignored) — `{ "HourlyRateEUR": 125 }`. Missing file
   => built-in default 125, INFO log, never blocks.

## RemediationActions.json schema

One entry per remediation-relevant tag. Tags absent from the file are informational-only
and never become work packages.

```json
{
  "DISABLED_ACCOUNT": {
    "Action": "Reclaim license",
    "Phase": 1,
    "EffortBaseMin": 30,
    "EffortPerUserMin": 3,
    "RiskClass": "Low",
    "Prerequisites": ["Confirm no litigation hold (already verified by audit)"],
    "Steps": "Remove license assignments; document in change log; release seats to pool"
  }
}
```

Fields: `Action` (display name, one work package per Action+Phase), `Phase` (1/2/3),
`EffortBaseMin` + `EffortPerUserMin` (effort model), `RiskClass` (Low/Medium/High),
`Prerequisites` (string array), `Steps` (consultant-facing summary),
optional `VerificationQuestion` (Phase 2: the question to put to the user/manager),
optional `Lane` = `"Compliance"` (Tier-3 cost items — see Compliance lane).

## Phase rules (encoded in the JSON, not inferred at runtime)

- **Phase 1 — Quick wins, no user interaction:** DISABLED_ACCOUNT, DISABLED_SHARED_MAILBOX,
  NEVER_SIGNED_IN, GUEST_REVIEW, VIRAL_CLEANUP, DUPLICATE, OVERLAPPING, DEFENDER_OVERLAP,
  PBI_PRO_WASTE/PBI_OVERLAP, ARCHIVE_WASTE family, plus the **unassigned-pool true-down**
  package built from SkuInventory (free/zero-price/AppliesTo=Company SKUs filtered, same
  rule as the exec summary; renewal deadline attached).
- **Phase 2 — Verification-gated:** DORMANT, STALE_SIGNIN, NO_ACTIVITY, AUTOMATION_ACCOUNT,
  FRONTLINE family, right-sizing family (EXO_RIGHTSIZE, E3_TO_E1, F3_TO_F1, EXO_KIOSK,
  BIZ_DOWNGRADE, ENTRA_P2_DOWNGRADE, WINDOWS_WASTE, SHELFWARE, E5_VOICE,
  AUDIO_CONF_SHELFWARE, TEAMS_UNBUNDLING, CPC family), COPILOT_RECLAIM/COPILOT_WATCHLIST.
  Each package carries a fixed confirmation-round effort overhead and lists its
  VerificationQuestion per user population.
- **Phase 3 — Structural projects:** INACTIVE_HOLD (legal sign-off), SHARED_MBX_CANDIDATE
  conversions, SUITE_INVERSION/BUNDLE/BUNDLE_OPPORTUNITY/FRANKENSTEIN consolidations,
  DEVICE_ACCOUNT CA/MDO policy rescoping, compliance-gap closures (COMPLIANCE_GAP family,
  INTUNE_ENROLLMENT_GAP) in the Compliance lane.

The definitive tag-to-phase mapping lives in the JSON; the list above is the design intent.
Every savings-bearing or compliance-bearing tag emitted by scenarios/*.ps1 must have an
entry or will surface in the unplanned-findings appendix (see Error handling).

## Aggregation rules

- **Single claimant per user:** a user lands in exactly one work package — the one matching
  their PRIMARY category tag (lowest priority, same rule as Get-PrimaryCategory). Secondary
  tags appear only as context notes inside the package. Consequence: sum of phase savings
  == report total savings (assessment and proposal can never diverge).
- **Work package:** group of users sharing an Action (per the primary tag's JSON entry),
  with: user count, recoverable €/yr (sum of per-user Estimated Annual Savings), effort
  hours, risk class, prerequisites, deadline (earliest applicable renewal date for
  true-down-coupled actions), affected-user list.
- **Effort:** `hours = ceil_half_hour((EffortBaseMin + EffortPerUserMin * users) / 60)`;
  Phase 2 packages add one fixed confirmation-round overhead per package (value in the
  JSON header, default 120 min). Methodology footnote states estimates are scoping-grade.
- **Payback band:** `effortEUR = hours * HourlyRateEUR` (internal only);
  `band = effortEUR / (savingsEUR / 12)` months => green `< 1 month`, gold `< 1 quarter`,
  grey `< 1 year`, none `>= 1 year or savings = 0`. The rate and effortEUR are never rendered.
- **Compliance lane:** packages whose findings carry ComplianceCost instead of savings
  render in a separate grey "Compliance investment" lane (cost to de-risk, no payback band,
  never mixed into the savings totals).

## Deliverable 1 — Remediation dashboard (HTML)

Same visual language as the assessment heatmap (dark theme, fonts, palette, escHtml/CSP
hardening, anonymization support for demo use). Layout:

- Header: tenant, audit run date, totals (recoverable €/yr, effort hours, combined payback band)
- Three phase columns of work-package cards: savings, hours, payback bar, user count,
  risk chip, deadline chip ("true-down before 27/06/2026")
- Card click => modal: affected users (name/UPN/dept/per-user savings), step summary,
  prerequisites, verification questions (Phase 2)
- Compliance lane below the phases
- "Unplanned findings" appendix section when applicable

## Deliverable 2 — Remediation proposal (docx)

M365-AssessmentDoc pattern (node `docx@^9.6.1` auto-install, EASI branding assets,
`Resolve-RunFile` pairing, cover-image validation):

1. Executive summary page — the payback story (C-style wording, no rates/prices)
2. One page per phase — packages table: Action / Users / €/yr / Hours / Payback / Deadline
3. Prerequisites & assumptions
4. Methodology footnote — effort estimates are scoping-grade; data from audit run `<ts>`;
   pricing from public list prices unless stated otherwise
5. "Proposed next step" closing page (template text the account manager edits)

## Error handling

- Missing `LOA-Engagement.json` => default HourlyRateEUR 125, INFO log.
- Tag in `All Tags` with savings/compliance value but no RemediationActions.json entry =>
  WARN log + "unplanned findings" appendix in both deliverables (loud lockstep, mirrors
  the tag-map convention; a new scenario added later cannot silently vanish from proposals).
- Empty phase => renders "nothing found — already optimized" (never hidden).
- Malformed CSV cells => ConvertTo-LoaDecimal-style non-throwing parsing (existing helpers).
- Post-processor failures are non-fatal to the audit run (try/catch + WARN in orchestrator,
  same as the other Stage 6 steps).

## Testing

- `tests/RemediationEngine.Tests.ps1`: phase assignment per tag; single-claimant rule
  (phase sums == input total); effort math incl. rounding + Phase 2 overhead; payback
  banding incl. boundary values and savings=0; unknown-tag appendix; missing config
  default; empty input; unassigned-pool package incl. free-SKU filtering and deadline.
- Renderer smoke: regenerate both deliverables against the real 2026-06-12 output and
  inspect (same validation approach used for heatmap changes).
- Orchestrator wiring: Stage 6 calls both post-processors with try/catch (pattern test).
- Standard workflow: implement -> full Pester -> code-reviewer on diff -> commit, per tranche.

## Open items deferred (explicitly out of this spec)

- Customer price-list override (real EA/CSP prices) — Approach 2 companion, separate spec.
- Realized-savings tracker (baseline vs post-remediation delta) — Approach 3, separate spec.
- Explicit engagement pricing (option B) — one-field flip if EASI productizes fixed-price packs.
