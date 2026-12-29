#!/usr/bin/env node
// remediation-doc.js — Produces the EASI-branded remediation proposal document
// from the M365-RemediationDoc.ps1 JSON payload (RemediationEngine plan).
// Usage: node report/remediation-doc.js <payload.json> <output.docx> [--assets <dir>] [--cover <img>] [--cover-header <img>] [--header <img>] [--engagement <json>]
//
// This document presents findings, savings, risk, prerequisites, verification
// questions and renewal deadlines only. It intentionally carries NO effort hours,
// payback bands, hourly rate, or engagement price -- the effort/pricing/timeline
// conversation is handled separately as a fixed-price quotation. The engine still
// computes effort/payback (they ride in the payload) but they are never rendered.
//
// Everything visual comes from docx-brand.js (the EASI template as code), shared with
// generate-report.js so the two deliverables cannot drift apart.

const fs = require('fs');
const path = require('path');
const { Packer, HeadingLevel, Paragraph } = require('docx');
const template = require('./docx-brand.js');

// ── CLI Args ────────────────────────────────────────────────────────────────
const cli = template.parseCli(process.argv.slice(2), path.resolve(__dirname, '..'));
const inputPath  = cli.inputPath;
const outputPath = cli.outputPath;

if (!inputPath || !outputPath) {
  console.error('Usage: node report/remediation-doc.js <payload.json> <output.docx> [--assets <dir>] [--cover <img>] [--cover-header <img>] [--header <img>] [--engagement <json>]');
  process.exit(1);
}

let data;
try {
  data = JSON.parse(fs.readFileSync(inputPath, 'utf8'));
} catch (err) {
  console.error(`Failed to read or parse input file "${inputPath}": ${err.message}`);
  process.exit(1);
}

const brand = template.forReport(data);
const { text: txt, para, emptyPara, pageBreak, heading, bullet } = brand;
const PURPLE = brand.BRAND.ACCENT;


// ── Payload shape validation ────────────────────────────────────────────────
// Structural checks only -- these assert the payload has the keys/types
// M365-RemediationDoc.ps1 always emits (Phases/ComplianceLane/Unplanned/
// TargetLicense/Totals, see its $strippedPlan and $payload construction plus the
// TargetLicense attachment that follows it), NOT that any values are
// non-zero. A real tenant with 0 recoverable spend and few users is a VALID
// payload and must pass. A payload missing a required key, or with a key
// present but of the wrong fundamental type (e.g. Phases as a string/number
// instead of an array), indicates an upstream PowerShell contract break --
// that must fail loudly instead of silently rendering a "€0 across 0 users"
// docx with exit code 0.
const shapeErrors = [];

