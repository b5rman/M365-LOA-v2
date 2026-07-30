#!/usr/bin/env node
// remediation-doc.js — Produces the branded EASI remediation proposal document
// from the M365-RemediationDoc.ps1 JSON payload (RemediationEngine plan).
// Usage: node remediation-doc.js <payload.json> <output.docx> [--cover <cover.jpg>]
//
// This document presents findings, savings, risk, prerequisites, verification
// questions and renewal deadlines only. It intentionally carries NO effort hours,
// payback bands, hourly rate, or engagement price -- the effort/pricing/timeline
// conversation is handled separately as a fixed-price quotation. The engine still
// computes effort/payback (they ride in the payload) but they are never rendered.

const fs = require('fs');
const path = require('path');
const {
  Document, Packer, Paragraph, TextRun, Table, TableRow, TableCell,
  ImageRun, Header, Footer, AlignmentType, HeadingLevel,
  BorderStyle, WidthType, ShadingType, PageBreak, PageNumber
} = require('docx');

// ── EASI Brand Constants ────────────────────────────────────────────────────
const PURPLE = '412888';
const DARK   = '120C3A';
const LIGHT_BG = 'F3F0FA';  // light purple tint for table headers
const ACCENT_BG = 'E8E0F5'; // slightly stronger purple tint for callouts
const FONT  = 'Axiforma';
const GREY  = '6A6A8E';

// ── CLI Args ────────────────────────────────────────────────────────────────
const args = process.argv.slice(2);
const inputPath  = args[0];
const outputPath = args[1];

let coverPath  = path.join(__dirname, 'assets', 'easi-cover.jpg');
let headerPath = path.join(__dirname, 'assets', 'easi-header.jpg');

for (let i = 2; i < args.length; i++) {
  if (args[i] === '--cover' && args[i+1]) coverPath = args[++i];
}

if (!inputPath || !outputPath) {
  console.error('Usage: node remediation-doc.js <payload.json> <output.docx> [--cover <img>]');
  process.exit(1);
}

let data;
try {
  data = JSON.parse(fs.readFileSync(inputPath, 'utf8'));
} catch (err) {
  console.error(`Failed to read or parse input file "${inputPath}": ${err.message}`);
  process.exit(1);
}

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
  }
}

if (shapeErrors.length > 0) {
  console.error(`Malformed remediation payload "${inputPath}" -- refusing to generate a document from an invalid shape:`);
  for (const e of shapeErrors) console.error(`  - ${e}`);
  process.exit(1);
}

// ── Helper Functions ────────────────────────────────────────────────────────
const txt = (text, opts = {}) => new TextRun({
  text, font: FONT, color: opts.color || DARK, size: opts.size || 20,
  bold: opts.bold || false, italics: opts.italics || false,
  ...opts
});

const heading = (text, level = HeadingLevel.HEADING_1) => new Paragraph({
  heading: level,
  spacing: { before: level === HeadingLevel.HEADING_1 ? 360 : 240, after: 120 },
  children: [txt(text, { bold: true, color: PURPLE, size: level === HeadingLevel.HEADING_1 ? 28 : 24 })]
});

const para = (text, opts = {}) => new Paragraph({
  spacing: { after: opts.after || 120 },
  alignment: opts.align || AlignmentType.LEFT,
  children: Array.isArray(text) ? text : [txt(text, opts)]
});

const emptyPara = () => new Paragraph({ children: [] });

const border = { style: BorderStyle.SINGLE, size: 1, color: 'CCCCCC' };
const borders = { top: border, bottom: border, left: border, right: border };
const noBorders = {
  top: { style: BorderStyle.NONE, size: 0 },
  bottom: { style: BorderStyle.NONE, size: 0 },
  left: { style: BorderStyle.NONE, size: 0 },
  right: { style: BorderStyle.NONE, size: 0 }
};

const cell = (text, opts = {}) => new TableCell({
  borders: opts.noBorder ? noBorders : borders,
  width: opts.width ? { size: opts.width, type: WidthType.DXA } : undefined,
  shading: opts.shading ? { fill: opts.shading, type: ShadingType.CLEAR } : undefined,
  margins: { top: 60, bottom: 60, left: 100, right: 100 },
  children: [para(text, { bold: opts.bold, size: opts.size || 20, color: opts.color })]
});

const headerCell = (text, width) => cell(text, {
  bold: true, shading: LIGHT_BG, color: PURPLE, width, size: 18
});

