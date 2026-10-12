// remediation-doc.helpers.test.js -- unit tests for the pure helpers in
// remediation-doc.js, executed as the real shipped source.
//
// num()/fmtEur() decide every euro figure printed in the remediation proposal.
// A silent NaN or a mis-rounded figure is a customer-facing money defect, so the
// coercion and rounding rules are pinned explicitly.

const { test, describe } = require('node:test');
const assert = require('node:assert/strict');
const path = require('path');
const { readSource, extractFunction, extractConst, compile } = require('./helpers/extract.js');

const LABEL = 'remediation-doc.js';
const src = readSource('remediation-doc.js');
// v0.9.208 moved imageType into the shared house-template module (the consolidation is
// pinned in extraction-guards.test.js), so it is extracted from there.
const BRAND_LABEL = 'docx-brand.js';
const brandSrc = readSource('docx-brand.js');

const code = [
  extractConst(src, 'MAX_CELL_TEXT', LABEL),
  extractFunction(src, 'capText', LABEL),
  extractFunction(brandSrc, 'imageType', BRAND_LABEL),
  extractFunction(src, 'asArray', LABEL),
  extractFunction(src, 'num', LABEL),
  extractFunction(src, 'isTenantPkg', LABEL),
  extractConst(src, 'fmtEur', LABEL)
].join('\n\n');

const { capText, imageType, asArray, num, isTenantPkg, fmtEur } = compile(
  code,
  ['capText', 'imageType', 'asArray', 'num', 'isTenantPkg', 'fmtEur'],
  LABEL,
  { path }
);

describe('num -- numbers must never render as NaN', () => {
  test('finite numbers pass through unchanged, decimals intact', () => {
    assert.equal(num(0), 0);
    assert.equal(num(42), 42);
    assert.equal(num(1234.56), 1234.56);
    assert.equal(num(-17.5), -17.5);
  });

  test('numeric strings are coerced (PowerShell may emit either)', () => {
    assert.equal(num('1234.56'), 1234.56);
    assert.equal(num('0'), 0);
  });

  test("a non-numeric VALUE becomes 0 rather than NaN in the generator's own arithmetic", () => {
    // Scope: this pins num() as what it is -- a NaN guard around the sums and
    // percentages remediation-doc.js computes from figures the engine already
    // produced. A NaN reaching toLocaleString prints "NaN" in the customer's
    // proposal, which is the defect it exists to prevent. It is NOT a statement
    // that an unmeasured amount may be shown as zero.
    assert.equal(num('abc'), 0);
    assert.equal(num({}), 0);
    assert.equal(num(NaN), 0);
  });

  test("num itself still coerces undefined, but the VALIDATOR now rejects it first", () => {
    // Kept separate from the NaN cases above because the bare assertion reads like the
    // opposite of this repo's rule that unmeasured is never zero.
    //
    // It no longer is: the shape validator in remediation-doc.js rejects a payload whose
    // phase-package SavingsEUR/UserCount, compliance-package ComplianceCostEUR or
    // Totals.SavingsEUR/ComplianceCostEUR is absent or non-finite, so an absent amount
    // exits 1 and writes no document instead of rendering a euro zero (see the
    // "amount fields" suite in remediation-doc.validator.test.js). num() keeps its own
    // coercion as the render-time NaN guard behind that gate -- this pins the guard,
    // not a claim that absence is a legitimate zero.
    assert.equal(num(undefined), 0);
  });

  test('non-finite input becomes 0', () => {
    assert.equal(num(Infinity), 0);
    assert.equal(num(-Infinity), 0);
  });

  test('null coerces to 0 (Number(null) === 0)', () => {
    assert.equal(num(null), 0);
  });

  test('the guard returns a real number type, not a string', () => {
    assert.equal(typeof num('1234.56'), 'number');
  });
});