if (data === null || typeof data !== 'object' || Array.isArray(data)) {
  shapeErrors.push('root payload must be a JSON object');
} else {
  const plan = data.plan;
  if (plan === null || typeof plan !== 'object' || Array.isArray(plan)) {
    shapeErrors.push('"plan" is missing or is not an object');
  } else {
    // Phases/ComplianceLane/Unplanned: PowerShell's ConvertTo-Json collapses a
    // single-element array to a bare object, and an empty array to `[]` (still
    // an array) -- so the valid shapes here are "array" or "single object",
    // never a primitive (string/number/boolean).
    // TargetLicense (base-license-only cohort rollup) is validated the same way:
    // M365-RemediationDoc.ps1 always attaches it as the 5th plan key; Totals is
    // validated separately below. A missing or null value here is an upstream
    // contract break -- fail loud rather than silently emit a proposal without
    // the License Right-Sizing section. Unlike the three list keys, TargetLicense
    // is a SINGLE aggregate object, never an array: an array would pass the shared
    // array-or-object check, then read as AssessedCount undefined in the renderer
    // and drop the whole section with exit 0 (cubic PR #139) -- reject it here.
    for (const key of ['Phases', 'ComplianceLane', 'Unplanned', 'TargetLicense']) {
      const val = plan[key];
      if (val === undefined) {
        shapeErrors.push(`"plan.${key}" is missing`);
      } else if (val === null || typeof val !== 'object') {
        shapeErrors.push(`"plan.${key}" must be an array or object, got ${val === null ? 'null' : typeof val} (${JSON.stringify(val)})`);
      } else if (key === 'TargetLicense' && Array.isArray(val)) {
        shapeErrors.push(`"plan.TargetLicense" must be a single object, got array (${val.length} element(s))`);
      }
    }

    // Totals must be present as an object (source: RemediationEngine's plan.Totals,
    // carrying SavingsEUR/UserCount/ComplianceCostEUR). UserCount is the
    // user-count field this check anchors on; it must be a valid non-negative
    // number when present -- a missing/absent value simply means an unpopulated
    // Totals block, which is a shape problem, not a legitimate zero.
    const totals = plan.Totals;
    if (totals === undefined || totals === null || typeof totals !== 'object' || Array.isArray(totals)) {
      shapeErrors.push('"plan.Totals" is missing or is not an object');
    } else if (!('UserCount' in totals)) {
      shapeErrors.push('"plan.Totals.UserCount" is missing');
    } else if (totals.UserCount === null) {
      shapeErrors.push('"plan.Totals.UserCount" must be a non-negative number, got null');
    } else if (typeof totals.UserCount !== 'number') {
      shapeErrors.push(`"plan.Totals.UserCount" must be a non-negative number, got ${typeof totals.UserCount} (${JSON.stringify(totals.UserCount)})`);
    } else {
      const uc = totals.UserCount;
      if (!Number.isFinite(uc) || uc < 0) {
        shapeErrors.push(`"plan.Totals.UserCount" must be a non-negative number, got ${JSON.stringify(totals.UserCount)}`);
      }
    }

    // Every package and total amount must be present, finite and non-negative. An
    // ABSENT amount is a payload-shape defect, never a legitimate zero: num() below
    // coerces anything unusable to 0 at RENDER time, which is a NaN guard for the
    // arithmetic done over figures the engine has already produced -- it must not be
    // the thing that decides what a missing figure means. Without this check an absent
    // SavingsEUR reached the customer as "EUR 0", i.e. this repo's "unmeasured is not
    // zero" rule inverted, and with exit code 0.
    //
    // RemediationEngine.psm1 always emits these as decimals (:470-472 for the pool
    // package, :576-578 per package, :723-726 for Totals), and M365-RemediationDoc.ps1
    // only strips Users[] -- so no payload built by the pipeline can trip any of this.
    // What it catches is a hand-made or upstream-broken payload, which must fail loudly.

    // Mirrors asArray (the render-time helper) EXACTLY. It used to return [] for a
    // primitive where asArray returns [v], and that gap was not cosmetic: a primitive
    // Packages value was skipped by every check here and then rendered as a row, so a
    // payload could add blank EUR-0 rows to a phase whose total still read the right
    // figure, at exit 0. Any divergence between these two reintroduces that.
    const asList = (v) => (v == null ? [] : Array.isArray(v) ? v : [v]);

    // Elements must be objects before their fields mean anything. Without this a
    // numeric 0 element passed the amount checks outright, because pkg && pkg.X
    // evaluates to the falsy pkg itself (0), and 0 is a perfectly finite number.
    const requireObject = (val, label) => {
      if (val === null || typeof val !== 'object' || Array.isArray(val)) {
        const got = val === null
          ? 'null'
          : Array.isArray(val)
            ? 'array'
            : typeof val;
        shapeErrors.push(`"${label}" must be an object (got ${got})`);
        return false;
      }
      return true;
    };

    // Negatives are rejected too. The audit cannot produce one -- OutputWriter.psm1:152
    // clamps every per-row saving to Max(0, ...) before it reaches the CSV the engine
    // reads, and every compliance figure is a sum of price-derived amounts -- so a
    // negative here means the hand-off is broken, and a negative saving or user count on
    // a customer page is worse than a loud refusal. Zero stays valid throughout: a
    // tenant with nothing recoverable is a legitimate result, not a failed run.
    const requireAmount = (val, label) => {
      if (val === undefined) {
        shapeErrors.push(`"${label}" must be a finite number (got undefined)`);
      } else if (val === null) {
        shapeErrors.push(`"${label}" must be a finite number (got null)`);
      } else if (typeof val !== 'number') {
        shapeErrors.push(`"${label}" must be a finite number (got ${typeof val} ${JSON.stringify(val)})`);
      } else if (!Number.isFinite(val)) {
        // JSON has no Infinity/NaN literal, but 1e999 parses to Infinity.
        shapeErrors.push(`"${label}" must be a finite number (got ${String(val)})`);
      } else if (val < 0) {
        shapeErrors.push(`"${label}" must be a non-negative number (got ${val})`);
      }
    };

    // Phases collapse to a bare object under ConvertTo-Json, and so do their Packages;
    // asList handles that the same way the renderer does, so the [i][j] path in a
    // message is the one the renderer would have walked.
    asList(plan.Phases).forEach((ph, i) => {
      if (!requireObject(ph, `plan.Phases[${i}]`)) return;
      asList(ph.Packages).forEach((pkg, j) => {
        const at = `plan.Phases[${i}].Packages[${j}]`;
        if (!requireObject(pkg, at)) return;
        requireAmount(pkg.SavingsEUR, `${at}.SavingsEUR`);
        requireAmount(pkg.UserCount, `${at}.UserCount`);
      });
    });

    asList(plan.ComplianceLane).forEach((pkg, i) => {
      const at = `plan.ComplianceLane[${i}]`;
      if (!requireObject(pkg, at)) return;
      requireAmount(pkg.ComplianceCostEUR, `${at}.ComplianceCostEUR`);
      requireAmount(pkg.UserCount, `${at}.UserCount`);
    });

    // The Unplanned appendix exists so money that no package claimed still appears --
    // "loud appendix, figures never vanish silently". An absent figure THERE is the
    // same defect as anywhere else, and arguably the worst place for it: the section
    // whose whole job is to stop amounts disappearing would have printed EUR 0.
    // Engine: RemediationEngine.psm1:398 and :421 seed every entry with
    // Users/SavingsEUR/ComplianceCostEUR before incrementing, so all three are always
    // emitted (:721 projects them to PSCustomObjects).
    asList(plan.Unplanned).forEach((row, i) => {
      const at = `plan.Unplanned[${i}]`;
      if (!requireObject(row, at)) return;
      requireAmount(row.Users, `${at}.Users`);
      requireAmount(row.SavingsEUR, `${at}.SavingsEUR`);
      requireAmount(row.ComplianceCostEUR, `${at}.ComplianceCostEUR`);
    });

    // Guarded on the same shape test as above so a missing Totals reports once, not
    // three times.
    if (totals !== undefined && totals !== null && typeof totals === 'object' && !Array.isArray(totals)) {
      requireAmount(totals.SavingsEUR, 'plan.Totals.SavingsEUR');
      requireAmount(totals.ComplianceCostEUR, 'plan.Totals.ComplianceCostEUR');
    }
  }
}