// Defensive cap on cell text length: a pathological field in the input JSON
// (corrupted export, runaway action text) must not bloat the docx or hang layout.
const MAX_CELL_TEXT = 2000;
function capText(v) {
  const s = String(v ?? '');
  return s.length > MAX_CELL_TEXT ? s.slice(0, MAX_CELL_TEXT) + '…' : s;
}

// Derive the docx ImageRun `type` from the actual file extension instead of
// assuming jpg -- a .png cover/header (allowed by the PowerShell LogoPath
// allowlist in M365-RemediationDoc.ps1) would otherwise have its PNG bytes
// declared as image/jpeg, which strict OOXML consumers can render broken.
function imageType(imagePath) {
  return path.extname(imagePath).toLowerCase() === '.png' ? 'png' : 'jpg';
}

// Build a table with headers and data rows
function dataTable(headers, rows, widths) {
  const totalWidth = widths.reduce((a, b) => a + b, 0);
  return new Table({
    width: { size: totalWidth, type: WidthType.DXA },
    columnWidths: widths,
    rows: [
      new TableRow({
        children: headers.map((h, i) => headerCell(h, widths[i]))
      }),
      ...rows.map(row => new TableRow({
        children: row.map((val, i) => cell(capText(val), { width: widths[i], size: 18 }))
      }))
    ]
  });
}

// PowerShell's ConvertTo-Json collapses single-element arrays to scalars --
// every iterated payload field must pass through this guard.
function asArray(v) {
  if (v == null) return [];
  return Array.isArray(v) ? v : [v];
}

// Numbers must never render as NaN -- coerce defensively.
function num(v) {
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
}

const fmtEur   = v => '€' + Math.round(num(v)).toLocaleString('de-DE');
// NOTE: effort hours and payback bands are intentionally NOT rendered. The engine
// still computes EffortHours/Band (carried in the payload, reversible), but the
// proposal presents only findings, savings, risk, prerequisites and renewal
// deadlines -- the effort/pricing/timeline conversation is handled separately as
// a fixed-price quotation. Do not reintroduce hour or payback figures here.

// ── Parse payload ───────────────────────────────────────────────────────────
const d = data;
const plan = d.plan || {};
const totals = plan.Totals || {};
const phases = asArray(plan.Phases);
const complianceLane = asArray(plan.ComplianceLane);
const unplanned = asArray(plan.Unplanned);
const targetLicense = plan.TargetLicense || {};

// Dashboard's exact phase titles -- KEEP IN SYNC with M365-RemediationPlan.ps1
const PHASE_TITLES = {
  1: 'Phase 1',
  2: 'Phase 2',
  3: 'Phase 3'
};

// ── Build Document Sections ─────────────────────────────────────────────────
const children = [];

// ── COVER PAGE ──────────────────────────────────────────────────────────────
if (fs.existsSync(coverPath)) {
  children.push(new Paragraph({
    alignment: AlignmentType.CENTER,
    spacing: { after: 400 },
    children: [new ImageRun({
      type: imageType(coverPath), data: fs.readFileSync(coverPath),
      transformation: { width: 500, height: 200 },
      altText: { title: 'EASI', description: 'EASI logo banner', name: 'cover' }
    })]
  }));
}

children.push(emptyPara(), emptyPara(), emptyPara());

children.push(para([
  txt('Microsoft 365', { bold: true, color: PURPLE, size: 48 })
], { align: AlignmentType.CENTER }));

children.push(para([
  txt('M365 License Remediation Proposal', { bold: true, color: PURPLE, size: 40 })
], { align: AlignmentType.CENTER }));

children.push(emptyPara());

children.push(para([
  txt('Companion to the License Optimization Assessment of ' + capText(d.reportDate || ''), { color: GREY, size: 22 })
], { align: AlignmentType.CENTER }));

children.push(emptyPara(), emptyPara());

if (d.customerName) {
  children.push(para([
    txt('Prepared for: ', { color: GREY, size: 24 }),
    txt(capText(d.customerName), { bold: true, color: DARK, size: 28 })
  ], { align: AlignmentType.CENTER }));
}

children.push(para([
  txt('Generated: ' + capText(d.generatedOn || ''), { color: GREY, size: 22 })
], { align: AlignmentType.CENTER }));

children.push(emptyPara());

children.push(para([
  txt('Confidential', { color: GREY, size: 18, italics: true })
], { align: AlignmentType.CENTER }));

children.push(new Paragraph({ children: [new PageBreak()] }));

// ── EXECUTIVE SUMMARY ───────────────────────────────────────────────────────
children.push(heading('Executive Summary'));

