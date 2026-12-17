// remediation-doc.validator.test.js -- behavioural tests for remediation-doc.js's
// payload-shape validator, exercised through the real CLI (child process), so
// exit codes, stderr wording, and the "no document was written" guarantee are all
// covered as the customer-facing contract they are.
//
// The validator exists because a payload that is structurally broken upstream
// must fail LOUDLY rather than silently render a "0 euros across 0 users"
// proposal with exit code 0. The two halves that matter equally:
//   - every rejection path exits 1, names the offending key, and writes no file;
//   - a legitimate all-zero tenant is NOT a rejection and must render.

const { test, describe, after } = require('node:test');
const assert = require('node:assert/strict');
const { runRemediationDoc, validRemediationPayload, cleanupTempDirs } = require('./helpers/cli.js');
const { docxText } = require('./helpers/docx.js');

after(cleanupTempDirs);

/** Assert the run was rejected by the shape validator. */
function assertRejected(res, expectedFragment) {
  assert.equal(res.status, 1, `expected exit code 1, got ${res.status}. stderr: ${res.stderr}`);
  assert.match(
    res.stderr,
    /Malformed remediation payload/,
    `stderr should carry the shape-validator banner. Got: ${res.stderr}`
  );
  assert.ok(
    res.stderr.includes(expectedFragment),
    `stderr should name the problem (${JSON.stringify(expectedFragment)}). Got: ${res.stderr}`
  );
  assert.equal(
    res.outputExists,
    false,
    'a rejected payload must not leave a .docx behind -- silent bad output is the bug this guards'
  );
}

describe('remediation-doc.js payload validator -- valid payloads must pass', () => {
  test('an all-zero tenant is VALID and renders a document', () => {
    // A real tenant with nothing recoverable is legitimate. Rejecting it would
    // turn a correct audit into a failed run.
    const res = runRemediationDoc(validRemediationPayload());
    assert.equal(res.status, 0, `all-zero payload should render. stderr: ${res.stderr}`);
    assert.equal(res.outputExists, true, 'a valid payload must produce the .docx');
  });

  test('UserCount of exactly 0 is accepted (zero is a legitimate count)', () => {
    const res = runRemediationDoc(
      validRemediationPayload({ Totals: { SavingsEUR: 0, UserCount: 0, ComplianceCostEUR: 0 } })
    );
    assert.equal(res.status, 0, `stderr: ${res.stderr}`);
  });

  test('ConvertTo-Json single-element collapse (bare object, not array) is accepted', () => {
    // PowerShell collapses a one-element array to a bare object; the validator
    // deliberately allows "array OR object" for the three list keys.
    const res = runRemediationDoc(
      validRemediationPayload({
        Phases: { PhaseNumber: 1, Packages: [] },
        // ComplianceCostEUR is required now that absent amounts are rejected; the
        // engine emits it on every compliance package (RemediationEngine.psm1:578).
        ComplianceLane: { Action: 'CA', UserCount: 1, ComplianceCostEUR: 0 },
        // Users/SavingsEUR/ComplianceCostEUR are required now that absent amounts are
        // rejected in the Unplanned appendix too; the engine seeds all three on every
        // entry (RemediationEngine.psm1:398, :421).
        Unplanned: { Tag: 'SOMETHING', Users: 1, SavingsEUR: 0, ComplianceCostEUR: 0 }
      })
    );
    assert.equal(res.status, 0, `stderr: ${res.stderr}`);
  });

  test('a populated TargetLicense aggregate is accepted', () => {
    const res = runRemediationDoc(
      validRemediationPayload({
        TargetLicense: { AssessedCount: 12, MixRows: [], Disclaimer: 'Figures in this view are indicative.' }
      })
    );
    assert.equal(res.status, 0, `stderr: ${res.stderr}`);
  });

  for (const mode of ['Reviewed', 'Legacy']) {
    test(`a large positive UserCount uses German grouping in ${mode}`, () => {
      const res = runRemediationDoc(
        validRemediationPayload({ AssessmentTextMode: mode, Totals: { SavingsEUR: 12345.67, UserCount: 3388, ComplianceCostEUR: 0 } })
      );
      assert.equal(res.status, 0, `stderr: ${res.stderr}`);
      const text = docxText(res.outputPath);
      assert.match(text, /3\.388/);
      assert.doesNotMatch(text, /3,388/);
    });
  }
});

