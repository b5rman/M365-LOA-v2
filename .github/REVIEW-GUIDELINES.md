# Review guidelines for M365-LOA

This file briefs code reviewers (human or automated) on what matters in this repository.
It is the review-time companion to the developer notes that are not tracked in git.
Prefer findings in sections 1-4 (1-2 carry the most weight); section 5 is the helper
glossary; section 8 lists patterns that are deliberate and should NOT be raised.

## 0. What this code is

PowerShell 7. `Invoke-M365LOA.ps1` orchestrates modules under `modules/` and per-scenario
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

### 1.0 Procedure: run this for EVERY changed `Savings` assignment or defer guard

Do not review these rules abstractly; answer the four questions per change and write the
answers into the finding (or into the "looks good" verdict):

1. **Co-fire map.** Which OTHER tags can fire on the same seat (same user, same licence)?
   For each: does this scenario defer to it, stamp `FlaggedSkus` for it, or neither -- and
   is the chosen class (1.1 a/b/c) the right one? Emitters are found by grepping
   `Tag = 'X'` under `scenarios/`.
2. **Chained test.** Is there a test that drives the REAL producer scenario into this
   consumer (not a hand-written prior rec), and does it pin BOTH directions (fires / stays
   silent)? Name the test.
3. **Fixture reaches the branch.** Does the fixture actually take the branch the test
   names (see 3: unset `CaPolicies` silently selects the in-CA-scope branch)?
4. **Worked figure.** State the euro figure from `data/M365SkuPricing.csv` for the change
   (source price, target price, netted legs, the booked `Savings`) and check it against the
   figure in the card's text. A wrong-direction delta is a finding even when the code is
   tidy.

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

If the prior tag a guard keys on is Savings=0 by construction, a savings-aware defer on it
is a permanent no-op. Flag it. Flag too any new test that claims to pin such a guard while
a with-vs-without run would give identical pass counts. The converse is NOT a finding: an
existing PRESENCE-based `ContainsKey` defer on such a tag may be the correct class-(c) form
(see 1.1 and section 8) -- ask which class it is before proposing savings-awareness.

Two mechanical checks that settle most of these:

- **Ordering.** `modules/ScenarioEngine.psm1` runs scenarios in ascending `Priority` and
  `$priorResults` holds only recs from scenarios that ALREADY ran. A defer in a scenario
  with Priority P on a tag whose emitter has Priority >= P is dead code by construction.
  Find the emitter by grepping `Tag = 'X'` (sub-tags are emitted by files whose own Tag
  differs), read its `Priority`, compare.
- **Savings-0-by-construction tags.** Verify at the emitter before relying on this, but
  these are known to book 0 on every path: the 11 `"Hygiene": true` actions in
  `remediation/RemediationActions.json` (SHARED_MAILBOX_RETAIN, VIRAL_CLEANUP, OVERLAPPING,
  STALE_SIGNIN, ONBOARDING_WATCH, BIZ_BASIC_REVIEW, COPILOT_WATCHLIST, NEVER_ACTIVATED,
  STALE_ACTIVATION, FRANKENSTEIN_FRONTLINE, DEVICE_ACCOUNT), plus FRONTLINE_BLOCKED (080),
  E5_CONSOLIDATION (085), AI_OVERLAP_REVIEW (100), DUPLICATE_PERSON (273). A savings-aware
  defer keyed on any of these can never fire.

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
- Any euro figure quoted in the text must equal what `rec.Savings` books. On a Review /
  Savings=0 card the magnitude may (and usually should) stay visible, but ONLY as conditional
  prose -- "would otherwise save about EUR X/yr", "a confirmed downgrade would reduce spend by
  EUR N/yr" -- never in the booking voice ("Potential annual savings: EUR X") that the same
  scenario uses when it DOES book. The zero-and-demote forks (Savings zeroed, Confidence to
  Review, a disclosure naming the other card) all follow this now: 195 FRANKENSTEIN_BUNDLE
  and BIZ_PREMIUM_INVERSION, 210 REDUNDANT_ARCHIVE and 232 ENTRA_BUNDLE render conditional
  prose (the last two were brought into line by BF-130). Flag any NEW zero fork that renders
  the booking voice at Savings=0. Two independent reviewers read the old form as a
  contradiction on 2026-08-19; that is why the rule is stated this strictly.
- Sentences are split into bullets on `(?<=[.!?])\s+(?=[A-Z0-9])` by both dashboards:
  a new sentence must start with a capital, and a disclosure appended to text that ends
  unpunctuated needs its own leading period.
- Customer-facing labels say "assessment", never "recommendation"; assessment
  deliverables never reference the remediation plan (sold separately).
- SKU friendly names come from `Resolve-SkuFriendlyName` / `data/M365SkuData.json`; never
  invent product names or P-tier markers. Microsoft Learn is the only naming authority.

