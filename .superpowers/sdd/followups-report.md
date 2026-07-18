# Sign-in evidence follow-ups (PR #86 review) -- implementation report

Branch: feat/signin-evidence-followups
Worktree: D:\M365-LOA-v2\.claude\worktrees\signin-followups

## Change 1 -- AUTOMATION_ACCOUNT added to four deference lists

### scenarios/142-ComplianceCoverageReview.ps1 (~line 25-28)
Added `$priorResults.ContainsKey('AUTOMATION_ACCOUNT')` as a fourth OR-branch alongside
NEVER_SIGNED_IN/ONBOARDING_WATCH/DORMANT/NO_ACTIVITY/BACKGROUND_SYNC/DISABLED_ACCOUNT/STALE_SIGNIN.
Live bug fix: 030/040's AUTOMATION_ACCOUNT sub-tag REPLACES the base NEVER_SIGNED_IN/DORMANT tag,
so an automation account was slipping past this suppress-list and getting Purview upsell noise
stacked on top of a Tier-1 removal assessment.

### scenarios/205-ExchangeKiosk.ps1 (~line 26-29)
Same treatment on its "Tier-1 removal already recommended" suppress list. Live bug fix: kiosk-
downgrade savings would double-count against AUTOMATION_ACCOUNT's full-cost removal.

### scenarios/278-BundleOpportunity.ps1 (~line 17-20)
Same treatment. Live bug fix: bundle right-sizing is moot when full removal is already assessed.

