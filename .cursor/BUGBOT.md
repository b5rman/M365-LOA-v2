# Bugbot review rules for M365-LOA

M365-LOA is a PowerShell 7 + Node tool that reads a Microsoft 365 tenant and produces per-user
licence-optimization assessments. **Its product is euro figures and factual claims printed on
customer-facing cards and reports.** A wrong figure or an unsupported claim is the most expensive
defect here; a style preference is worth nothing.

The full reviewer brief is [.github/REVIEW-GUIDELINES.md](../.github/REVIEW-GUIDELINES.md): the
money rules, the double-claim classes, the helper glossary and the list of deliberate patterns
that must NOT be raised. Read it as part of these rules. Where this file and that one differ, that
one wins.

## What to report

Report a finding only when it is one of these. Say which letter it is.

- (a) A euro figure a deliverable books or shows is wrong, or rests on data nobody measured
  (a failed fetch read as zero, a truncated collection read as complete, a `$null` that fell
  through a comparison). Name the account or licence shape that reaches the path.
- (b) A sentence a customer reads (card, report, dashboard) is false or misleading.
- (c) A guard, defer or test this PR adds or relies on cannot fail for the change it protects.
- (d) A crash, data loss, or a security or data-protection leak.
- (e) A regression this PR introduces, in product behaviour or in tests.
- (f) A comment or docstring on the money path states an invariant the code does not have.

Everything else is not a finding in this repository: naming, line length, comment wording outside
the money path, "could be simplified", extra tests the PR does not rely on, hardening of a path no
real run reaches, and anything on lines the PR does not change (tag those `[Pre-existing]` and keep
them apart, at most one line each).

## How to report

- State the consequence in money or text, the population it affects, and the helper or idiom that
  resolves it. One concrete account shape is worth more than a general remark.
- Verify before asserting. Before saying a test, guard, price row, alias or helper does not exist,
  search the PR's diff and the tree, and say what was searched. Check any SKU part number or
  function name against the repository before quoting it; never invent one.
- If a claim depends on code that was not read, say so in the finding instead of guessing.
- Do not propose edits that make advisory card text directive ("remove", "downgrade to"). Card text
  is advisory by rule ("consider whether", "may be a candidate for").

## PowerShell and Pester facts that decide findings here

- `0 -ne ''` is `$false`, so `$x -ne '' -and [int]$x -lt N` skips a measured zero. The house idiom
  is `-not [string]::IsNullOrWhiteSpace([string]$x)`. This applies to `[object]` fields that hold an
  `[int]` or `''`; a `-ne ''` on a genuine string field is correct.
- `[int]''` and `[decimal]$null` are `0`, silently. `ContainsKey` is `$true` for a key set to
  `$null`. `[bool]'False'` is `$true`.
- `$null -ne ''` is `$true`: a test fixture that leaves `CaPolicies`, `RiskPolicies` or
  `MdoPolicyCoverage` unset takes the in-scope branch.
- An empty `[List[string]]` is `$false` in an `if`; a HashSet assigned from an `if` expression
  becomes `Object[]`; a function returning a one-element array unrolls it (`return , $array`).
- Pester's `Should -Match`, `-Be` and `-Contain` are case-insensitive.
- Pester 5.7.1 (the pinned version): of two `BeforeAll` blocks in one block only the last runs; an
  empty `-ForEach` generates no test; `-Skip` and `-ForEach` are evaluated at discovery, before any
  `BeforeAll`; a `Describe` that throws after registering its tests still reports as passed.
- A test that compares a literal to a literal, guards its assertion behind an `if`, loops over an
  empty set, or greps source text where a rendered result exists is a (c) finding.

## Repository rules a change must keep

- No customer data anywhere in tracked files: no tenant, domain, user or company name, no tenant or
  application id, no certificate thumbprint. Fixtures use neutral values. A real-looking identifier
  in a diff is a (d) finding.
- No secret, token or certificate in a tracked file.
- No new Microsoft Graph permission with write access, and no `Set-MgRequestContext` call anywhere
  in production PowerShell (it breaks every later Graph call of the run).
- Graph calls go through `Invoke-GraphWithRetry`.
- ASCII only inside `.ps1` and `.psm1` strings and comments. Files are CRLF; the post-processors
  carry a UTF-8 BOM that must stay.
- Comments, test names and `-Because` messages name code by function, variable or test, never by
  line number.
- The usage-report privacy setting is restored only by `-RestorePrivacySetting` on the final run.
  An automatic restore is not a fix.
- A defer on `NO_ACTIVITY` / `BACKGROUND_SYNC` that tests presence (`ContainsKey`) is deliberate.
  Do not propose making it savings-aware.
