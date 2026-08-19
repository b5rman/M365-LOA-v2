# Review guidelines for M365-LOA

This file briefs code reviewers (human or automated) on what matters in this repository.
It is the review-time companion to the developer notes that are not tracked in git.
Prefer findings in sections 1-4 (1-2 carry the most weight); section 6 lists patterns
that are deliberate and should NOT be raised.

## 0. What this code is

PowerShell 7. `M365-LOA-v08.ps1` orchestrates modules under `modules/` and per-scenario
files under `scenarios/`. Each scenario's `Evaluate` block receives one `[UserContext]`
(`$ctx`), the recommendations emitted by earlier scenarios for the same user
(`$priorResults`, keyed by Tag), and tenant-level context (`$tenant`). It returns
`[Recommendation]` objects with `Tag`, `Tier`, `Savings`, `Confidence`, `Text`, and an
extensible `Metadata` bag. `modules/OutputWriter.psm1` turns those into one CSV row per
user; everything downstream (XLSX, HTML dashboards, Word documents) reads that CSV.

The single most important fact for review: **OutputWriter SUMS the `Savings` of every
fired Tier 1/2 recommendation on a row.** Tier 1 (full removal) REPLACES the summed total
with the MAX over the Tier-1 set. So two scenarios booking euros for the same licence, or
for two mutually exclusive replacements of the same seat, silently over-state the
customer's savings. Most real defects in this repository's history are of that class.

## 1. Money correctness -- the findings that matter most

### 1.1 Double-claim classes (each has its own idiom; do not mix them)

- **(a) Same SEAT** -- two scenarios propose mutually exclusive replacements for one user's
  licence. Idiom: a SAVINGS-AWARE defer --
  `$priorResults.ContainsKey('TAG') -and (@($priorResults['TAG'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)`.
  A blocked or hedged prior (Savings=0) is NOT a claim and must leave the alternative live.
- **(b) Same SKU** -- a later scenario books euros an earlier one already claimed on that
  exact licence. Idiom: the producer stamps `Metadata.FlaggedSkus = [string[]]@($sku)`;
  the consumer calls `Test-SkuClaimedByPrior` (or `Get-PriorClaimedSkus`). Flag any
  re-inlined copy of that loop. A scenario that prices only the FIRST qualifying SKU a user
  holds MUST stamp `FlaggedSkus`, otherwise a tag-keyed guard drops an unrelated seat's
  finding.
- **(c) Contradictory ADVICE** -- no double-count, but one card tells the reader to do
  something incompatible with another card on the same seat (buy an add-on for a licence
  being reclaimed, run daily work from a disabled account). Here the correct predicate is
  whatever makes the advice void, which is often PRESENCE-based, not savings-aware.

Review question: "which class is this, and does the predicate match the class?"

### 1.2 A deferral guard must be able to fail

If the prior tag a guard keys on is Savings=0 by construction (e.g. `FRONTLINE_BLOCKED`,
`E5_CONSOLIDATION`), a savings-aware defer on it is a permanent no-op. Flag it. Flag too
any new test that claims to pin such a guard while a with-vs-without run would give
identical pass counts. The converse is NOT a finding: an existing PRESENCE-based
`ContainsKey` defer on such a tag may be the correct class-(c) form (see 1.1 and section
6) -- ask which class it is before proposing savings-awareness.

### 1.3 The Tier-1 trap

A Tier-1 recommendation whose `Savings` is 0 or unset books the FULL `AnnualCost` in
OutputWriter (fallback rule). Therefore:

- never zero a Tier-1 rec's `Savings` in place to express "no saving" -- route it into a
  Tier-2 branch, or gate by Confidence/Text only;
- the only sanctioned exact-figure hatch is `Metadata.NoActRightsizeSave` in
  `050-NoActivity.ps1`, and it REPLACES the row total (so a co-fired Tier-2 rec's euros are
  discarded on that row -- do not propose savings-aware defers against `NO_ACTIVITY`).

### 1.4 Price guards

- Every figure must derive from `Get-SkuMonthlyPrice` / the pricing CSV, never a literal.
- An unpriced TARGET must not book a delta equal to the whole source price. The path
  must emit a Review / Savings=0 card naming the product -- never a bare `return $null`
  left as fall-through, and never a "(EUR 0.00/mo)" rendered beside "not in the price list".
