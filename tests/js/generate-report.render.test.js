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

const GAP_NOTE = 'Preserve required protection. Retain or acquire appropriate licensing where needed.';
const PURVIEW_LABEL = 'Purview deployment';

/** Render a payload and return the document's visible text. */
function render(payload) {
  const res = runReport(payload);
  assert.equal(res.status, 0, `generate-report.js should exit 0. stderr: ${res.stderr}`);
  assert.equal(res.outputExists, true, 'a document should have been written');
  return docxText(res.outputPath);
}

test('trial inventory can affect annual value without qualifying a paid-only saving', () => {
  const text = render({
    reportView: { Label: 'Assessment', HasTrialValue: true },
    totalAnnualSpendAmount: 1000, optimizationPotentialAmount: 152.88,
    optimizationPct: '15% of annual spend'
  });
  assert.ok(text.includes('Annual License Value') && text.includes('15% of annual license value'));
  assert.ok(text.includes('Potential Annual Savings') && !text.includes('Annual Optimization Potential'));
});

test('trial list prices and Conditional Access exceptions remain qualified on the page', () => {
  const notice = 'The figures include trial licenses at list price.';
  const text = render({
    reportView: { Label: 'Assessment', TrialNotice: notice },
    totalAnnualSpendAmount: 1000, optimizationPotentialAmount: 152.88,
    compliance: [['Unlicensed in CA scope', '2 <- no licence to buy P1 against; exclude from policy or license the account']]
  });
  assert.ok(text.includes(notice));
  assert.ok(text.includes('Annual License Value') && text.includes('Annual Optimization Potential'));
  assert.ok(text.includes('€153'));
  assert.ok(text.includes('security-approved policy exception'));
  assert.ok(!text.includes('exclude from policy'));
});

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
    assert.ok(render(payload).includes('Immediate optimization subtotal EUR 7,77/yr'));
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

// Teams Rooms Pro to Basic (owner decision 2026-10-11): the tenant-level amount that joined Estimated Optimization
// Potential. M365-AssessmentDoc.ps1 parses it from the .txt's TENANT RIGHT-SIZING block into d.tenantRightSizing; the
// reconciliation sentence gains a fifth term ONLY when the amount is present, and the section sits after the pool table.
describe('Tenant-level right-sizing -- the Teams Rooms Pro to Basic amount reaches the page', () => {
  const POOL = { items: [{ sku: 'Microsoft 365 E3', seats: '5/100', amount: '\u20ac1.986,00' }], total: '\u20ac1.986,00' };
  const ROOMS = { rooms: '5', proRooms: '5', amount: '\u20ac1.933,20' };
  const base = {
    otherSavings: '\u20ac60,00',
    optimizationPotentialExact: '\u20ac4.479,20',
    optimizationPotential: '\u20ac4.479',
    poolWaste: POOL
  };

  test('renders the heading, the row and the five-part reconciliation sentence', () => {
    const text = render({ ...base, tenantRightSizing: ROOMS });
    assert.ok(text.includes('Tenant-Level Right-Sizing'), 'the section heading must render');
    assert.ok(text.includes('Teams Rooms Pro to Basic 5 of 5 rooms \u20ac1.933'), 'the row: label, rooms, amount');
    assert.ok(
      text.includes('Immediate optimization + Right-sizing + Other savings + Unassigned licenses + Tenant right-sizing = \u20ac4.479,20'),
      'the reconciliation sentence names all five parts'
    );
  });

  test('the section follows the pool table and precedes the next section', () => {
    const text = render({ ...base, tenantRightSizing: ROOMS });
    const pool = text.indexOf('Unassigned licenses subtotal');
    const rooms = text.indexOf('Tenant-Level Right-Sizing');
    const next = text.indexOf('Account & Role Overview');
    assert.ok(pool !== -1 && rooms !== -1 && next !== -1, 'all three markers must be present');
    assert.ok(pool < rooms && rooms < next, 'pool table, then the tenant section, then the account overview');
  });

  test('CONTROL: without the amount nothing about it renders and the sentence is the long-standing four-part form', () => {
    const text = render({ ...base });
    assert.ok(!text.includes('Tenant-Level Right-Sizing'));
    assert.ok(!text.includes('Teams Rooms Pro to Basic'));
    assert.ok(!text.includes('Tenant right-sizing'));
    assert.ok(text.includes('Immediate optimization + Right-sizing + Other savings + Unassigned licenses = \u20ac4.479,20'), 'non-vacuity: the sentence is there');
  });

  test('an absent, null or empty tenantRightSizing renders no section (an empty object is truthy, so the amount is the gate)', () => {
    for (const empty of [undefined, null, {}, { rooms: '5', proRooms: '5', amount: '' }]) {
      const text = render({ ...base, tenantRightSizing: empty });
      assert.ok(!text.includes('Tenant-Level Right-Sizing'), `${JSON.stringify(empty)} must not render the section`);
      assert.ok(text.includes('Unassigned licenses = \u20ac4.479,20'), 'and the four-part sentence stays');
    }
  });

  test('with the amount but no Other savings the section renders and the reconciliation sentence stays absent, as it always has', () => {
    const { otherSavings, ...noOther } = base;
    const text = render({ ...noOther, tenantRightSizing: ROOMS });
    assert.ok(text.includes('Tenant-Level Right-Sizing'));
    assert.ok(text.includes('Teams Rooms Pro to Basic 5 of 5 rooms \u20ac1.933'));
    assert.ok(!text.includes('Immediate optimization + Right-sizing + Other savings'), 'the sentence lives inside the Other-savings gate');
  });
});