if (shapeErrors.length > 0) {
  console.error(`Malformed remediation payload "${inputPath}" -- refusing to generate a document from an invalid shape:`);
  for (const e of shapeErrors) console.error(`  - ${e}`);
  process.exit(1);
}

// ── Helper Functions ────────────────────────────────────────────────────────
// Defensive cap on cell text length: a pathological field in the input JSON
// (corrupted export, runaway action text) must not bloat the docx or hang layout.
const MAX_CELL_TEXT = 2000;
/**
 * Caps a cell/run text at MAX_CELL_TEXT characters.
 * @param {*} v
 * @returns {string}
 */
function capText(v) {
  const s = String(v ?? '');
  return s.length > MAX_CELL_TEXT ? s.slice(0, MAX_CELL_TEXT) + '…' : s;
}


// Header + data rows in the template grid (text capped). Widths are proportions.
/**
 * Header-plus-rows table wrapper: caps every cell before the template grid.
 * @param {string[]} headers
 * @param {Array<Array>} rows
 * @param {number[]} widths
 * @returns {Table}
 */
function dataTable(headers, rows, widths) {
  return brand.gridTable(headers, rows.map(row => row.map(value => capText(reviewed ? brand.reportText(value) : value))), widths);
}

// PowerShell's ConvertTo-Json collapses single-element arrays to scalars --
// every iterated payload field must pass through this guard.
/**
 * Normalises a payload field that PowerShell may have collapsed to a scalar.
 * @param {*} v
 * @returns {Array}
 */
function asArray(v) {
  if (v == null) return [];
  return Array.isArray(v) ? v : [v];
}

// Numbers must never render as NaN -- coerce defensively.
/**
 * Coerces a payload number defensively so nothing renders as NaN.
 * @param {*} v
 * @returns {number}
 */
function num(v) {
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
}

// A tenant-level package lists LICENCES, not people (its rows carry a part number, not a user): the unassigned-seat
// pool and the Teams Rooms Pro-to-Basic package. One predicate for every site that must not count its rows as users.
// Twin of isTenantPkg() in M365-RemediationPlan.ps1's page script -- change both together.
/**
 * Whether a package lists licences rather than people.
 * @param {{Tags?: *}} p
 * @returns {boolean}
 */
function isTenantPkg(p) {
  const t = asArray(p.Tags);
  return t.includes('UNASSIGNED_POOL') || t.includes('TEAMS_ROOMS_BASIC');
}

// Like the HTML phase header, round once for display, after adding the
// authoritative package values. Leave each amount and the plan totals untouched.
const phaseSavings = packages => packages.reduce((sum, p) => sum + num(p.SavingsEUR), 0);
const fmtEur   = v => '€' + Math.round(num(v)).toLocaleString('de-DE');
// NOTE: effort hours and payback bands are intentionally NOT rendered. The engine
// still computes EffortHours/Band (carried in the payload, reversible), but the
// proposal presents only findings, savings, risk, prerequisites and renewal
// deadlines -- the effort/pricing/timeline conversation is handled separately as
// a fixed-price quotation. Do not reintroduce hour or payback figures here.