- A pick among several candidate SKUs must be priced-preferred and, when ranking by
  saving, choose the SMALLER delta (under-commit), with a deterministic tie-break.

### 1.5 Held spelling vs canonical base

Microsoft ships many spellings of one product (EEA / no-Teams / HUB / COMM / EDU /
unattended). Rules:

- Membership tests resolve aliases via `Resolve-SkuCanonicalBase` and test
  held-OR-canonical (the check can only widen). A literal list or `^(...)` regex applied to
  the RAW partnumber is a finding.
- A scenario proposing a SWAP needs a VARIANT-AWARE target: a no-Teams holder must be
  pointed at a no-Teams product (`Test-SkuIsNoTeams` is the predicate; a raw TEAMS1 read
  is not -- `DEVELOPERPACK_E5` disproves it).
- Teams position, price, and capability reads stay on the HELD spelling's own
  `suiteIncludes` / price row; spellings sharing a canonical base do NOT share capabilities
  (`M365EDU_A3_*` alias to `SPE_E3` without `ATP_ENTERPRISE`). Canonical chooses WHICH
  BRANCH, never WHAT THE SOURCE BUNDLES.
- A hand-off predicate ("let scenario X own this seat") must never be WIDER than the
  receiving scenario's accept predicate, or the seat gets no assessment at all.
- `Unattended_License` spellings are permanently excluded from activity-based findings
  (their usage is unobservable by design).

### 1.6 Unmeasured is not zero

A failed or skipped collection (EXO not connected, a Graph report that failed to download,
Purview RBAC gap, CA fetch failure) must not read as a confirmed zero. Look for:

- gates on the `Loaded` flags / `AvailableData` tokens / missing-data tokens
  (`Test-ExoDataVerified`, `ManagedDevicesLoaded`, `DlpPoliciesLoaded`, `EntraCA`,
  `ComplianceDLP`, `MailboxUsage`, ...);
- POSITIVE-form predicates that fail closed on 'Unknown' (`Test-NoCloudMailbox`,
  `Test-HoldQuestionAnswered`);