describe('remediation-doc.js payload validator -- root and plan', () => {
  test('a JSON null root is rejected', () => {
    assertRejected(runRemediationDoc('null'), 'root payload must be a JSON object');
  });

  test('a JSON array root is rejected', () => {
    assertRejected(runRemediationDoc('[]'), 'root payload must be a JSON object');
  });

  test('a JSON string root is rejected', () => {
    assertRejected(runRemediationDoc('"plan"'), 'root payload must be a JSON object');
  });

  test('a missing plan key is rejected', () => {
    assertRejected(runRemediationDoc({ notPlan: {} }), '"plan" is missing or is not an object');
  });

  test('a null plan is rejected', () => {
    assertRejected(runRemediationDoc({ plan: null }), '"plan" is missing or is not an object');
  });

  test('a plan that is an array is rejected', () => {
    assertRejected(runRemediationDoc({ plan: [] }), '"plan" is missing or is not an object');
  });

  test('a plan that is a string is rejected', () => {
    assertRejected(runRemediationDoc({ plan: 'phases' }), '"plan" is missing or is not an object');
  });
});

describe('remediation-doc.js payload validator -- the four required plan keys', () => {
  const keys = ['Phases', 'ComplianceLane', 'Unplanned', 'TargetLicense'];

  for (const key of keys) {
    test(`a missing plan.${key} is rejected`, () => {
      const plan = validRemediationPayload().plan;
      delete plan[key];
      assertRejected(runRemediationDoc({ plan }), `"plan.${key}" is missing`);
    });

    test(`a null plan.${key} is rejected`, () => {
      const overrides = {};
      overrides[key] = null;
      assertRejected(
        runRemediationDoc(validRemediationPayload(overrides)),
        `"plan.${key}" must be an array or object, got null`
      );
    });

    test(`a primitive plan.${key} (string) is rejected`, () => {
      const overrides = {};
      overrides[key] = 'not-a-list';
      assertRejected(
        runRemediationDoc(validRemediationPayload(overrides)),
        `"plan.${key}" must be an array or object, got string`
      );
    });

    test(`a numeric plan.${key} is rejected`, () => {
      const overrides = {};
      overrides[key] = 0;
      assertRejected(
        runRemediationDoc(validRemediationPayload(overrides)),
        `"plan.${key}" must be an array or object, got number`
      );
    });
  }

  test('plan.TargetLicense as an ARRAY is rejected even though arrays are objects', () => {
    // An array passes the shared array-or-object check, then reads AssessedCount
    // as undefined in the renderer and silently drops the whole License
    // Right-Sizing section with exit 0. It must be rejected explicitly.
    assertRejected(
      runRemediationDoc(validRemediationPayload({ TargetLicense: [{ AssessedCount: 3 }] })),
      '"plan.TargetLicense" must be a single object, got array (1 element(s))'
    );
  });

  test('an empty array TargetLicense is rejected too', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ TargetLicense: [] })),
      '"plan.TargetLicense" must be a single object, got array (0 element(s))'
    );
  });

  test('the three list keys ARE allowed to be arrays (TargetLicense is the exception)', () => {
    // Guards the asymmetry: rejecting arrays everywhere would break normal payloads.
    const res = runRemediationDoc(
      validRemediationPayload({ Phases: [{ PhaseNumber: 1 }], ComplianceLane: [], Unplanned: [] })
    );
    assert.equal(res.status, 0, `stderr: ${res.stderr}`);
  });
});