// Spend counted, not assessed (owner decision 2026-10-12): the tenant-level subscriptions and the Dynamics 365 user licences
// that sit INSIDE Total Annual Spend and in no saving. M365-AssessmentDoc.ps1 parses them from the .txt's SPEND COUNTED, NOT
// ASSESSED block into d.spendNotAssessed; the section renders only when something was parsed, and sits after the tenant-level
// right-sizing section and before the next one.
describe('Spend counted, not assessed -- the tenant-level subscriptions and the Dynamics 365 licences reach the page', () => {
  const SPEND = {
    items: [
      { name: 'Office 365 Extra File Storage', units: '1000', amount: '\u20ac2.160,00' },
      { name: 'Dataverse Database Capacity', units: '20', amount: '\u20ac8.328,00' }
    ],
    total: '\u20ac10.488,00',
    dynamics: { accounts: '3', amount: '\u20ac3.276,00' }
  };
  const ROOMS = { rooms: '5', proRooms: '5', amount: '\u20ac1.933,20' };

  test('renders the heading, the table headers, one row per subscription, the total and the Dynamics sentence', () => {
    const text = render({ spendNotAssessed: SPEND });
    assert.ok(text.includes('Spend Counted, Not Assessed'), 'the section heading must render');
    assert.ok(text.includes('Tenant-level subscription') && text.includes('Units') && text.includes('EUR/yr'), 'the table headers');
    assert.ok(text.includes('Office 365 Extra File Storage 1000 \u20ac2.160'), 'row one: name, units, amount');
    assert.ok(text.includes('Dataverse Database Capacity 20 \u20ac8.328'), 'row two');
    assert.ok(text.includes('Tenant-level subscriptions total: \u20ac10.488'), 'the total line');
    assert.ok(text.includes('Dynamics 365 user licenses: 3 accounts, \u20ac3.276/yr'), 'the Dynamics sentence');
    assert.ok(text.includes('counted in spend and are not assessed'), 'and it says why nothing books them');
  });

  test('the section follows the tenant-level right-sizing section and precedes the account overview', () => {
    const text = render({ tenantRightSizing: ROOMS, spendNotAssessed: SPEND });
    const rooms = text.indexOf('Tenant-Level Right-Sizing');
    const spend = text.indexOf('Spend Counted, Not Assessed');
    const next = text.indexOf('Account & Role Overview');
    assert.ok(rooms !== -1 && spend !== -1 && next !== -1, 'all three markers must be present');
    assert.ok(rooms < spend && spend < next, 'tenant right-sizing, then the spend section, then the account overview');
  });

  test('CONTROL: without the block nothing about it renders', () => {
    const text = render({ otherSavings: '\u20ac60,00' });
    assert.ok(!text.includes('Spend Counted, Not Assessed'));
    assert.ok(!text.includes('Tenant-level subscription'));
    assert.ok(!text.includes('Dynamics 365 user licenses'));
    assert.ok(text.includes('Other savings'), 'non-vacuity: the rest of the page rendered');
  });

  test('an absent, null or empty spendNotAssessed renders no section (an empty object is truthy, so the parsed rows are the gate)', () => {
    for (const empty of [undefined, null, {}, { items: [], total: '', dynamics: null }, { items: [], total: '', dynamics: { accounts: '2', amount: '' } }]) {
      const text = render({ spendNotAssessed: empty });
      assert.ok(!text.includes('Spend Counted, Not Assessed'), `${JSON.stringify(empty)} must not render the section`);
    }
  });

  test('tenant-level subscriptions alone render the table and the total, with no Dynamics sentence', () => {
    const text = render({ spendNotAssessed: { items: SPEND.items, total: SPEND.total, dynamics: null } });
    assert.ok(text.includes('Spend Counted, Not Assessed'));
    assert.ok(text.includes('Tenant-level subscriptions total: \u20ac10.488'));
    assert.ok(!text.includes('Dynamics 365 user licenses'), 'no Dynamics accounts, no sentence');
  });

  test('Dynamics licences alone render the sentence, with no table', () => {
    const text = render({ spendNotAssessed: { items: [], total: '', dynamics: SPEND.dynamics } });
    assert.ok(text.includes('Spend Counted, Not Assessed'));
    assert.ok(text.includes('Dynamics 365 user licenses: 3 accounts, \u20ac3.276/yr'));
    assert.ok(!text.includes('Tenant-level subscription'), 'no subscriptions, no table and no total');
  });

  test('a single parsed subscription still renders (PowerShell collapses a one-element array to the element itself)', () => {
    const text = render({ spendNotAssessed: { items: SPEND.items[0], total: '\u20ac2.160,00', dynamics: null } });
    assert.ok(text.includes('Office 365 Extra File Storage 1000 \u20ac2.160'));
  });

  // The part of the Dynamics spend that a whole-account removal resting on sign-in evidence alone BOOKS (the second owner decision of 2026-10-12): the .txt
  // carries it on a line of its own, M365-AssessmentDoc.ps1 parses that into spendNotAssessed.dynamicsClaimed, and the page must not go on saying that no
  // finding books any of the Dynamics amount (the first fix round).
  const CLAIMED = { accounts: '2', amount: '\u20ac2.184,00' };
  // docxText joins the runs of a paragraph with a space ("/yr , of which"); the page itself has none there, so the paragraph checks read it closed up.
  const tight = (s) => s.replace(/\s+([,.;])/g, '$1');
  const section = (text) => {
    const from = text.indexOf('Spend Counted, Not Assessed');
    const to = text.indexOf('Account & Role Overview');
    assert.ok(from !== -1 && to > from, 'the section must be present and end before the account overview');
    return text.slice(from, to);
  };

  test('with the booked part present the intro names the one exception and the Dynamics paragraph says how much is booked for removal', () => {
    const text = render({ spendNotAssessed: { ...SPEND, dynamicsClaimed: CLAIMED } });
    assert.ok(text.includes('These amounts are inside the Total Annual Spend above. They are not savings, with one exception: the Dynamics 365 amount booked for removal below is already inside the Potential Annual Savings.'), 'the intro');
    assert.ok(tight(text).includes('Dynamics 365 user licenses: 3 accounts, \u20ac3.276/yr, of which \u20ac2.184/yr on 2 disabled, dormant or never-signed-in accounts is booked for removal.'), 'the paragraph names the booked part and the accounts');
    assert.ok(text.includes('The assessment collects no Dynamics usage, so these licences are counted in spend and not assessed, apart from the amount booked for removal.'), 'and its closing sentence keeps the exception');
    assert.ok(!text.includes('and no finding in this report books them'), 'the old intro is gone: it would contradict the paragraph');
    assert.ok(!text.includes('counted in spend and are not assessed'), 'and so is the old closing sentence');
  });

  test('CONTROL: without the key (absent, null, empty, or no amount) the section is the one it always was, to the byte', () => {
    const baseline = section(render({ spendNotAssessed: SPEND }));
    assert.ok(baseline.includes('and no finding in this report books them.'), 'non-vacuity: the old intro is in the baseline');
    assert.ok(baseline.includes('counted in spend and are not assessed.'), 'and so is the old closing sentence');
    assert.ok(!baseline.includes('booked for removal'), 'and nothing about a booked part');
    for (const absent of [null, {}, { accounts: '2', amount: '' }, { accounts: '', amount: '' }]) {
      assert.equal(section(render({ spendNotAssessed: { ...SPEND, dynamicsClaimed: absent } })), baseline, `${JSON.stringify(absent)} must render the section exactly as without the key`);
    }
  });

  test('the booked part is read only beside the Dynamics line it is a part of: with no Dynamics accounts the section is the subscriptions alone, in the old words', () => {
    const text = render({ spendNotAssessed: { items: SPEND.items, total: SPEND.total, dynamics: null, dynamicsClaimed: CLAIMED } });
    assert.ok(text.includes('and no finding in this report books them.'));
    assert.ok(!text.includes('booked for removal'));
    assert.ok(!text.includes('Dynamics 365 user licenses'));
  });

  test('the booked part with Dynamics licences alone (no subscriptions) renders the paragraph and no table', () => {
    const text = render({ spendNotAssessed: { items: [], total: '', dynamics: SPEND.dynamics, dynamicsClaimed: CLAIMED } });
    assert.ok(text.includes('with one exception'));
    assert.ok(tight(text).includes('of which \u20ac2.184/yr on 2 disabled, dormant or never-signed-in accounts is booked for removal.'));
    assert.ok(!text.includes('Tenant-level subscription'), 'no subscriptions, no table');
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