const totSavings = num(totals.SavingsEUR);
const totUsers   = num(totals.UserCount);
const totComp    = num(totals.ComplianceCostEUR);

const summaryRuns = [
  txt('The License Optimization Assessment of ' + capText(d.reportDate || '') +
      ' identified an estimated ', { color: DARK, size: 22 }),
  txt(fmtEur(totSavings) + '/yr', { bold: true, color: PURPLE, size: 22 }),
  txt(' in recoverable license spend across ', { color: DARK, size: 22 }),
  txt(String(totUsers) + ' users', { bold: true, color: DARK, size: 22 }),
  txt('. The work is grouped into the phased packages below, sequenced from no-interaction reclaims through per-user verified right-sizing to structural changes.', { color: DARK, size: 22 })
];

children.push(para(summaryRuns, { after: 200 }));

if (totComp > 0) {
  children.push(para([
    txt('Separately, an estimated ', { color: GREY, size: 20 }),
    txt(fmtEur(totComp) + '/yr', { bold: true, color: 'D94070', size: 20 }),
    txt(' in compliance cost may be required to close identified licensing gaps -- this is a cost to de-risk, not a saving, and is kept out of the recoverable-spend figures above.', { color: GREY, size: 20 })
  ], { after: 200 }));
}

// Per-phase summary table
children.push(dataTable(
  ['Phase', 'Packages', 'Users', 'Recoverable EUR/yr'],
  phases.map(ph => {
    const pkgs = asArray(ph.Packages);
    // Sum of ALREADY-ROUNDED per-row euro figures, not round(sum(raw)) -- so the
    // subtotal cell always equals what a reader gets by adding up the visible rows
    // in the per-phase detail table below (whole-euro display, per docx convention).
    const phSav = pkgs.reduce((a, p) => a + Math.round(num(p.SavingsEUR)), 0);
    // Pool package rows are unassigned SKUs, not people -- exclude from "Users".
    const phUsr = pkgs.reduce((a, p) => a + (asArray(p.Tags).includes('UNASSIGNED_POOL') ? 0 : num(p.UserCount)), 0);
    return [PHASE_TITLES[num(ph.Number)] || ('Phase ' + ph.Number), pkgs.length, phUsr, fmtEur(phSav)];
  }),
  [4400, 1200, 1100, 2660]
));

children.push(emptyPara());
children.push(para([
  txt('All actions in this proposal are advisory: each work package presents options based on observed usage, and the appropriate decision for each user remains with your organization. Phase 2 packages require per-user verification -- no change is executed before confirmation.', { color: GREY, size: 18, italics: true })
]));

// ── PHASE SECTIONS ──────────────────────────────────────────────────────────
// Compact per-package detail list rendered under each phase/lane table.
function packageDetails(pkgs) {
  const out = [];
  for (const pkg of pkgs) {
    const runs = [txt(capText(pkg.Action), { bold: true, color: DARK, size: 20 })];
    out.push(para(runs, { after: 40 }));
    if (pkg.Steps && String(pkg.Steps).trim() !== '') {
      out.push(para([txt(capText(pkg.Steps), { color: GREY, size: 18 })], { after: 40 }));
    }
    const prereqs = asArray(pkg.Prerequisites).filter(p => p != null && String(p).trim() !== '');
    if (prereqs.length > 0) {
      out.push(para([
        txt('Prerequisites: ', { bold: true, color: GREY, size: 18 }),
        txt(capText(prereqs.join('; ')), { color: GREY, size: 18 })
      ], { after: 40 }));
    }
    if (pkg.VerificationQuestion && String(pkg.VerificationQuestion).trim() !== '') {
      out.push(para([
        txt('Verification per user: ', { bold: true, color: GREY, size: 18 }),
        txt(capText(pkg.VerificationQuestion), { color: GREY, size: 18 })
      ], { after: 40 }));
    }
    out.push(emptyPara());
  }
  return out;
}