describe('remediation-doc.js payload validator -- Totals.UserCount', () => {
  test('missing Totals is rejected', () => {
    const plan = validRemediationPayload().plan;
    delete plan.Totals;
    assertRejected(runRemediationDoc({ plan }), '"plan.Totals" is missing or is not an object');
  });

  test('null Totals is rejected', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Totals: null })),
      '"plan.Totals" is missing or is not an object'
    );
  });

  test('an array Totals is rejected', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Totals: [] })),
      '"plan.Totals" is missing or is not an object'
    );
  });

  test('Totals without a UserCount key is rejected', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Totals: { SavingsEUR: 0 } })),
      '"plan.Totals.UserCount" is missing'
    );
  });

  test('a null UserCount is rejected with its own message', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Totals: { UserCount: null } })),
      '"plan.Totals.UserCount" must be a non-negative number, got null'
    );
  });

  test('a STRING UserCount is rejected (Number("12") would silently coerce)', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Totals: { UserCount: '12' } })),
      '"plan.Totals.UserCount" must be a non-negative number, got string'
    );
  });

  test('a BOOLEAN UserCount is rejected (Number(true) would coerce to 1)', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Totals: { UserCount: true } })),
      '"plan.Totals.UserCount" must be a non-negative number, got boolean'
    );
  });

  test('an ARRAY UserCount is rejected (Number([5]) would coerce to 5)', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Totals: { UserCount: [5] } })),
      '"plan.Totals.UserCount" must be a non-negative number, got object'
    );
  });

  test('an OBJECT UserCount is rejected', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Totals: { UserCount: { value: 5 } } })),
      '"plan.Totals.UserCount" must be a non-negative number, got object'
    );
  });

  test('a NEGATIVE UserCount is rejected', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Totals: { UserCount: -1 } })),
      '"plan.Totals.UserCount" must be a non-negative number, got -1'
    );
  });

  test('a non-finite UserCount is rejected', () => {
    // JSON has no Infinity/NaN literal, so this arrives via a raw payload string.
    const raw = '{"plan":{"Phases":[],"ComplianceLane":[],"Unplanned":[],"TargetLicense":{},"Totals":{"UserCount":1e999}}}';
    assertRejected(runRemediationDoc(raw), '"plan.Totals.UserCount" must be a non-negative number');
  });
});

