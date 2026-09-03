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
        ComplianceLane: { Action: 'CA', UserCount: 1 },
        Unplanned: { Tag: 'SOMETHING' }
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

  test('a large positive UserCount is accepted', () => {
    const res = runRemediationDoc(
      validRemediationPayload({ Totals: { SavingsEUR: 12345.67, UserCount: 3388, ComplianceCostEUR: 0 } })
    );
    assert.equal(res.status, 0, `stderr: ${res.stderr}`);
  });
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