## 3. Tests (Pester 5)

### PowerShell static analysis

Run `pwsh -NoProfile -File ./tools/Invoke-LoaScriptAnalysis.ps1` with
PSScriptAnalyzer 1.25.0 before the full Pester suite. The default scan covers Git-visible
PowerShell source, including untracked additions, but excludes `tests/`, ignored content,
deleted files, and the frozen `M365-LOA.ps1` legacy baseline. Errors and parse errors fail;
warnings remain visible review items unless `-FailOnWarning` selects the strict gate.

Inspect both reports under `output/script-analysis/`. A safe run replaces its prior report;
an unsafe output path is rejected before any existing report is touched. A failed setup,
discovery, or analyzer run with a safe output path must say `Status: Failed`. `-Path` supports focused
files or directories, but directory traversal refuses junctions and symbolic links. The
analyzer does not execute target scripts. `tests/ScriptAnalysis.Tests.ps1` is the contract
for discovery, report shape, exit behavior, and safety, and requires the exact analyzer
version rather than silently skipping.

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
- **Verify absence before asserting it.** Before claiming that a test, drift guard, price
  row, alias entry or helper does not exist, search the PR's own test diff AND the tree
  (`tests/`, `modules/`, `data/M365SkuPricing.csv`, `data/M365SkuData.json`) and cite what you
  searched. A "there is no test for X" finding that is contradicted by the diff is worse
  than no finding.
- **Fixture realism.** Hand-built `[UserContext]` fixtures must set `CaPolicies`,
  `RiskPolicies` and `MdoPolicyCoverage` to `''`, exactly as production does
  (`UserContext.psm1` and the orchestrator always assign them). The class default is
  `$null`, and in PowerShell `$null -ne ''` is `$true`, so an UNSET fixture silently runs
  the in-CA-scope branch of every scenario that tests `CaPolicies -ne ''` (050, 080, 125,
  130, 205, 255, 256, 260) -- the test then exercises a branch other than the one its name
  claims. A new fixture that omits these is a finding; so is a test whose name claims X
  while its assertions only check a count or the first tag.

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

## 5. Helper glossary -- the contract next to the name

All in `modules/Helpers.psm1` (exported). Misuse of one of these is a finding; a private
re-implementation of one of these is a finding.

- `Test-SkuClaimedByPrior -PriorResults -Tags -Sku` -- true when a prior rec under the
  given tags carries `Metadata.FlaggedSkus` naming the SKU. THE same-SKU defer; never
  re-inline the loop.
- `Get-PriorClaimedSkus` -- savings-aware union of `FlaggedSkus` over priors (a Savings=0
  stamp is not a claim). ASSIGN then filter; piping it nests the leading-comma array.
- `Test-AnyFullRemovalClaimed` vs `Test-FullCostRemovalClaimed` -- the first is a SUPERSET
  (adds 050's flat-removal NO_ACTIVITY / BACKGROUND_SYNC, discriminated from 050's
  right-size branches by `Metadata.NoActRightsizeSave`, not by Tag or Tier); the second is
  narrower and its callers pair it with their own NO_ACTIVITY handling. Do not swap one for
  the other.
- `Test-DisabledForRemoval` -- presence-based by design (010 fires only on disabled
  accounts); do not "fix" it to be savings-aware.
- `Resolve-SkuCanonicalBase -Sku -SkuData` -- the one alias hop; test held-OR-canonical.
  Param is deliberately not Mandatory (blank input must not throw inside Evaluate).
- `Test-SkuIsNoTeams` -- the no-Teams edition predicate (name-based + suiteIncludes
  corroboration); a raw TEAMS1 read is NOT a substitute.
- `Resolve-SkuFriendlyName` / `Get-SkuMonthlyPrice` -- the only sources of names and
  prices; a literal name or price in scenario code is a finding.
- `Get-MailboxQuotaGB` -- per-SKU mailbox ceiling (Business Basic/Standard/Premium = 100
  GB since July 2026); never a hardcoded 50.
- `Get-ComplianceNettingAddon -AddCaLeg -AddMdoLeg` -- the caller owns the gate, the
  helper owns only price + label; returns `MonthlyAddon` as `[decimal]`.
- `Test-ExoDataVerified -Tenant -Ctx` -- "did EXO data load at all", NOT "is this user's
  hold status known"; `Test-NoCloudMailbox -Ctx` / `Test-HoldQuestionAnswered -Ctx` are the
  per-mailbox, POSITIVE-form predicates (Unknown fails closed).
- `Test-HasPstnEvidence -Ctx -Tenant` -> `@{Authoritative; HasUsage; CallCount}`. When
  `Authoritative` is false, `HasUsage` is a VoIP proxy, not PSTN evidence -- a card must
  label it as such and must not book money on it.