for (const ph of phases) {
  const phNum = num(ph.Number);
  const pkgs = asArray(ph.Packages);

  children.push(new Paragraph({ children: [new PageBreak()] }));
  children.push(heading(PHASE_TITLES[phNum] || ('Phase ' + phNum)));

  if (pkgs.length === 0) {
    children.push(para('Nothing found -- this area is already optimized.', { color: GREY, size: 20 }));
    continue;
  }

  // Sum of ALREADY-ROUNDED per-row euro figures so this subtotal matches the sum
  // of the whole-euro figures shown in the table below it.
  const phSav = pkgs.reduce((a, p) => a + Math.round(num(p.SavingsEUR)), 0);
  const phUsr = pkgs.reduce((a, p) => a + (asArray(p.Tags).includes('UNASSIGNED_POOL') ? 0 : num(p.UserCount)), 0);
  children.push(para([
    txt('Phase subtotal: ', { bold: true, size: 20 }),
    txt(fmtEur(phSav) + '/yr recoverable', { bold: true, color: PURPLE, size: 20 }),
    txt(' -- ' + phUsr + ' user(s) in scope', { color: GREY, size: 20 })
  ], { after: 200 }));

  children.push(dataTable(
    ['Action', 'Users', 'Recoverable EUR/yr', 'Deadline'],
    pkgs.map(p => [
      p.Action,
      num(p.UserCount),
      fmtEur(p.SavingsEUR),
      p.DeadlineDate ? String(p.DeadlineDate) : '--'
    ]),
    [4200, 900, 2400, 1860]
  ));

  children.push(emptyPara());
  children.push(...packageDetails(pkgs));
}

// Internal-vocabulary mapper for the Teams position. KEEP IN SYNC with the shipped
// dashboard's rsTeamsProse (M365-RemediationPlan.ps1 :1266) -- the model speaks its own
// tokens ('WithTeams', 'NoTeams') and none of that is customer prose. TOTAL by contract:
// an unrecognised value returns an EMPTY string so the cell is simply blank, NEVER the
// token itself. A future model value therefore degrades to an omitted qualifier instead
// of leaking an internal name onto a customer document.
function tlTeamsProse(t) {
  if (t === 'NoTeams') { return 'without Teams'; }
  if (t === 'WithTeams') { return 'with Teams'; }
  return '';
}