// ── Parse payload ───────────────────────────────────────────────────────────
const d = { ...data, reportDate: brand.reportDate(data.reportDate), generatedOn: brand.reportDate(data.generatedOn) };
const plan = d.plan || {};
const totals = plan.Totals || {};
const phases = asArray(plan.Phases);
const complianceLane = asArray(plan.ComplianceLane);
const unplanned = asArray(plan.Unplanned);
const targetLicense = plan.TargetLicense || {};
const reviewed = plan.AssessmentTextMode === 'Reviewed';

function packageDisplay(p) {
  const d = p.Display;
  const text = s => typeof s === 'string' && s.trim().length > 0;
  return reviewed && d && (d.Status === 'Reviewed' || d.Status === 'Fallback') &&
    [d.Title, d.Lead, d.ScopeUnit, d.Verify].every(text) && typeof d.Question === 'string' &&
    Array.isArray(d.Checks) && d.Checks.every(text) &&
    asArray(p.Prerequisites).every(s => d.Checks.includes(s)) &&
    (!p.VerificationQuestion || p.VerificationQuestion === d.Question) &&
    Array.isArray(d.Actions) && d.Actions.length && d.Actions.every(text) ? d : null;
}

function scope(p) {
  const count = num(p.UserCount);
  if (!reviewed) return count;
  const unit = packageDisplay(p)?.ScopeUnit || (isTenantPkg(p)
    ? (asArray(p.Tags).includes('UNASSIGNED_POOL') ? 'license product' : 'room license') : 'account');
  return count + ' ' + unit + (count === 1 ? '' : 's');
}

// Dashboard's exact phase titles -- KEEP IN SYNC with M365-RemediationPlan.ps1
const PHASE_TITLES = {
  1: 'Phase 1',
  2: 'Phase 2',
  3: 'Phase 3'
};

// ── Build Document Sections ─────────────────────────────────────────────────
const children = [];

// ── COVER PAGE + TABLE OF CONTENTS (the EASI template composition) ───────────
const coverLines = [
  [txt('Companion to the License Optimization Assessment of ' + capText(d.reportDate || ''))]
];
if (d.customerName) coverLines.push([txt('Prepared for ', brand.coverLabel), txt(capText(d.customerName), { bold: true, ...brand.coverName })]);
if (d.generatedOn) coverLines.push([txt('Prepared on ' + capText(d.generatedOn))]);
const identity = brand.readIdentity(cli.engagementPath);
children.push(...brand.coverPage({
  title: 'M365 License Remediation Proposal',
  lines: coverLines,
  identity,
  classification: 'Confidential'
}));
children.push(...brand.tocPage());

// ── EXECUTIVE SUMMARY ───────────────────────────────────────────────────────
children.push(heading('Executive Summary'));
if (d.reportView) children.push(para(d.reportView.Label, { italics: true, after: 100 }));

const totSavings = num(totals.SavingsEUR);
const totUsers   = num(totals.UserCount);
const totComp    = num(totals.ComplianceCostEUR);
const userCountText = totUsers.toLocaleString('de-DE');

if (reviewed) {
  const count = phases.reduce((n, ph) => n + asArray(ph.Packages).length, complianceLane.length);
  const indicator = (label, amount) => [
    brand.cellPara(label),
    brand.cellPara([txt(amount, {bold: true, color: PURPLE, size: 28})])
  ];
  children.push(brand.calloutTable([
    indicator(d.reportView?.TrialNotice ? 'Annual Optimization Potential' : 'Potential Annual Savings', fmtEur(totSavings) + '/yr'),
    indicator('Remediation Packages', String(count)),
    indicator('Potential Compliance Costs', fmtEur(totComp) + '/yr'),
    indicator('Accounts with Actions', userCountText)
  ]));
  children.push(emptyPara());
}
const summaryRuns = reviewed ? [
  txt('The plan covers ' + userCountText + (totUsers === 1 ? ' account.' : ' accounts.')),
  txt(d.reportView?.TrialNotice ? ' The estimated annual optimization potential is ' : ' The audit estimates potential annual savings of '),
  txt(fmtEur(totSavings), { bold: true, color: PURPLE }),
  txt(' as of ' + capText(d.reportDate || '') + '. Annual estimates are rounded for display.')
] : [
  txt('The License Optimization Assessment of ' + capText(d.reportDate || '') +
      ' identified an estimated '),
  txt(fmtEur(totSavings) + '/yr', { bold: true, color: PURPLE }),
  txt(' in recoverable license spend across '),
  txt(userCountText + ' users', { bold: true }),
  txt('. The work is grouped into the phased packages below, sequenced from no-interaction reclaims through per-user verified right-sizing to structural changes.')
];