describe('remediation-doc.js payload validator -- amount fields', () => {
  // An ABSENT amount used to reach the customer as "EUR 0" with exit code 0, because
  // num() coerces anything unusable to zero at render time. num() is a NaN guard for
  // arithmetic over figures the engine already produced -- it was never meant to decide
  // what a MISSING figure means, and letting it do so inverts the rule that unmeasured
  // is not zero. The validator now refuses the payload instead.
  //
  // Nothing the pipeline builds can trip these: RemediationEngine.psm1 emits
  // SavingsEUR/UserCount/ComplianceCostEUR as decimals on every package (:470-472,
  // :576-578) and on Totals (:723-726), and M365-RemediationDoc.ps1 strips only Users[].

  const withPhasePackage = (pkg) =>
    validRemediationPayload({ Phases: [{ Number: 1, Packages: [pkg] }] });

  test('a phase package with NO SavingsEUR is rejected', () => {
    assertRejected(
      runRemediationDoc(withPhasePackage({ Action: 'Downgrade E3 to E1', UserCount: 4 })),
      '"plan.Phases[0].Packages[0].SavingsEUR" must be a finite number (got undefined)'
    );
  });

  test('a phase package with NO UserCount is rejected', () => {
    assertRejected(
      runRemediationDoc(withPhasePackage({ Action: 'Downgrade E3 to E1', SavingsEUR: 120 })),
      '"plan.Phases[0].Packages[0].UserCount" must be a finite number (got undefined)'
    );
  });

  test('a STRING SavingsEUR is rejected (Number("12") would silently coerce)', () => {
    assertRejected(
      runRemediationDoc(withPhasePackage({ Action: 'A', UserCount: 1, SavingsEUR: '12' })),
      '"plan.Phases[0].Packages[0].SavingsEUR" must be a finite number (got string "12")'
    );
  });

  test('a null SavingsEUR is rejected with its own wording', () => {
    assertRejected(
      runRemediationDoc(withPhasePackage({ Action: 'A', UserCount: 1, SavingsEUR: null })),
      '"plan.Phases[0].Packages[0].SavingsEUR" must be a finite number (got null)'
    );
  });

  test('a non-finite SavingsEUR is rejected', () => {
    // JSON has no Infinity literal, so this arrives through a raw payload string.
    const raw =
      '{"plan":{"Phases":[{"Number":1,"Packages":[{"Action":"A","UserCount":1,"SavingsEUR":1e999}]}],' +
      '"ComplianceLane":[],"Unplanned":[],"TargetLicense":{},' +
      '"Totals":{"SavingsEUR":0,"UserCount":0,"ComplianceCostEUR":0}}}';
    assertRejected(
      runRemediationDoc(raw),
      '"plan.Phases[0].Packages[0].SavingsEUR" must be a finite number (got Infinity)'
    );
  });

  test('a collapsed single phase object is still walked (path stays [0][0])', () => {
    // ConvertTo-Json collapses a one-element array to a bare object; the amount check
    // must follow it the same way the renderer does, or the whole phase escapes.
    assertRejected(
      runRemediationDoc(
        validRemediationPayload({
          Phases: { Number: 1, Packages: { Action: 'A', UserCount: 1 } }
        })
      ),
      '"plan.Phases[0].Packages[0].SavingsEUR" must be a finite number (got undefined)'
    );
  });

  test('a compliance package with NO ComplianceCostEUR is rejected', () => {
    assertRejected(
      runRemediationDoc(
        validRemediationPayload({ ComplianceLane: [{ Action: 'Conditional Access', UserCount: 3 }] })
      ),
      '"plan.ComplianceLane[0].ComplianceCostEUR" must be a finite number (got undefined)'
    );
  });

  test('Totals without SavingsEUR is rejected', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Totals: { UserCount: 0, ComplianceCostEUR: 0 } })),
      '"plan.Totals.SavingsEUR" must be a finite number (got undefined)'
    );
  });

  test('Totals without ComplianceCostEUR is rejected', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Totals: { SavingsEUR: 0, UserCount: 0 } })),
      '"plan.Totals.ComplianceCostEUR" must be a finite number (got undefined)'
    );
  });

  test('a compliance package with NO UserCount is rejected', () => {
    assertRejected(
      runRemediationDoc(
        validRemediationPayload({ ComplianceLane: [{ Action: 'Conditional Access', ComplianceCostEUR: 20.76 }] })
      ),
      '"plan.ComplianceLane[0].UserCount" must be a finite number (got undefined)'
    );
  });

  // The Unplanned appendix exists so money no package claimed still reaches the page.
  // An absent figure there is the same defect, in the one section whose whole job is to
  // stop amounts disappearing quietly.
  test('an Unplanned row with NO Users is rejected', () => {
    assertRejected(
      runRemediationDoc(
        validRemediationPayload({
          Unplanned: [{ Tag: 'SHARED_MAILBOX', SavingsEUR: 120, ComplianceCostEUR: 0 }]
        })
      ),
      '"plan.Unplanned[0].Users" must be a finite number (got undefined)'
    );
  });

  test('an Unplanned row with NO SavingsEUR is rejected', () => {
    assertRejected(
      runRemediationDoc(
        validRemediationPayload({ Unplanned: [{ Tag: 'SHARED_MAILBOX', Users: 3, ComplianceCostEUR: 0 }] })
      ),
      '"plan.Unplanned[0].SavingsEUR" must be a finite number (got undefined)'
    );
  });

  test('an Unplanned row with NO ComplianceCostEUR is rejected', () => {
    assertRejected(
      runRemediationDoc(
        validRemediationPayload({ Unplanned: [{ Tag: 'SHARED_MAILBOX', Users: 3, SavingsEUR: 120 }] })
      ),
      '"plan.Unplanned[0].ComplianceCostEUR" must be a finite number (got undefined)'
    );
  });

  // ---- element shape -------------------------------------------------------
  // A non-object element used to be INVISIBLE to the amount checks and then rendered
  // anyway: the validator normalised a primitive to [] while the renderer normalises it
  // to [v], and a numeric 0 element passed the amount checks outright because
  // pkg && pkg.SavingsEUR evaluates to the falsy element itself. Measured before the
  // fix: each of these exited 0 and wrote a document, adding blank EUR-0 rows to a
  // phase whose own total still read the right figure.

  test('a non-object phase is rejected', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Phases: ['garbage'] })),
      '"plan.Phases[0]" must be an object (got string)'
    );
  });

  test('a non-object phase package is rejected', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Phases: [{ Number: 1, Packages: [0] }] })),
      '"plan.Phases[0].Packages[0]" must be an object (got number)'
    );
  });

  test('a PRIMITIVE Packages value is rejected, not silently skipped', () => {
    // The asList/asArray divergence itself: the validator saw no packages here while
    // the renderer saw one. The two normalisations must stay identical.
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Phases: [{ Number: 1, Packages: 0 }] })),
      '"plan.Phases[0].Packages[0]" must be an object (got number)'
    );
  });

  test('a non-object compliance package is rejected', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ ComplianceLane: [0] })),
      '"plan.ComplianceLane[0]" must be an object (got number)'
    );
  });

  test('a non-object Unplanned row is rejected', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Unplanned: [0] })),
      '"plan.Unplanned[0]" must be an object (got number)'
    );
  });

  test('an ARRAY element is rejected too (arrays are objects, so typeof is not enough)', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Phases: [{ Number: 1, Packages: [[]] }] })),
      '"plan.Phases[0].Packages[0]" must be an object (got array)'
    );
  });

  test('a null element is rejected with its own wording', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Unplanned: [null] })),
      '"plan.Unplanned[0]" must be an object (got null)'
    );
  });

  // ---- negatives -----------------------------------------------------------
  // The audit cannot produce a negative: OutputWriter.psm1:152 clamps every per-row
  // saving to Max(0, ...) before it reaches the CSV the engine reads. So a negative here
  // means the hand-off is broken -- and a negative saving or head-count on a customer
  // page is worse than a loud refusal. Zero is untouched by all of this.

  test('a negative package amount is rejected', () => {
    assertRejected(
      runRemediationDoc(
        validRemediationPayload({ Phases: [{ Number: 1, Packages: [{ Action: 'A', UserCount: 1, SavingsEUR: -5 }] }] })
      ),
      '"plan.Phases[0].Packages[0].SavingsEUR" must be a non-negative number (got -5)'
    );
  });

  test('a negative package user count is rejected', () => {
    assertRejected(
      runRemediationDoc(
        validRemediationPayload({ Phases: [{ Number: 1, Packages: [{ Action: 'A', UserCount: -1, SavingsEUR: 0 }] }] })
      ),
      '"plan.Phases[0].Packages[0].UserCount" must be a non-negative number (got -1)'
    );
  });

  test('a negative compliance cost is rejected', () => {
    assertRejected(
      runRemediationDoc(
        validRemediationPayload({ ComplianceLane: [{ Action: 'CA', UserCount: 1, ComplianceCostEUR: -2 }] })
      ),
      '"plan.ComplianceLane[0].ComplianceCostEUR" must be a non-negative number (got -2)'
    );
  });

  test('a negative Unplanned figure is rejected', () => {
    assertRejected(
      runRemediationDoc(
        validRemediationPayload({ Unplanned: [{ Tag: 'X', Users: -3, SavingsEUR: 0, ComplianceCostEUR: 0 }] })
      ),
      '"plan.Unplanned[0].Users" must be a non-negative number (got -3)'
    );
  });

  test('a negative total is rejected', () => {
    assertRejected(
      runRemediationDoc(validRemediationPayload({ Totals: { SavingsEUR: -7, UserCount: 0, ComplianceCostEUR: 0 } })),
      '"plan.Totals.SavingsEUR" must be a non-negative number (got -7)'
    );
  });

  test('a collapsed single object of every list key still renders', () => {
    // The accept side of the asList change: ConvertTo-Json collapse is legitimate and
    // must keep working for all three list keys at once.
    const res = runRemediationDoc(
      validRemediationPayload({
        Phases: { Number: 1, Packages: { Action: 'A', UserCount: 1, SavingsEUR: 1 } },
        ComplianceLane: { Action: 'CA', UserCount: 1, ComplianceCostEUR: 1 },
        Unplanned: { Tag: 'X', Users: 1, SavingsEUR: 1, ComplianceCostEUR: 1 }
      })
    );
    assert.equal(res.status, 0, `stderr: ${res.stderr}`);
    assert.equal(res.outputExists, true);
  });

  test('a legitimate all-zero tenant still renders (the checks accept real zeros)', () => {
    // The whole point: zero is a measured figure and must pass. A guard that rejected
    // it would turn a correct audit of a tidy tenant into a failed run.
    const res = runRemediationDoc(
      validRemediationPayload({
        Phases: [{ Number: 1, Packages: [{ Action: 'A', UserCount: 0, SavingsEUR: 0 }] }],
        ComplianceLane: [{ Action: 'CA', UserCount: 0, ComplianceCostEUR: 0 }],
        Unplanned: [{ Tag: 'X', Users: 0, SavingsEUR: 0, ComplianceCostEUR: 0 }]
      })
    );
    assert.equal(res.status, 0, `stderr: ${res.stderr}`);
    assert.equal(res.outputExists, true, 'a valid all-zero payload must produce the .docx');
  });

  test('real non-zero amounts render too (the checks are not simply rejecting everything)', () => {
    const res = runRemediationDoc(
      validRemediationPayload({
        Phases: [{ Number: 1, Packages: [{ Action: 'A', UserCount: 4, SavingsEUR: 1234.56 }] }],
        ComplianceLane: [{ Action: 'CA', UserCount: 2, ComplianceCostEUR: 99.5 }],
        Unplanned: [{ Tag: 'X', Users: 3, SavingsEUR: 7.4, ComplianceCostEUR: 0 }],
        Totals: { SavingsEUR: 1234.56, UserCount: 6, ComplianceCostEUR: 99.5 }
      })
    );
    assert.equal(res.status, 0, `stderr: ${res.stderr}`);
  });
});