- a confident branch that reads a `$null` field as 0.
- a text that prints a count of 0 while asserting a confirmation ("in scope of 0
  policies").

### 1.7 Netting and scope

Compliance add-ons (Entra ID P1 = `AAD_PREMIUM`, MDO P1 = `ATP_ENTERPRISE`) are netted
out of a downgrade ONLY when the SOURCE suite's own `suiteIncludes` bundles them AND the
account is in scope (`ctx.CaPolicies`, `ctx.MdoCoverageNonBuiltIn`); use
`Get-ComplianceNettingAddon`. `BuiltInProtection` (Microsoft's free preset) never counts
toward an MDO policy count. MDO coverage strings are joined with `"; "` -- a bare
`-split ';'` is a finding.

## 2. Text contracts (the cards are customer-facing)

- Advisory tone only: "consider whether", "may be a candidate for". Never directive.
- No ALL-CAPS tag prefix at the start of `Text`; `--` (double dash) as the in-sentence
  separator; ASCII ONLY inside `.ps1` / `.psm1` strings (an em-dash or curly quote breaks
  PowerShell 5.1 parsing of the post-processors).
- Any euro figure quoted in the text must equal what `rec.Savings` books -- UNLESS the card
  explicitly marks that figure as not claimed or conditional. Two sanctioned forms: (i) the
  ZERO-AND-DEMOTE convention (195 BIZ_PREMIUM_INVERSION, 232 ENTRA_BUNDLE, 210
  REDUNDANT_ARCHIVE): the original text with its figure is kept, `Savings` is zeroed,
  Confidence drops to Review, and an appended sentence says no saving is claimed here because
  another card already covers the seat; (ii) conditional prose ("a confirmed downgrade would
  reduce spend by EUR N/yr", "would free approximately EUR X/yr if ...") on a Review /
  Savings=0 card. What IS a finding: a Review / Savings=0 card that presents a figure in the
  booking voice with no such qualifier, or a qualifier that contradicts the booked amount.
- Sentences are split into bullets on `(?<=[.!?])\s+(?=[A-Z0-9])` by both dashboards:
  a new sentence must start with a capital, and a disclosure appended to text that ends
  unpunctuated needs its own leading period.
- Customer-facing labels say "assessment", never "recommendation"; assessment
  deliverables never reference the remediation plan (sold separately).
- SKU friendly names come from `Resolve-SkuFriendlyName` / `M365SkuData.json`; never
  invent product names or P-tier markers. Microsoft Learn is the only naming authority.

## 3. Tests (Pester 5)

- The gate is the LOCAL run (`pwsh -Command "Invoke-Pester -Path ./tests"`). A parse
  failure reports `0 failed` and silently skips the whole file, so the PASSED COUNT versus
  the stated baseline is the real check, not "0 failed". A PR that adds behaviour without
  moving the count is suspect.
- Every money-bearing gate needs a test that can fail: pin BOTH directions (fires / stays
  silent), and prefer a test that drives the real producer scenario into the consumer
  (chained) over a hand-written stub that may be unreachable in production.
- Source-scan / drift-guard tests must assert NON-VACUITY (a scan over an empty directory
  passes trivially; `$PSScriptRoot` does not resolve inside an `It` block).
- Two sites that must stay lockstep (e.g. a predicate and its literal complement in another
  scenario) need a drift guard that exercises both by real invocation.
- `InModuleScope` per-`It`, never block-level (Pester 5.7 discovery quirk contributes zero
  tests while printing Failed:0).

## 4. PowerShell pitfalls worth flagging

- `$(if ...)+$(if ...)` inside a hashtable: `$()` unwraps one-element arrays and `+`
  string-concats -- return `,[string[]]` and consume it BARE, never `@(...)`-wrapped.
- `if ($list)` on an empty `[List[string]]` is `$false` -- use `$null -ne $list`.
- A `Mandatory [string]` parameter on a helper called from `Evaluate` with a blank value
  THROWS, and `ScenarioEngine` swallows Evaluate exceptions -- the whole assessment silently
  disappears. Helpers called from scenarios must tolerate blank input.
- A `[ref]` parameter default must be left UNSET, not `= $null`.
- Function names must not collide with Exchange Online cmdlets (`Get-MailboxLocation` is a
  real EXO cmdlet; the repo's helper is `Get-LoaMailboxLocation`).
- `Sort-Object` is not stable without `-Stable`.
- Never piping `Get-PriorClaimedSkus` -- assign then filter (piping nests the leading-comma
  array).

## 5. Shape of a good finding here

State the money or text consequence, the population it affects ("a Business Premium
holder with an EOA add-on on a hold-bound mailbox"), and which helper or idiom resolves it.
A finding that can be shown with a concrete `[UserContext]` shape is worth far more than a
style remark.

## 6. Deliberate patterns -- do NOT raise these

- **KEEP-IN-SYNC copies** are intentional where a module import would be circular or would
  reset module state: `ConvertTo-RemDecimal` / `Get-TlMoney`, `formatRecBody` in
  `M365-Heatmap.ps1` and `M365-RemediationPlan.ps1`, `ConvertTo-XlsxSafeRows` in
  `M365-SummaryXLS.ps1`, `256-ExoOnlyDowngrade.ps1`'s `e3Suites` copy. Flag DIVERGENCE
  between the copies, not their existence.
- Presence-based defers that look like they "should be savings-aware" are often correct
  (class (c) above, and the `NO_ACTIVITY` hatch semantics) -- check the class first.
- The ZERO-AND-DEMOTE convention (section 2): a card whose text still shows its original
  figure while `Savings` is 0 and a disclosure says the amount is claimed by another card is
  the sanctioned form, not a figure/Savings mismatch.
- `Test-DisabledForRemoval` on right-sizers is presence-based on purpose (`010` only fires
  on disabled accounts).
- Scenario files are long by house style; "function too long" is not a finding.
- Scenario `Evaluate` blocks do not wrap every statement in try/catch -- the engine
  catches, logs at ERROR, counts, and continues by design.
- Helper guard-imports are deliberately NOT `-Force` / `-Global` (would reset Helpers'
  module-scope logging state).
- Literal identity-SKU lists (`Test-IdentityOnlyLicenseStack`) are literal by design --
  the alias map has no entries for that family.
- Business Basic/Standard/Premium mailbox quota is 100 GB (July 2026 change) -- not a bug.
- `ExchangeOnlineManagement` is pinned below 3.9.x on purpose (cert-auth regression).
- CI is disabled for billing reasons; the PR description's test counts are the gate.