// -- LICENSE RIGHT-SIZING (conditional) --------------------------------------
// The plain-dash rule above is DELIBERATE, not an oversight: this section's separator
// stays ASCII because matching the file's box-drawing separators would put non-ASCII
// characters into a section whose strings are ASCII-guarded by test (Global Constraint 3).
// Base-license-only view: current base-suite cost vs a usage-based target base,
// as a cohort/mix rollup (never per-user). The per-user drill-down lives in the
// interactive dashboard; the docx payload has TargetLicense.Users stripped, so
// this section renders aggregate figures only -- no Name/UPN/Dept reaches it.
if (num(targetLicense.AssessedCount) > 0) {
  children.push(new Paragraph({ children: [new PageBreak()] }));
  children.push(heading('License Right-Sizing'));

  const tlX          = num(targetLicense.CurrentBaseAnnualEUR);
  const tlY          = num(targetLicense.TargetBaseAnnualEUR);
  const tlOpp        = num(targetLicense.OpportunityAnnualEUR);
  const tlC          = num(targetLicense.CommittedAnnualEUR);
  const tlA          = num(targetLicense.AdditionalAnnualEUR);
  const tlAssessed   = num(targetLicense.AssessedCount);
  const tlCorrect    = num(targetLicense.CorrectlySizedCount);
  const tlDepHeld    = num(targetLicense.DependencyHeldCount);
  const tlBlocked    = num(targetLicense.BlockedCount);
  // A QUALIFIER on tlBlocked, not a sixth state -- see the Blocked paragraph below.
  const tlOnPrem     = num(targetLicense.BlockedOnPremMailboxCount);
  const tlOffset     = num(targetLicense.OffsetByComplianceCount);
  const tlGuarded    = num(targetLicense.PriceGuardedCount);
  const tlExcluded   = num(targetLicense.ExcludedCount);
  const tlNotAssessd = num(targetLicense.NotAssessedCount);

  children.push(para([
    txt('This view compares the current cost of each assessed user\'s primary base license against a usage-based target base license -- base suites only, not the full license stack. Across ', { color: DARK, size: 22 }),
    txt(String(tlAssessed) + ' assessed users', { bold: true, color: DARK, size: 22 }),
    txt(', current base spend is ', { color: DARK, size: 22 }),
    txt(fmtEur(tlX) + '/yr', { bold: true, color: PURPLE, size: 22 }),
    txt(' and the target base spend is ', { color: DARK, size: 22 }),
    txt(fmtEur(tlY) + '/yr', { bold: true, color: PURPLE, size: 22 }),
    txt(' -- an opportunity of ', { color: DARK, size: 22 }),
    txt(fmtEur(tlOpp) + '/yr', { bold: true, color: PURPLE, size: 22 }),
    txt('.', { color: DARK, size: 22 })
  ], { after: 160 }));

  children.push(para([
    txt('Of that opportunity, ', { color: DARK, size: 20 }),
    txt(fmtEur(tlC) + '/yr', { bold: true, color: DARK, size: 20 }),
    txt(' is already captured by packages in this plan (Committed) and ', { color: DARK, size: 20 }),
    txt(fmtEur(tlA) + '/yr', { bold: true, color: DARK, size: 20 }),
    txt(' is additional usage-based right-sizing not yet packaged (Additional -- review before acting).', { color: DARK, size: 20 })
  ], { after: 160 }));

  // Section 3.4 locked disclaimer -- rendered straight from the payload
  // (single source of truth = TargetLicense.Disclaimer, PS $script:TargetLicenseDisclaimer).
  //
  // Placed HERE, immediately after the euro paragraphs it qualifies, for the reason the
  // dashboard records at M365-RemediationPlan.ps1 :1352-1355: the sentence forbidding
  // these figures from being added to the plan's Optimization Potential is worthless
  // several tables further down the page. Do not move it back to the end of the section
  // (a source-order pin in tests/RemediationDoc.Tests.ps1 holds it above the mix table).
  children.push(para([
    txt(capText(targetLicense.Disclaimer || ''), { color: GREY, size: 18, italics: true })
  ], { after: 160 }));

  // Ideal target mix -- cohort rollup grouped by Teams position / family / target SKU.
  // Deliberately NOT a per-user table. Read before the population lines below because
  // the mover total is summed from it.
  const tlMix = asArray(targetLicense.MixRows);
  // Candidates for a base change, summed from the rows' OWN MoverCount. NEVER
  // derived from UserCount: a rung holds both users moving onto it and users the
  // model validated as already sitting on it, so UserCount is not a candidate count.
  const tlMovers = tlMix.reduce((a, m) => a + num(m && m.MoverCount), 0);

  // Cohort accounting. Every assessed user sits in exactly ONE of FIVE states --
  // movers + CorrectlySized + DependencyHeld + Blocked + OffsetByCompliance ==
  // AssessedCount (pinned in tests/TargetLicense.Tests.ps1). Each non-zero state
  // gets its own line; a state with nobody in it is never named, which cannot break
  // the arithmetic because it contributes 0. PriceGuarded is NOT a sixth state --
  // it qualifies a subset of the movers whose target list price is unconfirmed.
  //
  // Omitting any of these states would leave most of the population unaccounted
  // for on the page: on the reference run the held cohort alone is the majority of
  // assessed users, so a section naming only the validated and price-guarded counts
  // reads as though everyone else had been moved.
  if (tlMovers > 0) {
    // The bridge sentence must describe BOTH columns and BOTH kinds of stayer. Naming
    // only the validated cohort let a reader attribute every non-mover rung occupant to
    // it, when on the reference run the HELD cohort is the clear majority of them -- and
    // a held rung must never read as one the model validated.
    children.push(para('Of ' + tlAssessed + ' assessed user(s), ' + tlMovers + ' are candidates for a base change. The table below groups every assessed user by target base: the Users column counts everyone whose target is that rung -- including users validated as correctly licensed there and users held at the base they hold today -- while the Candidates column counts only proposed moves.', { color: GREY, size: 18, after: 120 }));
  }
  if (tlCorrect > 0) {
    children.push(para(tlCorrect + ' assessed user(s) validated correctly licensed (target equals current base, ' + fmtEur(0) + ' base opportunity).', { color: GREY, size: 18, after: 120 }));
  }
  if (tlBlocked > 0) {
    // COUNT ONLY, NO CAUSES -- and worded so it can never be read as "correctly
    // licensed". The interactive dashboard breaks these down per cause because it
    // still has TargetLicense.Users; this payload does not (Task 28 strips it), so
    // the honest output here is the count plus the pointer to the evidence. Do NOT
    // add a cause list from a fixed vocabulary: that is precisely the defect the
    // dashboard's own comment records, where one named cause described 1 of 505 rows.
    // The table tie-back mirrors the dashboard (M365-RemediationPlan.ps1 :1556): without
    // it the count stands alone and the reader cannot tell WHICH rows are the held ones.
    // Direction is "below" here and NOT "above" as in the dashboard: the docx renders the
    // cohort lines BEFORE the mix table, the inverse of the HTML's order, so the sentence
    // ported verbatim pointed a reader at a table that is not there yet.
    // HYBRID, and the ONE thing this paragraph may say about WHY, because it arrives as an
    // aggregate int rather than a per-cause breakdown of a cohort this payload does not carry.
    // It matters most here: without it "held" invites the reader to expect a better re-run, and
    // where the mailbox is on-premises Microsoft 365's usage reports can never see it. Additive
    // context, deliberately not asserted as the cause of any individual hold.
    // KEEP IN SYNC with M365-RemediationPlan.ps1's renderRightsizing blocked line -- same
    // sentence, one unbroken literal on both sides so a grep can prove they still agree.
    let tlBlockedText = tlBlocked + ' assessed user(s) were held at the base they hold today rather than moved to a lower rung. They stay on their current license in the table below; the interactive dashboard\'s per-user view carries the evidence for each one.';
    if (tlOnPrem > 0) {
      tlBlockedText += ' ' + tlOnPrem + ' of these account(s) hold their mailbox on-premises, where Microsoft 365 usage reports cannot see email activity -- a re-run will not change that.';
    }
    children.push(para(tlBlockedText, { color: GREY, size: 18, after: 120 }));
  }
  if (tlDepHeld > 0) {
    // The one held state whose cause IS the state, so it may be stated. Advisory,
    // and pointed at the ADD-ON rather than the base -- the opposite of what a
    // "validated" reading of the same stay would suggest.
    children.push(para(tlDepHeld + ' assessed user(s) are held by a licensing dependency -- their measured usage would support a lower base, but a Teams-dependent add-on they hold requires the Teams entitlement the current base supplies. Review whether the add-on is still needed before revisiting the base; the interactive dashboard\'s per-user view carries the evidence.', { color: GREY, size: 18, after: 120 }));
  }
  if (tlOffset > 0) {
    children.push(para(tlOffset + ' assessed user(s) have a lower rung identified, but the change is not cost-effective once the compliance add-ons they would have to retain are priced in -- review whether the lower base plus those add-ons is worth pursuing.', { color: GREY, size: 18, after: 120 }));
  }
  if (tlGuarded > 0) {
    children.push(para(tlGuarded + ' user(s) have an identified tier move whose target price could not be confirmed. Their rung is marked price unconfirmed and shows the retained current base cost, so no unpriced move is booked as an opportunity.', { color: GREY, size: 18, after: 120 }));
  }

  // Cohorts that never entered the figures above -- counts only, never money. The
  // excluded bucket is policy-driven and some of its accounts hold no license at
  // all, so a euro column beside it would read as a second pot of recoverable spend.
  const tlOutside = [];
  if (tlExcluded > 0)   { tlOutside.push(tlExcluded + ' account(s) excluded by policy'); }
  if (tlNotAssessd > 0) { tlOutside.push(tlNotAssessd + ' not assessed'); }
  if (tlOutside.length > 0) {
    children.push(para('Outside the assessed population: ' + tlOutside.join(', ') + '. These accounts contribute to none of the figures above and are not an estimate of recoverable spend.', { color: GREY, size: 18, after: 160 }));
  }

  // Columns mirror the SHIPPED dashboard mix table (M365-RemediationPlan.ps1 :1465),
  // labels included:
  //  - Users      = everyone whose target is this rung, movers and stayers alike, so the
  //                 table answers "where would the estate sit" rather than "who moves".
  //  - Candidates = the row's OWN MoverCount, the only honest per-rung candidate count.
  //  - Teams      = prose via tlTeamsProse, never the raw 'WithTeams'/'NoTeams' token.
  // The ladder-tier column is deliberately ABSENT: 'BusinessStandard'/'ExoOnly' are
  // internal rung codes, and the friendly license name in column one plus Family already
  // carry that meaning for a reader.
  //
  // The first column is headed "Base license", NOT "Target base", and the euro column is
  // the rung's "Base cost", and a rung nobody is moving onto carries "(held at current)".
  // All three exist for one reason (M365-RemediationPlan.ps1 :1457-1464): a held row is
  // IDENTICAL in shape to a validated one (target == current, Candidates 0), and the held
  // cases are exactly where that matters most -- a hold, an active archive or a mailbox
  // floor stopped a downgrade the usage WOULD have supported. Under a "Target base"
  // heading that row reads as a model-endorsed target, i.e. as an endorsement of precisely
  // the license the model was not allowed to move. The qualifier says only that the user
  // stays put; the cohort lines above say why. Same honesty family as the bridge sentence.
  let anyUnconfirmed = false;
  if (tlMix.length > 0) {
    children.push(dataTable(
      ['Base license', 'Teams', 'Family', 'Users', 'Candidates', 'Base cost EUR/yr'],
      tlMix.map(m => {
        if (m && m.PriceUnconfirmed) anyUnconfirmed = true;
        let friendly = m.TargetSkuFriendly || m.TargetSku || '';
        // Per-row markers in the SHIPPED HTML's order (M365-RemediationPlan.ps1 :1467-1470):
        // price-unconfirmed first, then held-at-current. The price marker states what the euro
        // cell on THAT row actually is -- the user's RETAINED CURRENT base cost, never a price
        // for the unpriced target -- so the row cannot be misread as a priced target move even
        // if the explanatory line under the table goes unread. A bare footnote symbol on the
        // euro cell did NOT carry that: it flagged the figure as provisional while leaving a
        // reader to assume it was the target's price.
        if (m && m.PriceUnconfirmed) { friendly += ' (price unconfirmed -- shows the retained current base cost)'; }
        if (num(m.MoverCount) === 0) { friendly += ' (held at current)'; }
        const eur = fmtEur(num(m.TargetAnnualEUR));
        return [friendly, tlTeamsProse(m.TeamsPosition), m.Family || '', num(m.UserCount), num(m.MoverCount), eur];
      }),
      [3260, 1200, 1300, 900, 1100, 1500]
    ));
    if (anyUnconfirmed) {
      // Plain explanatory line, NOT a footnote: the marking now lives on the row itself,
      // so there is no footnote symbol anywhere for a leading '*' to resolve to.
      children.push(para('Price unconfirmed -- the target tier was identified from usage but its list price could not be confirmed this run, so the figure shown is the retained current base cost and no unpriced move is booked as an opportunity.', { color: GREY, size: 16, after: 120 }));
    }
    children.push(emptyPara());
  }

  // D2 consolidation note + mixed-tenant per-family summary (each '' when N/A). Order
  // follows the shipped dashboard (M365-RemediationPlan.ps1 :1484-1485): consolidation
  // first, family second.
  const tlConsolidation = String(targetLicense.ConsolidationLine || '').trim();
  if (tlConsolidation !== '') {
    children.push(para(capText(tlConsolidation), { color: GREY, size: 18, after: 120 }));
  }
  const tlFamily = String(targetLicense.FamilyLine || '').trim();
  if (tlFamily !== '') {
    children.push(para(capText(tlFamily), { color: GREY, size: 18, after: 120 }));
  }
}