children.push(para(summaryRuns, { after: 200 }));
if (d.reportView?.ActionsReview) children.push(para(d.reportView.ActionsReview, { after: 120 }));
if (d.reportView?.TrialNotice) children.push(para(d.reportView.TrialNotice, { after: 120 }));
if (d.reportView?.Notes?.length) {
  children.push(para([txt(d.reportView.Heading, { bold: true })], { after: 60 }));
  for (const note of d.reportView.Notes) children.push(para(brand.reportMoney(note.Notice), { after: 120 }));
}

if (reviewed && (complianceLane.length || totComp > 0)) {
  children.push(para('The plan records ' + fmtEur(totComp) + ' in estimated additional annual license costs. Compliance costs are separate from savings. Preserve required protection and obtain security owner approval for any exception.', { after: 200 }));
} else if (totComp > 0) {
  children.push(para([
    txt('Separately, an estimated '),
    txt(fmtEur(totComp) + '/yr', { bold: true }),
    txt(' in compliance cost may be required to close identified licensing gaps -- this is a cost to de-risk, not a saving, and is kept out of the recoverable-spend figures above.')
  ], { after: 200 }));
}

// Per-phase summary table
children.push(dataTable(
  ['Phase', 'Packages', reviewed ? 'Accounts' : 'Users', reviewed ? 'Potential Annual Savings' : 'Recoverable EUR/yr'],
  phases.map(ph => {
    const pkgs = asArray(ph.Packages);
    const phSav = phaseSavings(pkgs);
    // Tenant-level package rows (the pool's SKUs, the Rooms package's licences) are not people -- exclude from "Users".
    const phUsr = pkgs.reduce((a, p) => a + (isTenantPkg(p) ? 0 : num(p.UserCount)), 0);
    return [PHASE_TITLES[num(ph.Number)] || ('Phase ' + ph.Number), pkgs.length, phUsr, fmtEur(phSav)];
  }),
  [3100, 1550, 1560, 3150]
));

children.push(emptyPara());
children.push(para([
  txt(reviewed ? 'This proposal is advisory. Your organization decides which changes to approve. Phase 2 also requires confirmation for each account.'
    : 'All actions in this proposal are advisory: each work package presents options based on observed usage, and the appropriate decision for each user remains with your organization. Phase 2 packages require per-user verification -- no change is executed before confirmation.', { italics: true })
]));

// ── PHASE SECTIONS ──────────────────────────────────────────────────────────
// Compact per-package detail list rendered under each phase/lane table.
/**
 * Compact per-package detail paragraphs (action, steps, prerequisites, verification question).
 * @param {Array<Object>} pkgs
 * @returns {Paragraph[]}
 */
function packageDetails(pkgs) {
  const out = [];
  const displayText = value => capText(brand.reportText(value));
  for (const pkg of pkgs) {
    const display = packageDisplay(pkg);
    if (display) {
      // Link every check and question to its conditional action and outcome.
      const label = (title, size = 21) => new Paragraph({
        children: [txt(displayText(title), { bold: true, size, color: PURPLE })],
        keepNext: true, spacing: { before: 120, after: 60 }
      });
      const content = [display.Lead, ...display.Checks, display.Question, ...display.Actions, display.Verify];
      const together = content.join(' ').length < 950 && content.length < 11;
      out.push(label(display.Title, 24), para(displayText(display.Lead), { after: 100, keepNext: together }));
      if (display.Checks.length || display.Question) {
        out.push(label('Before proceeding'));
        for (const check of display.Checks) out.push(bullet(displayText(check), 0, together));
        if (display.Question) out.push(para([txt(displayText(display.Question), { bold: true })], { keepNext: together }));
      }
      out.push(label('Recommended action'));
      for (const action of display.Actions) out.push(bullet(displayText(action), 0, together));
      out.push(label('How to verify the outcome'), para(displayText(display.Verify)));
      out.push(emptyPara());
      continue;
    }
    const runs = [txt(capText(pkg.Action), { bold: true })];
    out.push(para(runs, { after: 40 }));
    if (pkg.Steps && String(pkg.Steps).trim() !== '') {
      out.push(para([txt(capText(pkg.Steps))], { after: 40 }));
    }
    const prereqs = asArray(pkg.Prerequisites).filter(p => p != null && String(p).trim() !== '');
    if (prereqs.length > 0) {
      out.push(para([
        txt('Prerequisites: ', { bold: true }),
        txt(capText(prereqs.join('; ')))
      ], { after: 40 }));
    }
    if (pkg.VerificationQuestion && String(pkg.VerificationQuestion).trim() !== '') {
      out.push(para([
        txt('Verification per user: ', { bold: true }),
        txt(capText(pkg.VerificationQuestion))
      ], { after: 40 }));
    }
    out.push(emptyPara());
  }
  return out;
}