- `Test-HasHumanTeamsSignal` -- a real call, private chat or organized meeting; used to
  stop automation/dormancy verdicts on humans.
- `Test-IdentityOnlyLicenseStack` -- literal list by design (no alias entries exist for
  the Entra/Governance family).
- `Get-AvailableDataTokens` -- builds `AvailableData`; 'ActivityData' requires all four
  core activity reports DOWNLOADED (empty-but-successful still counts), never row counts.
- `Test-SkuBundlesCpcPrereq` fails CLOSED (unknown blocks a downgrade);
  `Test-SkuEntitlesWindowsEnterprise` / `Get-CpcPrereqSurvivors` fail OPEN -- the asymmetry
  is deliberate: unknown must never be the value that lets a saving through.
- `Get-MdoDependencyFinding` / `Get-IntuneDependencyFinding` / `Get-AipDependencyFinding`
  -- three-state (positive / negative / unmeasured-so-keep-the-ask); never print a 0 count
  while asserting a confirmation.

## 6. Shape of a good finding here

State the money or text consequence, the population it affects ("a Business Premium
holder with an EOA add-on on a hold-bound mailbox"), and which helper or idiom resolves it.
A finding that can be shown with a concrete `[UserContext]` shape is worth far more than a
style remark.

Model finding (from a real review round, PR #165, nine sites): "180-E5VoiceShelfware
defers to 090-TeamsUnbundling by TAG whenever any TEAMS_UNBUNDLING rec exists. 090 prices
only the FIRST qualifying suite a user holds and stamps `FlaggedSkus` for that one SKU, so
on a user holding two qualifying E5 suites 180 stays silent on the SECOND seat that nobody
claimed -- a real E5 Voice saving is dropped. Fix: resolve 180's own selected SKU first and
defer only when `Test-SkuClaimedByPrior` names it. Test: a chained 090+180 fixture with two
suites, asserting 180 fires on the unclaimed one and stays silent on the claimed one."
Population, consequence, idiom, test -- in four sentences.

## 7. Meta-files and scope

- When the changelog entry (CHANGELOG.md; README.md's Version section holds only the
  `Current:` line and a link to it) and the PR description disagree on a figure (test counts,
  euro deltas), report the discrepancy and ask which is current; do not pick a direction
  and propose an edit to one of them.
- Code outside the PR's diff: tag findings `[Pre-existing]`, keep them separate from the
  PR's own findings, and do not propose edits to unchanged lines (whitespace included).
- `docs/`, `BUGS/`, `CLAUDE.md` and `.superpowers/` are gitignored by design; their absence
  from a PR is not a finding.

## 8. Deliberate patterns -- do NOT raise these

- **KEEP-IN-SYNC copies** are intentional where a module import would be circular or would
  reset module state: `ConvertTo-RemDecimal` / `Get-TlMoney`, `formatRecBody` in
  `postprocess/M365-Heatmap.ps1` and `postprocess/M365-RemediationPlan.ps1`,
  `ConvertTo-XlsxSafeRows` in `postprocess/M365-SummaryXLS.ps1`, `256-ExoOnlyDowngrade.ps1`'s
  `e3Suites` copy. Flag DIVERGENCE between the copies, not their existence.
- Presence-based defers that look like they "should be savings-aware" are often correct
  (class (c) above, and the `NO_ACTIVITY` hatch semantics) -- check the class first.
- (Resolved) The two formerly grandfathered zero-and-demote cards (195 BIZ_PREMIUM_INVERSION,
  232 ENTRA_BUNDLE) now render conditional prose too (BF-130); there are no exceptions left --
  a zero fork that renders the booking voice IS a finding.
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
- `ExchangeOnlineManagement` below 3.9.x is preferred on purpose (cert-auth regression): the
  setup script installs 3.7.2, and the run imports the highest installed version below 3.9 and
  only warns when 3.9.x is all there is. The warning instead of a refusal is deliberate.
- CI runs the full suite on GitHub-hosted runners (four `slice` jobs and one `test` check that
  adds them up; read `test`), and the static analysis and the seat sweep
  on the owner's self-hosted runners. A check that ends red within seconds with no steps did not
  start: read the run's annotation before calling it a test failure. A change to Markdown only
  may end green without running the tests.
- Not findings in this repository: comment or code line length; the
  `Where-Object { $_sku = $_; ... }` outer-item capture idiom; leading-underscore local
  variable names (`$_cpCandidates`, `$_tagDisplayMap`, `$_combinedArbitrageSeats` -- an
  established idiom across the orchestrator, dashboards and scenarios); `.Contains()` on a
  HashSet; indentation on lines the PR does not change; `Sort-Object` without `-Stable`
  where the order is not consumed; a missing try/catch inside an `Evaluate` block.