### scenarios/050-NoActivity.ps1 (~line 28-36)
Same treatment, WITH a comment explicitly stating this is defensive parity, not a live-bug fix:
every current AUTOMATION_ACCOUNT emitter (030 requires LastSignIn == '', 040 requires IsDormant)
is already excluded by 050's earlier `if ($ctx.IsDormant)` / `if ($ctx.LastSignIn -eq "" -and
$ctx.SignInDataLoaded)` early-return gates. The entry keeps the gate correct if a future
AUTOMATION_ACCOUNT emitter ever fires from a non-dormant, has-signed-in population.

## Change 2 -- 030 pattern-branch litigation-hold demotion

scenarios/030-NeverSignedIn.ps1, the `if ($isServiceAccountByPattern -and
$ctx.NiSignatureVerdict -ne 'UserDevice')` branch (unqueried-fallback AUTOMATION_ACCOUNT):

- Added `$patternHoldSuffix`, built identically to the verdict branch's `$holdSuffix` above it:
  empty string when `-not $ctx.IsLitigationHold`, otherwise the exact sentence specified
  (leading space, "This mailbox is on litigation hold -- ... Review the hold before any license
  change.").
- `$rec.Text` now appends `$patternHoldSuffix` at the very end (after "Annual cost: ...").
- `$rec.Confidence` changed from the literal `'Medium'` to
  `if ($ctx.IsLitigationHold) { 'Review' } else { 'Medium' }`.
- `$rec.Savings` unchanged (`$ctx.AnnualCost`).
- No-hold path: `$patternHoldSuffix` resolves to `""`, so `$rec.Text` is byte-identical to the
  pre-existing text -- verified against the existing master pin at
  tests/Scenarios.Tests.ps1:3614-3628 ("matrix g").

## Tests added (tests/Scenarios.Tests.ps1, new Describe block at EOF)

`Describe 'Sign-in evidence follow-ups -- AUTOMATION_ACCOUNT deference + 030 pattern-branch hold demotion'`
-- 10 new tests, one control + one suppression/demotion test per scenario:

1. **142**: control fires COMPLIANCE_COVERAGE with no prior; `& $fu142.Evaluate $ctx @{ 'AUTOMATION_ACCOUNT' = @() } $tenant` -> `$null`.
2. **205**: control fires EXO_KIOSK; same suppression idiom -> `$null`.
3. **278**: control fires BUNDLE_OPPORTUNITY; same suppression idiom -> `$null`.
4. **050**: control fires NO_ACTIVITY (ctx passes LastSignIn non-empty + not-dormant gates); same suppression idiom -> `$null`.
5. **030**: pattern + hold + unqueried verdict -> AUTOMATION_ACCOUNT with Confidence 'Review',
   Savings == AnnualCost (300), Text matches `'litigation hold'`; and a second test confirms the
   existing no-hold pattern-branch text/Confidence/Priority pin is byte-identical and untouched.

All ctx factories (`New-Fu142Ctx`, `New-Fu205Ctx`, `New-Fu278Ctx`/`New-Fu278Tenant`,
`New-Fu050Ctx`, `New-Fu030PatternCtx`) are copies of the existing passing-test fixtures already
in the file (`New-Cc142Ctx`, `New-Kiosk205Ctx`/`New-Kiosk205uCtx`, `New-Bundle278Tenant` +
inline 278 ctx, the 050 "Fires for licensed enabled user..." fixture, and the "matrix g" 030
pattern-branch fixture), so the "would otherwise fire" premise is proven inline by each
scenario's own control test rather than assumed.

Suppression idiom (`& $scenario.Evaluate $ctx @{ 'TAG' = @() } $tenant`) matches the file's
pre-existing convention used throughout (e.g. tests/Scenarios.Tests.ps1:14617
`@{ 'AUTOMATION_ACCOUNT' = @() }` against 091-DormantAdmin, :15091, :15117, :14640, :14647).

## Red/green evidence

RED (scenario files stashed back to PR #86 HEAD via `git stash push -- scenarios/*.ps1`, only
the new test file kept):
```
Tests Passed: 5, Failed: 5, Skipped: 0, Inconclusive: 0, NotRun: 1164
```
All 5 failures were the suppression/demotion assertions (142/205/278/050 suppression tests
+ 030 hold-Confidence test) -- exactly the ones exercising the not-yet-written behavior. The
5 control ("Fires ... with no prior results") tests and the no-hold 030 pin passed already,
confirming the premises were real before any implementation existed.

GREEN (`git stash pop` to restore the five scenario edits):
```
Tests Passed: 10, Failed: 0, Skipped: 0, Inconclusive: 0, NotRun: 1164
```

## Full suite

```
pwsh -Command "Invoke-Pester -Path ./tests"
Tests Passed: 1951, Failed: 0, Skipped: 0, Inconclusive: 0, NotRun: 0
```
1941 (PR #86 baseline) + 10 new = 1951. No regressions.

## Integrity checks

ASCII-only / CRLF / no-BOM check (`python3` byte scan) on all 6 touched files, before (git
show HEAD) and after (working tree):

| File | HEAD | Working tree | nonascii (HEAD) | nonascii (working tree) |
|---|---|---|---|---|
| scenarios/030-NeverSignedIn.ps1 | noBOM, LF (repo-stored) | noBOM, CRLF (checkout) | 0 | 0 |
| scenarios/050-NoActivity.ps1 | noBOM, LF | noBOM, CRLF | 0 | 0 |
| scenarios/142-ComplianceCoverageReview.ps1 | noBOM, LF | noBOM, CRLF | 0 | 0 |
| scenarios/205-ExchangeKiosk.ps1 | noBOM, LF | noBOM, CRLF | 0 | 0 |
| scenarios/278-BundleOpportunity.ps1 | noBOM, LF | noBOM, CRLF | 0 | 0 |
| tests/Scenarios.Tests.ps1 | noBOM, LF | noBOM, CRLF | 0 | 0 |

LF-in-repo vs CRLF-on-checkout is Git's normal line-ending normalization on this Windows
checkout (pre-existing repo convention, not something introduced by this change) -- `git diff`
on every touched file shows only the intended content lines changing, with no whole-file
line-ending rewrite. Non-ASCII byte count is 0 -> 0 for every file (euro signs in the codebase
are written via `$([char]0x20AC)`, not literal UTF-8 bytes, consistent with the new
`$patternHoldSuffix`/`AUTOMATION_ACCOUNT` text added here, which is pure ASCII with `--` dashes).

## Self-review

- Confirmed the 030 pattern-branch's no-hold path produces text byte-identical to the
  pre-existing master pin (both the new duplicate assertion in the new Describe block and the
  original "matrix g" test at line ~3614 still pass).
- Confirmed each of the four deference-list edits changes only the OR-chain (adds one
  `-or $priorResults.ContainsKey('AUTOMATION_ACCOUNT')` clause), no other logic touched.
- Confirmed 050's comment does not overclaim a live-bug fix -- worded as defensive parity per
  the task's explicit instruction, since both 030 and 040's only current AUTOMATION_ACCOUNT
  emitters are already excluded by 050's own earlier IsDormant/LastSignIn gates.
- Confirmed no network calls, no new dependencies, no changes to remediation/RemediationActions.json
  or any other file outside the 5 scenario files + 1 test file.
- Confirmed wording avoids the word "recommendation" (uses "review", "assessment", "consider").