for (const ph of phases) {
  const phNum = num(ph.Number);
  const pkgs = asArray(ph.Packages);

  children.push(pageBreak());
  children.push(heading(PHASE_TITLES[phNum] || ('Phase ' + phNum)));

  if (pkgs.length === 0) {
    children.push(para(reviewed ? 'The audit identified no Phase ' + phNum + ' savings packages in this run.' : 'Nothing found -- this area is already optimized.'));
    continue;
  }

  const phSav = phaseSavings(pkgs);
  const phUsr = pkgs.reduce((a, p) => a + (isTenantPkg(p) ? 0 : num(p.UserCount)), 0);
  children.push(para([
    txt('Phase subtotal: ', { bold: true }),
    txt(fmtEur(phSav) + (reviewed ? '/yr potential savings' : '/yr recoverable'), { bold: true, color: PURPLE }),
    txt('   ' + phUsr + (phUsr === 1 ? ' account in scope' : ' accounts in scope'))
  ], { after: 200 }));

  children.push(dataTable(
    reviewed ? ['Action', 'Scope', 'Potential annual savings', 'Deadline'] : ['Action', 'Users', 'Recoverable EUR/yr', 'Deadline'],
    pkgs.map(p => [
      packageDisplay(p)?.Title || p.Action,
      scope(p),
      fmtEur(p.SavingsEUR),
      p.DeadlineLabel || (p.DeadlineDate ? brand.reportDate(String(p.DeadlineDate)) : '—')
    ]),
    reviewed ? [3220, 1720, 1910, 2510] : [4200, 900, 2400, 1860]
  ));

  children.push(emptyPara());
  children.push(...packageDetails(pkgs));
}

