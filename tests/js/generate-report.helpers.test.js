// generate-report.helpers.test.js -- unit tests for the pure helpers in
// generate-report.js, executed as the real shipped source (see helpers/extract.js
// for why the functions are extracted rather than required).
//
// asArray()/asKvRows() exist to undo PowerShell's ConvertTo-Json single-element
// array collapse. Getting them wrong does not crash: it silently drops or
// duplicates rows in the customer's Word document. Those are the cases pinned
// hardest below.

const { test, describe } = require('node:test');
const assert = require('node:assert/strict');
const path = require('path');
const { readSource, extractFunction, extractConst, compile } = require('./helpers/extract.js');

const LABEL = 'generate-report.js';
const src = readSource('generate-report.js');
// v0.9.208 moved imageType out of both generators into the shared house-template
// module, so it is extracted from THERE. Its body is unchanged; what changed is that
// there is now one implementation instead of two copies.
const BRAND_LABEL = 'docx-brand.js';
const brandSrc = readSource('docx-brand.js');

const code = [
  extractConst(src, 'MAX_CELL_TEXT', LABEL),
  extractFunction(src, 'capText', LABEL),
  extractFunction(brandSrc, 'imageType', BRAND_LABEL),
  extractFunction(src, 'asArray', LABEL),
  extractFunction(src, 'asKvRows', LABEL),
  extractFunction(src, 'tierAmountCell', LABEL)
].join('\n\n');

const { capText, imageType, asArray, asKvRows, tierAmountCell } = compile(
  code,
  ['capText', 'imageType', 'asArray', 'asKvRows', 'tierAmountCell'],
  LABEL,
  { path }
);

describe('asArray -- ConvertTo-Json collapse guard', () => {
  test('null and undefined become an empty array (nothing to iterate)', () => {
    assert.deepEqual(asArray(null), []);
    assert.deepEqual(asArray(undefined), []);
  });

  test('an already-empty array stays empty', () => {
    assert.deepEqual(asArray([]), []);
  });

  test('a collapsed single object is re-wrapped as a one-element array', () => {
    const one = { category: 'Dormant', amount: '1.000', count: 3 };
    assert.deepEqual(asArray(one), [one]);
  });

  test('a real multi-element array passes through unchanged, same order', () => {
    const rows = [{ a: 1 }, { a: 2 }, { a: 3 }];
    assert.deepEqual(asArray(rows), rows);
  });

  test('falsy-but-present scalars are preserved, not dropped', () => {
    // `v == null` must catch only null/undefined. 0 and '' are real values a
    // caller may legitimately iterate; treating them as absent would drop a row.
    assert.deepEqual(asArray(0), [0]);
    assert.deepEqual(asArray(''), ['']);
    assert.deepEqual(asArray(false), [false]);
  });
});

describe('asKvRows -- the collapse happens one level up from asArray', () => {
  // Source contract: kvTable fields are arrays of 2-element [key, value] tuples.
  // An outer array holding exactly ONE tuple serializes to the bare tuple
  // (["Admin Accounts","3"]), which asArray() cannot distinguish from a list of
  // two scalar rows.

  test('a lone [key, value] tuple is ONE row, not two', () => {
    assert.deepEqual(asKvRows(['Admin Accounts', '3']), [['Admin Accounts', '3']]);
  });

  test('the re-wrapped row keeps key and value in order', () => {
    const rows = asKvRows(['Guest Accounts', '17']);
    assert.equal(rows.length, 1);
    assert.equal(rows[0][0], 'Guest Accounts');
    assert.equal(rows[0][1], '17');
  });

  test('an array of tuples is returned as-is (already the right shape)', () => {
    const rows = [['Admin Accounts', '3'], ['Guest Accounts', '17']];
    assert.deepEqual(asKvRows(rows), rows);
  });

  test('a single-element array of one tuple is one row (not double-wrapped)', () => {
    assert.deepEqual(asKvRows([['Admin Accounts', '3']]), [['Admin Accounts', '3']]);
  });

  test('null / undefined / empty produce no rows', () => {
    assert.deepEqual(asKvRows(null), []);
    assert.deepEqual(asKvRows(undefined), []);
    assert.deepEqual(asKvRows([]), []);
  });

  test('numeric values in a lone tuple are still one row', () => {
    // The tuple value arrives as a number when PowerShell emitted an int.
    assert.deepEqual(asKvRows(['Admin Accounts', 3]), [['Admin Accounts', 3]]);
  });

  test('a 2-element array whose members ARE arrays is two rows, not one', () => {
    // The discriminator: the re-wrap must fire only when both members are
    // non-array scalars. Two real tuples must survive as two rows.
    const rows = [['A', '1'], ['B', '2']];
    assert.equal(asKvRows(rows).length, 2);
    assert.deepEqual(asKvRows(rows), rows);
  });

  test('a 3-element tuple-shaped array is NOT re-wrapped (only length-2 collapses)', () => {
    // Documents the boundary: the collapse ambiguity only exists at length 2.
    assert.equal(asKvRows(['A', 'B', 'C']).length, 3);
  });
});