describe('fmtEur -- euro formatting for the proposal', () => {
  // fmtEur is `Math.round(num(v)).toLocaleString('de-DE')`, so any assertion on a
  // GROUPING SEPARATOR needs a full-ICU Node build. On a small-icu build de-DE falls
  // back to en-US and 1.000.000 arrives as 1,000,000. Those cases are skipped with a
  // reason rather than weakened -- the expected strings stay exactly as shipped -- and
  // each one has a locale-independent twin below it so coverage is never lost.
  const DE_GROUPING =
    new Intl.NumberFormat('de-DE').resolvedOptions().locale === 'de-DE';
  const NO_ICU_REASON = DE_GROUPING
    ? false
    : 'needs a full-ICU Node build: Intl de-DE resolved to ' +
      new Intl.NumberFormat('de-DE').resolvedOptions().locale;

  test('formats with the euro sign and de-DE thousands separators', { skip: NO_ICU_REASON }, () => {
    assert.equal(fmtEur(1000000), '\u20ac1.000.000');
    assert.equal(fmtEur(1234), '\u20ac1.234');
  });

  test('the euro sign is always present, whatever the locale data', () => {
    // Locale-independent twin of the case above: the sign is concatenated by
    // fmtEur itself, so it cannot depend on ICU.
    assert.ok(fmtEur(1000000).startsWith('\u20ac'));
    assert.ok(fmtEur(0).startsWith('\u20ac'));
  });

  test('rounds to whole euros (docx convention), half up', { skip: NO_ICU_REASON }, () => {
    assert.equal(fmtEur(1234.56), '\u20ac1.235');
    assert.equal(fmtEur(1234.49), '\u20ac1.234');
    assert.equal(fmtEur(0.5), '\u20ac1');
  });

  test('rounds half up below the grouping threshold (no ICU dependency)', () => {
    // Same rounding rule, at a magnitude with no thousands separator, so it holds
    // on a small-icu build too.
    assert.equal(fmtEur(0.5), '\u20ac1');
    assert.equal(fmtEur(99.56), '\u20ac100');
    assert.equal(fmtEur(99.49), '\u20ac99');
  });

  test('a small value under one euro rounds to zero, not to a blank', () => {
    assert.equal(fmtEur(0.4), '\u20ac0');
  });

  test('zero renders as a real zero figure', () => {
    assert.equal(fmtEur(0), '\u20ac0');
  });

  test('junk input renders as a euro zero, never "NaN"', () => {
    // This is the whole reason num() sits inside fmtEur().
    for (const bad of ['abc', undefined, null, {}, NaN, Infinity]) {
      const out = fmtEur(bad);
      assert.equal(out, '\u20ac0', `fmtEur(${String(bad)}) should be a euro zero, got ${out}`);
      assert.ok(!/NaN/.test(out), 'a euro figure must never render as NaN');
    }
  });

  test('numeric strings format the same as numbers', () => {
    assert.equal(fmtEur('1234.56'), fmtEur(1234.56));
  });

  test('no decimal component is ever shown', { skip: NO_ICU_REASON }, () => {
    // de-DE uses "," as the decimal separator; a whole-euro figure must not carry one.
    // Grouping-dependent: under en-US fallback the same figure is "\u20ac1,235", where the
    // comma is a THOUSANDS separator and this assertion would misfire.
    assert.ok(!fmtEur(1234.56).includes(','), 'whole-euro display must have no decimal part');
  });

  test('no decimal component is ever shown (locale-independent form)', () => {
    // Whatever the separators are, a whole-euro figure must not end in a fractional
    // tail of one or two digits.
    for (const v of [1234.56, 99.56, 0.5]) {
      assert.ok(
        !/[.,]\d{1,2}$/.test(fmtEur(v)),
        `fmtEur(${v}) must have no decimal part, got ${fmtEur(v)}`
      );
    }
  });
});

describe('asArray -- ConvertTo-Json collapse guard (remediation-doc copy)', () => {
  test('null and undefined become an empty array', () => {
    assert.deepEqual(asArray(null), []);
    assert.deepEqual(asArray(undefined), []);
  });

  test('a collapsed single phase object is re-wrapped', () => {
    const phase = { PhaseNumber: 1, Packages: [] };
    assert.deepEqual(asArray(phase), [phase]);
  });

  test('a real array passes through unchanged', () => {
    const phases = [{ PhaseNumber: 1 }, { PhaseNumber: 2 }];
    assert.deepEqual(asArray(phases), phases);
  });

  test('an empty array stays empty', () => {
    assert.deepEqual(asArray([]), []);
  });

  test('zero and empty string are preserved as real values', () => {
    assert.deepEqual(asArray(0), [0]);
    assert.deepEqual(asArray(''), ['']);
  });
});