// -- LICENSE RIGHT-SIZING (conditional) --------------------------------------
// The plain-dash rule above is DELIBERATE, not an oversight: this section's separator
// stays ASCII because matching the file's box-drawing separators would put non-ASCII
// characters into a section whose strings are ASCII-guarded by test (Global Constraint 3).
//
// ONE paragraph plus the locked disclaimer. Until 2026-08-02 this section mirrored the
// dashboard's second tab -- two euro paragraphs, five cohort lines, a population list and a
// ten-rung mix table. The owner withdrew that tab as complexity a customer could not act on,
// and the section shrinks with it: on the reference run the table listed ten rungs, eight of
// which nobody was moving onto, to explain 19 candidate changes worth 1.3% of the report.
// A proposal document states the finding; the dashboard carries the detail.
//
// Base-license-only view, and AGGREGATE ONLY: the docx payload has TargetLicense.Users
// stripped, so no Name/UPN/Dept can reach this section and no per-user table is possible.
if (num(targetLicense.AssessedCount) > 0) {
  children.push(pageBreak());
  children.push(heading('License Right-Sizing'));

  const tlOpp      = num(targetLicense.OpportunityAnnualEUR);
  const tlC        = num(targetLicense.CommittedAnnualEUR);
  const tlAssessed = num(targetLicense.AssessedCount);
  const tlCorrect  = num(targetLicense.CorrectlySizedCount);
  // A QUALIFIER on the held count, not a state of its own -- see the sentence below.
  const tlOnPrem   = num(targetLicense.BlockedOnPremMailboxCount);
  // ONE "held" number, not three. Blocked, dependency-held and compliance-offset are three
  // different reasons for the same outcome -- the account stays on the base it holds -- and
  // the rarer two are zero on most tenants. Summing them keeps the sentence true where they
  // are not, without the per-state enumeration the fold removed. None of the three is
  // "validated": that word belongs to CorrectlySized alone, and the sentence keeps them
  // either side of its "and".
  const tlHeld = num(targetLicense.BlockedCount)
               + num(targetLicense.DependencyHeldCount)
               + num(targetLicense.OffsetByComplianceCount);
  // Candidates for a base change, summed from the rows' OWN MoverCount. NEVER derived from
  // UserCount: a rung holds both users moving onto it and users the model validated as
  // already sitting on it, so UserCount is not a candidate count. This is the engine
  // invariant the dashboard's shortlist reproduces per-user, so both surfaces state one
  // number (19 on the reference run, from either direction).
  const tlMovers = asArray(targetLicense.MixRows).reduce((a, m) => a + num(m && m.MoverCount), 0);

  // The population half of the sentence. Built as ONE string -- and the on-premises clause
  // is ONE unbroken literal -- because it is byte-identical to the dashboard's own summary
  // sentence, and a source-level grep across the two files is what keeps them that way.
  // Split across runs it would still render identically and stop being greppable.
  //
  // The on-premises clause is ADDITIVE CONTEXT, never a per-row causation claim. It matters
  // because "held" otherwise invites the reader to expect a better re-run, and where the
  // mailbox is on-premises Microsoft 365's usage reports can never see it.
  let tlRest = tlCorrect + (tlCorrect === 1 ? ' account has' : ' accounts have')
    + ' appropriate licensing. The audit retained the current base license for ' + tlHeld
    + (tlHeld === 1 ? ' account.' : ' accounts.');
  if (tlOnPrem > 0) tlRest += ' Microsoft 365 usage reports cannot measure email activity for the '
    + tlOnPrem + (tlOnPrem === 1 ? ' on-premises mailbox.' : ' on-premises mailboxes.');

  const tlRuns = [txt('Across '),
                  txt(String(tlAssessed) + ' assessed users', { bold: true })];
  if (tlMovers > 0) {
    tlRuns.push(txt(', '));
    tlRuns.push(txt(String(tlMovers) + ' candidate base-license change(s)', { bold: true }));
    tlRuns.push(txt(' were identified worth '));
    tlRuns.push(txt(fmtEur(tlOpp) + '/yr', { bold: true, color: PURPLE }));
    // GATED: "of which EUR 0/yr is already captured" is noise on a plan that packages none
    // of these moves. The figure is the aggregate's own slice-level Committed total.
    if (tlC > 0) {
      tlRuns.push(txt(', of which '));
      tlRuns.push(txt(fmtEur(tlC) + '/yr', { bold: true, color: PURPLE }));
      tlRuns.push(txt(' is already captured by the remediation packages in this plan'));
    }
    tlRuns.push(txt('. ' + tlRest));
  } else {
    // Zero-mover posture, matching the card: state the finding rather than print
    // "0 candidate base-license change(s) ... worth EUR 0/yr".
    tlRuns.push(txt(', no candidate base-license change was identified. ' + tlRest));
  }
  if (reviewed && tlMovers > 0) {
    const overlap = tlC > 0 ? ', including ' + fmtEur(tlC) + ' already in the plan. Do not add the two figures.' : '.';
    const count = tlMovers + ' of ' + tlAssessed + ' accounts assessed for a base license';
    const note = d.reportView?.RightSizingNote;
    const context = (tlCorrect || tlHeld || tlOnPrem) ? ' ' + tlRest : '';
    children.push(para(count + (tlMovers === 1 ? ' has' : ' have') + ' a possible change. The annual estimate is '
      + fmtEur(tlOpp) + overlap + context + (note ? ' ' + note : ''), { after: 160 }));
  } else {
    children.push(para(tlRuns, { after: 160 }));
  }

  // Section 3.4 locked disclaimer -- rendered straight from the payload
  // (single source of truth = TargetLicense.Disclaimer, PS $script:TargetLicenseDisclaimer).
  //
  // Adjacent to the money it qualifies, for the reason the dashboard records at its own
  // disclaimer splice: the sentence forbidding these figures from being added to the plan's
  // Optimization Potential is worthless several paragraphs further down. With the section at
  // one paragraph there is nowhere else it could go -- the source-order pin in
  // tests/RemediationDoc.Tests.ps1 is what stops a future addition wedging itself between.
  children.push(para([
    txt(capText(targetLicense.Disclaimer || ''), { italics: true })
  ], { after: 160 }));
}

// ── COMPLIANCE (conditional) ────────────────────────────────────────────────
if (complianceLane.length > 0) {
  children.push(pageBreak());
  children.push(heading('Compliance Remediation'));
  children.push(para(reviewed ? 'Ask the policy owners to confirm the required protection before considering any change in scope. Estimated coverage costs stay separate from savings.'
    : 'These packages address licensing gaps. Keep required protections in place and obtain security owner approval for any exception. Estimated compliance costs are separate from savings.'));

  children.push(dataTable(
    ['Action', reviewed ? 'Scope' : 'Users', reviewed ? 'Potential Annual Compliance Cost' : 'Compliance EUR/yr'],
    complianceLane.map(p => [
      packageDisplay(p)?.Title || p.Action,
      scope(p),
      fmtEur(p.ComplianceCostEUR)
    ]),
    [4750, 1660, 2950]
  ));

  children.push(emptyPara());
  children.push(...packageDetails(complianceLane));
}