describe('capText -- defensive cell-length cap', () => {
  test('short text is returned unchanged', () => {
    assert.equal(capText('Conditional Access (Entra ID P1)'), 'Conditional Access (Entra ID P1)');
  });

  test('null and undefined render as empty string, never the literal "null"', () => {
    assert.equal(capText(null), '');
    assert.equal(capText(undefined), '');
  });

  test('a zero value renders as "0", not as empty', () => {
    // `String(v ?? '')` must use ??, not ||, or a legitimate 0 disappears.
    assert.equal(capText(0), '0');
    assert.equal(capText(false), 'false');
  });

  test('text at exactly the cap is not truncated', () => {
    const exact = 'x'.repeat(2000);
    assert.equal(capText(exact), exact);
  });

  test('over-long text is truncated to the cap plus an ellipsis', () => {
    const out = capText('x'.repeat(2500));
    assert.equal(out.length, 2001);
    assert.ok(out.endsWith('\u2026'), 'truncated text should end with an ellipsis');
    assert.equal(out.slice(0, 2000), 'x'.repeat(2000));
  });

  test('non-string input is coerced rather than thrown on', () => {
    assert.equal(capText(1234), '1234');
  });
});

describe('imageType -- OOXML image type must follow the real extension (shared template helper)', () => {
  // The .jpg paths are the template artwork the generators actually load (docx-brand.js
  // ASSET_NAMES); the .png ones are the per-key overrides resolveAssets accepts, which
  // is the only way a png reaches this function today.
  test('.png is declared png (case-insensitively)', () => {
    assert.equal(imageType('assets/header-allpages.png'), 'png');
    assert.equal(imageType('assets/header-allpages.PNG'), 'png');
  });

  test('.jpg and .jpeg are declared jpg', () => {
    assert.equal(imageType('assets/header-allpages.jpg'), 'jpg');
    assert.equal(imageType('assets/header-frontpage.jpeg'), 'jpg');
  });

  test('a png elsewhere in the path does not fool the extension check', () => {
    assert.equal(imageType('C:/png-assets/header-frontpage.jpg'), 'jpg');
  });
});

describe('tierAmountCell -- money-display truth on tier tables', () => {
  test('a countOnly row renders a dash, never its amount', () => {
    // A countOnly row books no savings of its own; printing its amount would
    // double-count euros already claimed by a co-fired finding.
    assert.equal(tierAmountCell({ countOnly: true, amount: '\u20ac1.234,56' }), '\u2014');
  });

  test('an advisory row keeps its amount but is marked out of subtotal', () => {
    const out = tierAmountCell({ advisory: true, amount: '\u20ac999,00' });
    assert.ok(out.includes('\u20ac999,00'), 'advisory row must still show its amount');
    assert.ok(/advisory/i.test(out), 'advisory row must be marked as advisory');
    assert.ok(/not in subtotal/i.test(out), 'advisory row must say it is excluded from the subtotal');
  });

  test('an ordinary row renders its amount verbatim', () => {
    assert.equal(tierAmountCell({ amount: '\u20ac4.745,64' }), '\u20ac4.745,64');
  });

  test('countOnly wins over advisory when a row is somehow flagged both', () => {
    // Order matters: the dash is the safe rendering, so it must take precedence.
    assert.equal(tierAmountCell({ countOnly: true, advisory: true, amount: '\u20ac5,00' }), '\u2014');
  });

  test('explicitly false flags are treated as ordinary rows', () => {
    assert.equal(tierAmountCell({ countOnly: false, advisory: false, amount: '\u20ac1,00' }), '\u20ac1,00');
  });
});
