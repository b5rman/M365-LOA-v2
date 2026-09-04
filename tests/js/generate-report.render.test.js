// generate-report.render.test.js -- end-to-end tests that run generate-report.js
// as a real CLI and assert on the text that actually lands in the customer's
// .docx (read back with helpers/docx.js, a dependency-free ZIP+inflate reader).
//
// These cover the defect class that source-substring assertions structurally
// cannot see: logic that decides WHICH rows appear, in WHAT ORDER, and under
// WHICH framing. The Purview/compliance-Note partition below is exactly such a
// case -- a human review found that a row reporting Purview *deployment* was
// being printed under a Note that DEFINES every row above it as a licence gap
// the customer should consider buying to close.

const { test, describe, after } = require('node:test');
const assert = require('node:assert/strict');
const { runReport, cleanupTempDirs } = require('./helpers/cli.js');
const { docxText } = require('./helpers/docx.js');

after(cleanupTempDirs);

const GAP_NOTE = 'Compliance gaps represent licenses that may need to be added';
const PURVIEW_LABEL = 'Purview deployment';

/** Render a payload and return the document's visible text. */
function render(payload) {
  const res = runReport(payload);
  assert.equal(res.status, 0, `generate-report.js should exit 0. stderr: ${res.stderr}`);
  assert.equal(res.outputExists, true, 'a document should have been written');
  return docxText(res.outputPath);
}

describe('Licensing Compliance -- the Purview row must not sit under the gap Note', () => {
  test('when Purview is the ONLY compliance row, the gap Note is not printed at all', () => {
    // The Note defines the rows above it as licences that may need buying. The
    // Purview deployment row makes no entitlement claim, so on a tenant with no
    // real gap it would be the sole row under a framing that misdescribes it.
    const text = render({
      compliance: [PURVIEW_LABEL, 'E5 compliance features underused']
    });

    assert.ok(text.includes(PURVIEW_LABEL), 'the Purview row must still be reported');
    assert.ok(
      !text.includes(GAP_NOTE),
      'the compliance-gap Note must NOT appear when Purview is the only row'
    );
  });

  test('when a real gap exists, the Purview row renders AFTER the Note, outside the gap table', () => {
    const text = render({
      compliance: [
        ['Conditional Access (Entra ID P1)', '4 users'],
        [PURVIEW_LABEL, 'E5 compliance features underused']
      ]
    });

    const gapIdx = text.indexOf('Conditional Access (Entra ID P1)');
    const noteIdx = text.indexOf(GAP_NOTE);
    const purviewIdx = text.indexOf(PURVIEW_LABEL);

    assert.ok(gapIdx !== -1, 'the real gap row must render');
    assert.ok(noteIdx !== -1, 'the Note must render when a real gap exists');
    assert.ok(purviewIdx !== -1, 'the Purview row must still render');
    assert.ok(gapIdx < noteIdx, 'the gap row belongs above the Note');
    assert.ok(
      purviewIdx > noteIdx,
      'the Purview row must fall AFTER the Note, so the Note cannot be read as describing it'
    );
  });

  test('a genuine gap on its own still gets the Note (the Note was not simply deleted)', () => {
    const text = render({ compliance: ['Conditional Access (Entra ID P1)', '4 users'] });
    assert.ok(text.includes('Conditional Access (Entra ID P1)'));
    assert.ok(text.includes(GAP_NOTE), 'a real licensing gap must keep its explanatory Note');
  });

  test('no compliance rows at all produces neither table nor Note', () => {
    const text = render({});
    assert.ok(text.includes('Licensing Compliance'), 'the section heading is unconditional');
    assert.ok(!text.includes(GAP_NOTE), 'no rows means no Note');
  });

  test('the Purview row is matched on its exact label, not a loose substring', () => {
    // A row merely mentioning Purview elsewhere in its label is a gap row and
    // must stay above the Note.
    const text = render({
      compliance: [['Purview DLP licensing gap (E5)', '3 users'], [PURVIEW_LABEL, 'underused']]
    });
    const gapIdx = text.indexOf('Purview DLP licensing gap (E5)');
    const noteIdx = text.indexOf(GAP_NOTE);
    assert.ok(gapIdx !== -1 && noteIdx !== -1);
    assert.ok(gapIdx < noteIdx, 'a differently-labelled Purview gap row stays in the gap table');
  });

  test('surrounding whitespace on the Purview label is tolerated', () => {
    const text = render({ compliance: ['  Purview deployment  ', 'underused'] });
    // Positive twin: the generator matches on a trimmed label but pushes the row
    // UNCHANGED, so the padded label still has to reach the page. Without this
    // assertion the test below would also pass if the row vanished entirely,
    // which is a different (and worse) outcome than the one being guarded.
    assert.ok(
      text.includes(PURVIEW_LABEL),
      'a padded label must still be reported as the Purview row, not dropped'
    );
    assert.ok(!text.includes(GAP_NOTE), 'a padded label must still be recognised as the Purview row');
  });
});