// ── UNPLANNED FINDINGS APPENDIX (conditional) ───────────────────────────────
if (unplanned.length > 0) {
  children.push(pageBreak());
  children.push(heading('Appendix -- Unplanned findings'));
  children.push(para('The assessment flagged the findings below with a savings or compliance value, but no remediation action is mapped for them yet. They are listed here so that no money figure can silently vanish from this proposal -- review them with EASI to decide whether a remediation package should be defined.'));

  children.push(dataTable(
    // Savings and compliance cost kept in separate columns -- merging them into
    // one figure would contradict the "these amounts are never mixed" statement
    // in the Compliance section above, and either lane can be zero on a given row.
    ['Tag', 'Users', 'Savings EUR/yr', 'Compliance EUR/yr'],
    unplanned.map(u => [
      u.Tag,
      num(u.Users),
      fmtEur(num(u.SavingsEUR)),
      fmtEur(num(u.ComplianceCostEUR))
    ]),
    [4000, 1000, 2180, 2180]
  ));
}

// ── PREREQUISITES & ASSUMPTIONS ─────────────────────────────────────────────
children.push(pageBreak());
children.push(heading(reviewed ? 'Approval and Next Steps' : 'Prerequisites & Assumptions'));

// Deduplicated union of all package prerequisites (savings phases + compliance lane).
const prereqSet = new Set();
for (const ph of phases) {
  for (const pkg of asArray(ph.Packages)) {
    for (const p of asArray(pkg.Prerequisites)) {
      const s = String(p ?? '').trim();
      if (s) prereqSet.add(s);
    }
  }
}
for (const pkg of complianceLane) {
  for (const p of asArray(pkg.Prerequisites)) {
    const s = String(p ?? '').trim();
    if (s) prereqSet.add(s);
  }
}

// Reviewed packages already carry their checks alongside the actions.
if (!reviewed && prereqSet.size > 0) {
  children.push(heading('Prerequisites', HeadingLevel.HEADING_2));
  for (const p of prereqSet) {
    children.push(bullet(capText(p)));
  }
  children.push(emptyPara());
}

children.push(heading('Standing assumptions', HeadingLevel.HEADING_2));
const assumptions = [
  'The figures reflect usage recorded at the audit date.',
  'Prices are in euros. Your licensing agreement may affect actual costs.',
  'Phase 2 actions require per-user confirmation before any change is executed.'
];
for (const a of assumptions) {
  children.push(bullet(a));
}

// ── METHODOLOGY FOOTNOTE ────────────────────────────────────────────────────
children.push(emptyPara());
children.push(heading('Methodology note', HeadingLevel.HEADING_2));
children.push(para([
  txt(reviewed ? 'The estimates reflect usage at the audit date. Recheck current needs before approving a package. EASI will scope the work and quote its fees separately.'
    : 'Recoverable-spend and compliance figures in this proposal derive from the License Optimization Assessment at the audit point in time; usage patterns may have changed since. Every work package is presented for review and prioritization -- the appropriate decision for each user remains with your organization. Remediation effort and pricing are scoped separately.', { italics: true })
]));

// ── PROPOSED NEXT STEP (closing page) ───────────────────────────────────────
children.push(heading('Proposed next step'));
children.push(para([
  txt(reviewed ? 'Choose the packages to review and name an owner for each. Start with the Phase 1 checks where applicable. Confirm each Phase 2 change with the affected user or owner. Schedule Phase 3 work with the teams responsible.'
    : 'We propose a phased remediation engagement, starting with the Phase 1 actions -- these require no end-user interaction. Phase 2 follows once the verification round with the affected users has been completed, and the Phase 3 changes can be planned alongside your broader roadmap.')
], { after: 200 }));
children.push(para([
  txt('EASI will provide a quotation for the selected phases, scoped and discussed with you separately. The final commercial proposal will reflect the agreed scope and your contractual pricing.')
], { after: 200 }));
children.push(para([
  txt('For per-user detail, see the interactive remediation dashboard, which provides drill-down for every work package.', { italics: true })
]));

// ── CREATE DOCUMENT (template chrome: artwork, page/date footer, styles) ─────
const doc = brand.createDocument({
  children,
  assets: brand.resolveAssets({ assetsDir: cli.assetsDir, overrides: cli.overrides }),
  // The proposal's own date (the day it was produced) -- the assessment's footer carries
  // the report date; each document is dated as itself.
  footerDate: capText(d.generatedOn || d.reportDate || ''),
  title: 'M365 License Remediation Proposal',
  subject: d.customerName ? 'Prepared for ' + capText(d.customerName) : undefined,
  author: identity ? identity.name : undefined
});

// ── WRITE OUTPUT ────────────────────────────────────────────────────────────
Packer.toBuffer(doc).then(buffer => {
  fs.writeFileSync(outputPath, buffer);
  console.log(`Remediation proposal written to: ${outputPath}`);
}).catch(err => {
  console.error('Error generating remediation proposal:', err);
  process.exit(1);
});