describe('isTenantPkg -- a tenant-level package lists licences, not people (2026-10-11)', () => {
  test('the unassigned-seat pool and the Teams Rooms Pro-to-Basic package are tenant-level', () => {
    assert.equal(isTenantPkg({ Tags: ['UNASSIGNED_POOL'] }), true);
    assert.equal(isTenantPkg({ Tags: ['TEAMS_ROOMS_BASIC'] }), true);
  });

  test('an ordinary package, or one with no tags, is not', () => {
    assert.equal(isTenantPkg({ Tags: ['DISABLED_ACCOUNT'] }), false);
    assert.equal(isTenantPkg({ Tags: ['DORMANT', 'NO_ACTIVITY'] }), false);
    assert.equal(isTenantPkg({ Tags: [] }), false);
    assert.equal(isTenantPkg({}), false);
    assert.equal(isTenantPkg({ Tags: null }), false);
  });

  test('a PowerShell-collapsed scalar Tags value is still recognised (ConvertTo-Json drops a one-element array)', () => {
    assert.equal(isTenantPkg({ Tags: 'TEAMS_ROOMS_BASIC' }), true);
    assert.equal(isTenantPkg({ Tags: 'UNASSIGNED_POOL' }), true);
    assert.equal(isTenantPkg({ Tags: 'DORMANT' }), false);
  });

  test('the tag is found among several', () => {
    assert.equal(isTenantPkg({ Tags: ['DORMANT', 'TEAMS_ROOMS_BASIC'] }), true);
  });
});

describe('capText -- defensive cell-length cap (remediation-doc copy)', () => {
  test('short text is unchanged', () => {
    assert.equal(capText('Downgrade E3 to E1'), 'Downgrade E3 to E1');
  });

  test('null and undefined render as empty string', () => {
    assert.equal(capText(null), '');
    assert.equal(capText(undefined), '');
  });

  test('zero renders as "0"', () => {
    assert.equal(capText(0), '0');
  });

  test('over-long text is truncated with an ellipsis', () => {
    const out = capText('x'.repeat(3000));
    assert.equal(out.length, 2001);
    assert.ok(out.endsWith('\u2026'));
  });

  test('text at exactly the cap is not truncated', () => {
    const exact = 'x'.repeat(2000);
    assert.equal(capText(exact), exact);
  });
});

describe('imageType -- OOXML image type (shared template helper)', () => {
  // Same artwork the proposal generator loads (docx-brand.js ASSET_NAMES); the .png
  // spellings are the per-key overrides resolveAssets accepts.
  test('.png is declared png, case-insensitively', () => {
    assert.equal(imageType('assets/footer-frontpage.png'), 'png');
    assert.equal(imageType('assets/FOOTER-FRONTPAGE.PNG'), 'png');
  });

  test('.jpg is declared jpg', () => {
    assert.equal(imageType('assets/footer-frontpage.jpg'), 'jpg');
  });
});

describe('the two generators keep their duplicated helpers in step', () => {
  // capText/asArray are still copied verbatim between generate-report.js and
  // remediation-doc.js. If one is fixed and the other is not, the two customer
  // documents disagree. Compare the extracted source text directly.
  //
  // imageType is deliberately NOT in this loop any more: v0.9.208 consolidated it into
  // the shared house-template module, so the drift this guard exists to catch is now
  // structurally impossible for it. The consolidation is pinned positively in
  // extraction-guards.test.js instead -- dropping the case without pinning the new
  // shape would just be deleting a failing test.
  const reportSrc = readSource('generate-report.js');

  for (const name of ['capText', 'asArray']) {
    test(`${name}() is identical in both generators`, () => {
      const a = extractFunction(reportSrc, name, 'generate-report.js').trim();
      const b = extractFunction(src, name, LABEL).trim();
      assert.equal(
        b.replace(/\r/g, ''),
        a.replace(/\r/g, ''),
        `${name}() has drifted between generate-report.js and remediation-doc.js`
      );
    });
  }

  test('MAX_CELL_TEXT is the same cap in both generators', () => {
    assert.equal(
      extractConst(src, 'MAX_CELL_TEXT', LABEL),
      extractConst(reportSrc, 'MAX_CELL_TEXT', 'generate-report.js')
    );
  });
});