// ── COMPLIANCE (conditional) ────────────────────────────────────────────────
if (complianceLane.length > 0) {
  children.push(new Paragraph({ children: [new PageBreak()] }));
  children.push(heading('Compliance'));
  children.push(para('The packages below address licensing compliance gaps identified in the assessment. They carry an estimated annual cost rather than a saving -- de-risk, not savings; alternatively, affected users or mailboxes can be excluded from the relevant policies to avoid this cost. These amounts are never mixed into the recoverable-spend totals.', { color: GREY, size: 18 }));

  children.push(dataTable(
    ['Action', 'Users', 'Compliance EUR/yr'],
    complianceLane.map(p => [
      p.Action,
      num(p.UserCount),
      fmtEur(p.ComplianceCostEUR)
    ]),
    [5600, 1200, 2560]
  ));

  children.push(emptyPara());
  children.push(...packageDetails(complianceLane));
}

// ── UNPLANNED FINDINGS APPENDIX (conditional) ───────────────────────────────
if (unplanned.length > 0) {
  children.push(new Paragraph({ children: [new PageBreak()] }));
  children.push(heading('Appendix -- Unplanned findings'));
  children.push(para('The assessment flagged the findings below with a savings or compliance value, but no remediation action is mapped for them yet. They are listed here so that no money figure can silently vanish from this proposal -- review them with EASI to decide whether a remediation package should be defined.', { color: GREY, size: 18 }));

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
children.push(new Paragraph({ children: [new PageBreak()] }));
children.push(heading('Prerequisites & Assumptions'));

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

if (prereqSet.size > 0) {
  children.push(heading('Prerequisites', HeadingLevel.HEADING_2));
  for (const p of prereqSet) {
    children.push(para([
      txt('• ', { color: PURPLE, size: 20 }),
      txt(capText(p), { color: DARK, size: 20 })
    ], { after: 60 }));
  }
  children.push(emptyPara());
}

children.push(heading('Standing assumptions', HeadingLevel.HEADING_2));
const assumptions = [
  'Savings figures are taken from audit run ' + capText(d.runStamp || '') + ' and reflect usage at that point in time.',
  'All amounts are based on public list prices (EUR) unless stated otherwise; actual costs may differ under EA, CSP, or volume pricing agreements.',
  'Phase 2 actions require per-user confirmation before any change is executed.'
];
for (const a of assumptions) {
  children.push(para([
    txt('• ', { color: PURPLE, size: 20 }),
    txt(a, { color: DARK, size: 20 })
  ], { after: 60 }));
}

// ── METHODOLOGY FOOTNOTE ────────────────────────────────────────────────────
children.push(emptyPara());
children.push(heading('Methodology note', HeadingLevel.HEADING_2));
children.push(para([
  txt('Recoverable-spend and compliance figures in this proposal derive from the License Optimization Assessment at the audit point in time; usage patterns may have changed since. Every work package is presented for review and prioritization -- the appropriate decision for each user remains with your organization. Remediation effort and pricing are scoped separately.', { color: GREY, size: 18, italics: true })
]));

// ── PROPOSED NEXT STEP (closing page) ───────────────────────────────────────
children.push(new Paragraph({ children: [new PageBreak()] }));
children.push(heading('Proposed next step'));
children.push(para([
  txt('We propose a phased remediation engagement, starting with the Phase 1 actions -- these require no end-user interaction. Phase 2 follows once the verification round with the affected users has been completed, and the Phase 3 changes can be planned alongside your broader roadmap.', { color: DARK, size: 22 })
], { after: 200 }));
children.push(para([
  txt('EASI will provide a quotation for the selected phases, scoped and discussed with you separately. The final commercial proposal will reflect the agreed scope and your contractual pricing.', { color: DARK, size: 22 })
], { after: 200 }));
children.push(para([
  txt('For per-user detail, see the interactive remediation dashboard, which provides drill-down for every work package.', { color: GREY, size: 20, italics: true })
]));

// ── HEADER / FOOTER ─────────────────────────────────────────────────────────
const headerChildren = [];
if (fs.existsSync(headerPath)) {
  headerChildren.push(new Paragraph({
    alignment: AlignmentType.LEFT,
    children: [new ImageRun({
      type: imageType(headerPath), data: fs.readFileSync(headerPath),
      transformation: { width: 100, height: 12 },
      altText: { title: 'EASI', description: 'EASI header logo', name: 'header-logo' }
    })]
  }));
}

const footerContent = new Footer({
  children: [new Paragraph({
    alignment: AlignmentType.CENTER,
    children: [
      txt('Confidential', { color: GREY, size: 14, italics: true }),
      txt('  |  ', { color: GREY, size: 14 }),
      txt('Prepared by EASI', { color: GREY, size: 14 }),
      txt('  |  Page ', { color: GREY, size: 14 }),
      new TextRun({ children: [PageNumber.CURRENT], font: FONT, color: GREY, size: 14 })
    ]
  })]
});

// ── CREATE DOCUMENT ─────────────────────────────────────────────────────────
const doc = new Document({
  styles: {
    default: {
      document: {
        run: { font: FONT, color: DARK, size: 20 }
      }
    },
    paragraphStyles: [
      {
        id: 'Heading1', name: 'Heading 1', basedOn: 'Normal', next: 'Normal', quickFormat: true,
        run: { size: 28, bold: true, font: FONT, color: PURPLE },
        paragraph: { spacing: { before: 360, after: 120 }, outlineLevel: 0 }
      },
      {
        id: 'Heading2', name: 'Heading 2', basedOn: 'Normal', next: 'Normal', quickFormat: true,
        run: { size: 24, bold: true, font: FONT, color: PURPLE },
        paragraph: { spacing: { before: 240, after: 120 }, outlineLevel: 1 }
      }
    ]
  },
  sections: [{
    properties: {
      page: {
        size: { width: 11906, height: 16838 }, // A4
        margin: { top: 1440, right: 1260, bottom: 1440, left: 1260 }
      }
    },
    headers: {
      default: new Header({ children: headerChildren.length > 0 ? headerChildren : [new Paragraph({ children: [] })] })
    },
    footers: { default: footerContent },
    children
  }]
});

// ── WRITE OUTPUT ────────────────────────────────────────────────────────────
Packer.toBuffer(doc).then(buffer => {
  fs.writeFileSync(outputPath, buffer);
  console.log(`Remediation proposal written to: ${outputPath}`);
}).catch(err => {
  console.error('Error generating remediation proposal:', err);
  process.exit(1);
});