describe('Tier tables -- countOnly and advisory rows reach the page correctly', () => {
  const payload = {
    tier1: {
      items: [
        { category: 'Dormant Accounts', amount: 'EUR 1.000,00', count: 5 },
        { category: 'Stale Sign-In', amount: 'EUR 900,00', count: 2, countOnly: true },
        { category: 'Copilot At Risk', amount: 'EUR 500,00', count: 1, advisory: true }
      ],
      // Deliberately NOT any row amount, and not their sum: while the subtotal read
      // 'EUR 1.000,00/yr' the ordinary-row test below passed on the subtotal's own
      // text and would have stayed green with the Dormant row dropped entirely.
      subtotal: 'EUR 7,77/yr'
    }
  };

  test('an ordinary row shows its label and its amount', () => {
    const text = render(payload);
    assert.ok(text.includes('Dormant Accounts'), 'the row itself must be listed');
    assert.ok(
      text.includes('EUR 1.000,00'),
      'and its amount must be printed -- no other element of this payload carries it'
    );
  });

  test("a countOnly row's amount never appears in the document", () => {
    // The strongest form of this assertion: the euros must be absent from the
    // whole document, not merely replaced in one cell.
    const text = render(payload);
    assert.ok(
      !text.includes('EUR 900,00'),
      'a countOnly row books no savings of its own -- its amount must not be printed'
    );
    assert.ok(text.includes('Stale Sign-In'), 'the row itself must still be listed');
  });

  test('an advisory row keeps its amount and is labelled as outside the subtotal', () => {
    const text = render(payload);
    assert.ok(text.includes('EUR 500,00'), 'advisory amounts are real and stay visible');
    assert.ok(
      text.includes('advisory') && text.includes('not in subtotal'),
      'an advisory row must be marked so it is not read as part of the subtotal'
    );
  });

  test('the .txt-parsed subtotal is rendered verbatim, not recomputed from the rows', () => {
    // The subtotal is deliberately unrelated to the rows: summing the displayed ones
    // would give 1.500 (or 1.000 excluding the advisory), never 7,77. So this passes
    // only if the parsed value is carried through untouched.
    assert.ok(render(payload).includes('Tier 1 Subtotal: EUR 7,77/yr'));
  });
});

describe('Key/value sections -- ConvertTo-Json collapse survives to the page', () => {
  test('a collapsed single [key, value] pair renders as one row, not two mangled ones', () => {
    // Without asKvRows() the lone tuple reaches kvTable() as two scalar "rows",
    // and its `([k, v]) => ...` destructuring slices the STRINGS -- printing
    // single characters instead of the label and its count.
    const text = render({ accountFlags: ['Admin Accounts', '3'] });
    assert.ok(text.includes('Admin Accounts 3'), `expected the intact row. Got: ${text.slice(0, 400)}`);
  });

  test('multiple key/value rows all render, in order', () => {
    const text = render({ activityFlags: [['Never Signed In', '7'], ['Dormant', '9']] });
    const first = text.indexOf('Never Signed In');
    const second = text.indexOf('Dormant');
    assert.ok(first !== -1 && second !== -1, 'both rows must render');
    assert.ok(first < second, 'row order must be preserved');
  });

  test('rows with an empty or null value are dropped, not rendered blank', () => {
    const text = render({
      accountFlags: [['Admin Accounts', '3'], ['Empty Value', ''], ['Null Value', null]]
    });
    assert.ok(text.includes('Admin Accounts'), 'the populated row stays');
    assert.ok(!text.includes('Empty Value'), 'an empty-valued row must be suppressed');
    assert.ok(!text.includes('Null Value'), 'a null-valued row must be suppressed');
  });

  test('a zero value is kept -- zero is data, not absence', () => {
    const text = render({ accountFlags: [['Guest Accounts', 0]] });
    assert.ok(text.includes('Guest Accounts'), 'a zero-valued row must not be dropped');
  });
});

describe('generate-report.js -- CLI contract', () => {
  test('unparseable JSON exits 1 and writes no document', () => {
    const res = runReport('{ not json');
    assert.equal(res.status, 1);
    assert.match(res.stderr, /Failed to read or parse input file/);
    assert.equal(res.outputExists, false);
  });

  test('an empty payload object still produces a document (no crash on absent sections)', () => {
    const res = runReport({});
    assert.equal(res.status, 0, `stderr: ${res.stderr}`);
    assert.equal(res.outputExists, true);
  });
});