// Tenant-level packages (the unassigned-seat pool, and since 2026-10-11 the Teams Rooms Pro-to-Basic package) list
// LICENCES, not people: their UserCount is a number of rows, so the proposal's "Users" columns must not add it up.
describe('remediation-doc.js -- tenant-level packages add no users', () => {
  const pkg = (action, tags, users, savings) => ({
    Action: action, Tags: tags, Phase: 2, RiskClass: 'Low', Prerequisites: [], Steps: 'Do it',
    VerificationQuestion: '', UserCount: users, SavingsEUR: savings, ComplianceCostEUR: 0,
    EffortHours: 1, Band: 'green', DeadlineDate: null
  });
  const render = packages => {
    const res = runRemediationDoc(validRemediationPayload({
      Phases: [{ Number: 1, Packages: [] }, { Number: 2, Packages: packages }, { Number: 3, Packages: [] }],
      Totals: { SavingsEUR: 900, UserCount: 5, ComplianceCostEUR: 0 }
    }));
    assert.equal(res.status, 0, `stderr: ${res.stderr}`);
    return docxText(res.outputPath);
  };

  test('phase overview and detail round the combined figure once, as in the HTML', () => {
    const text = render([
      pkg('Review A', ['DORMANT'], 3, 500.40),
      pkg('Review B', ['DUPLICATE'], 2, 399.40)
    ]);
    assert.ok(text.includes('Phase 2 2 5 \u20ac900'));
    assert.ok(text.includes('\u20ac900/yr recoverable'));
    assert.ok(!text.includes('\u20ac899'));
  });

  test('the Teams Rooms package adds no users to the phase table or the phase subtotal', () => {
    const text = render([
      pkg('Reclaim dormant-user licenses', ['DORMANT'], 5, 500),
      pkg('Move Teams Rooms Pro devices to the free Basic licence', ['TEAMS_ROOMS_BASIC'], 2, 400)
    ]);
    assert.ok(text.includes('Phase 2 2 5 \u20ac900'), `Phase 2 should list 2 packages and 5 users. Got: ${text.slice(text.indexOf('Phase Packages'), text.indexOf('Phase Packages') + 200)}`);
    assert.ok(text.includes('5 accounts in scope'), 'the phase subtotal counts the five people only');
    assert.ok(!text.includes('7 accounts in scope'), 'two licence rows are not two more users');
  });

  test('the unassigned-seat pool package adds none either', () => {
    const text = render([
      pkg('Reclaim dormant-user licenses', ['DORMANT'], 5, 500),
      pkg('True-down unassigned licenses', ['UNASSIGNED_POOL'], 2, 400)
    ]);
    assert.ok(text.includes('Phase 2 2 5 \u20ac900'));
    assert.ok(text.includes('5 accounts in scope'));
  });

  test('CONTROL: the same two packages with an ordinary tag on the second DO add up to 7 users', () => {
    const text = render([
      pkg('Reclaim dormant-user licenses', ['DORMANT'], 5, 500),
      pkg('Downgrade E3 to E1', ['E3_TO_E1'], 2, 400)
    ]);
    assert.ok(text.includes('Phase 2 2 7 \u20ac900'), 'non-vacuity: an ordinary package is counted');
    assert.ok(text.includes('7 accounts in scope'));
  });
});

describe('remediation-doc.js -- input handling before validation', () => {
  test('unparseable JSON exits 1 with a parse error, not a shape error', () => {
    const res = runRemediationDoc('{ this is not json ');
    assert.equal(res.status, 1);
    assert.match(res.stderr, /Failed to read or parse input file/);
    assert.equal(res.outputExists, false);
  });

  test('every shape error is reported, not just the first', () => {
    // The validator accumulates into shapeErrors[] and prints them all -- an
    // operator fixing an upstream contract break should see the whole list.
    const res = runRemediationDoc({ plan: { Totals: { UserCount: 0 } } });
    assert.equal(res.status, 1);
    for (const key of ['Phases', 'ComplianceLane', 'Unplanned', 'TargetLicense']) {
      assert.ok(res.stderr.includes(`"plan.${key}" is missing`), `stderr should list ${key}. Got: ${res.stderr}`);
    }
  });
});
