#!/usr/bin/env node
// remediation-doc.js — Produces the branded EASI remediation proposal document
// from the M365-RemediationDoc.ps1 JSON payload (RemediationEngine plan).
// Usage: node remediation-doc.js <payload.json> <output.docx> [--cover <cover.jpg>]
//
// Option C wording throughout: effort is rendered as HOURS and payback BANDS only --
// never an hourly rate, effort euro figure, or engagement price.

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
const fmtHours = v => num(v).toLocaleString('de-DE') + ' h';

// Payback band label (option C): band words only, never the underlying euro math.
// '> 1 year' applies when there ARE savings but payback exceeds a year;
// zero-savings packages show '--'.
function bandLabel(band, savingsEUR) {
  if (num(savingsEUR) <= 0) return '--';
  switch (String(band || '').toLowerCase()) {
    case 'green': return '< 1 month';
    case 'gold':  return '< 1 quarter';
    case 'grey':  return '< 1 year';
    default:      return '> 1 year';
  }
}

// ── Parse payload ───────────────────────────────────────────────────────────
const d = data;
const plan = d.plan || {};
const totals = plan.Totals || {};
const phases = asArray(plan.Phases);
const complianceLane = asArray(plan.ComplianceLane);
const unplanned = asArray(plan.Unplanned);

// Dashboard's exact phase titles -- KEEP IN SYNC with M365-RemediationPlan.ps1
const PHASE_TITLES = {
  1: 'Phase 1 -- Quick wins (no user interaction)',
  2: 'Phase 2 -- Verification-gated',
  3: 'Phase 3 -- Structural projects'
};

// ── Build Document Sections ─────────────────────────────────────────────────
const children = [];

// ── COVER PAGE ──────────────────────────────────────────────────────────────
if (fs.existsSync(coverPath)) {
  children.push(new Paragraph({
    alignment: AlignmentType.CENTER,
    spacing: { after: 400 },
    children: [new ImageRun({
      type: 'jpg', data: fs.readFileSync(coverPath),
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
const totEffort  = num(totals.EffortHours);
const totUsers   = num(totals.UserCount);
const totComp    = num(totals.ComplianceCostEUR);

const summaryRuns = [
  txt('The License Optimization Assessment of ' + capText(d.reportDate || '') +
      ' identified an estimated ', { color: DARK, size: 22 }),
  txt(fmtEur(totSavings) + '/yr', { bold: true, color: PURPLE, size: 22 }),
  txt(' in recoverable license spend across ', { color: DARK, size: 22 }),
  txt(String(totUsers) + ' users', { bold: true, color: DARK, size: 22 }),
  txt(', with a total estimated remediation effort of ', { color: DARK, size: 22 }),
  txt(fmtHours(totEffort), { bold: true, color: DARK, size: 22 }),
  txt('.', { color: DARK, size: 22 })
];

// Option-C payback story keyed off the overall band -- band words only, never a rate.
const totBand = String(totals.Band || '').toLowerCase();
const paybackWindow =
  totBand === 'green' ? 'within the first month after execution' :
  totBand === 'gold'  ? 'within the first quarter after execution' :
  totBand === 'grey'  ? 'within the first year after execution' : null;
if (paybackWindow && totSavings > 0) {
  summaryRuns.push(txt(' Based on these figures, the recovered annual spend exceeds the remediation effort cost ' +
    paybackWindow + '.', { color: DARK, size: 22 }));
}

children.push(para(summaryRuns, { after: 200 }));

if (totComp > 0) {
  children.push(para([
    txt('Separately, an estimated ', { color: GREY, size: 20 }),
    txt(fmtEur(totComp) + '/yr', { bold: true, color: 'D94070', size: 20 }),
    txt(' in compliance investment may be required to close identified licensing gaps -- this is a cost to de-risk, not a saving, and is kept out of the recoverable-spend figures above.', { color: GREY, size: 20 })
  ], { after: 200 }));
}

// Per-phase summary table
children.push(dataTable(
  ['Phase', 'Packages', 'Users', 'Recoverable EUR/yr', 'Effort'],
  phases.map(ph => {
    const pkgs = asArray(ph.Packages);
    const phSav = pkgs.reduce((a, p) => a + num(p.SavingsEUR), 0);
    const phEff = pkgs.reduce((a, p) => a + num(p.EffortHours), 0);
    const phUsr = pkgs.reduce((a, p) => a + num(p.UserCount), 0);
    return [PHASE_TITLES[num(ph.Number)] || ('Phase ' + ph.Number), pkgs.length, phUsr, fmtEur(phSav), fmtHours(phEff)];
  }),
  [3700, 1100, 1000, 2100, 1460]
));

children.push(emptyPara());
children.push(para([
  txt('All actions in this proposal are advisory: each work package presents options based on observed usage, and the appropriate decision for each user remains with your organization. Phase 2 packages are verification-gated -- no change is executed before per-user confirmation.', { color: GREY, size: 18, italics: true })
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

  const phSav = pkgs.reduce((a, p) => a + num(p.SavingsEUR), 0);
  const phEff = pkgs.reduce((a, p) => a + num(p.EffortHours), 0);
  const phUsr = pkgs.reduce((a, p) => a + num(p.UserCount), 0);
  children.push(para([
    txt('Phase subtotal: ', { bold: true, size: 20 }),
    txt(fmtEur(phSav) + '/yr recoverable', { bold: true, color: PURPLE, size: 20 }),
    txt(' -- ' + fmtHours(phEff) + ' estimated effort -- ' + phUsr + ' user(s) in scope', { color: GREY, size: 20 })
  ], { after: 200 }));

  children.push(dataTable(
    ['Action', 'Users', 'Recoverable EUR/yr', 'Effort', 'Payback', 'Deadline'],
    pkgs.map(p => [
      p.Action,
      num(p.UserCount),
      fmtEur(p.SavingsEUR),
      fmtHours(p.EffortHours),
      bandLabel(p.Band, p.SavingsEUR),
      p.DeadlineDate ? String(p.DeadlineDate) : '--'
    ]),
    [3100, 800, 1800, 1000, 1400, 1260]
  ));

  children.push(emptyPara());
  children.push(...packageDetails(pkgs));
}

// ── COMPLIANCE INVESTMENT (conditional) ─────────────────────────────────────
if (complianceLane.length > 0) {
  children.push(new Paragraph({ children: [new PageBreak()] }));
  children.push(heading('Compliance investment -- de-risk, not savings'));
  children.push(para('The packages below address licensing compliance gaps identified in the assessment. They carry an estimated annual investment rather than a saving -- alternatively, affected users or mailboxes can be excluded from the relevant policies to avoid this cost. These amounts are never mixed into the recoverable-spend totals.', { color: GREY, size: 18 }));

  children.push(dataTable(
    ['Action', 'Users', 'Investment EUR/yr', 'Effort'],
    complianceLane.map(p => [
      p.Action,
      num(p.UserCount),
      fmtEur(p.ComplianceCostEUR),
      fmtHours(p.EffortHours)
    ]),
    [4600, 1000, 2000, 1760]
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
    ['Tag', 'Users', 'EUR/yr'],
    unplanned.map(u => [
      u.Tag,
      num(u.Users),
      fmtEur(num(u.SavingsEUR) + num(u.ComplianceCostEUR))
    ]),
    [5200, 1500, 2660]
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
  'Verification-gated actions (Phase 2) require per-user confirmation before any change is executed.'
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
  txt('Effort estimates in this proposal are scoping-grade planning figures, not fixed quotes. They are derived from the number of affected users per work package and standard handling times, and are intended to support phasing and prioritization decisions. The underlying data reflects the audit point in time; usage patterns may have changed since.', { color: GREY, size: 18, italics: true })
]));

// ── PROPOSED NEXT STEP (closing page) ───────────────────────────────────────
children.push(new Paragraph({ children: [new PageBreak()] }));
children.push(heading('Proposed next step'));
children.push(para([
  txt('[Account manager: adapt this section to the customer]', { bold: true, color: 'D94070', size: 20, italics: true })
], { after: 200 }));
children.push(para([
  txt('We propose a phased remediation engagement, starting with the Phase 1 quick wins -- these require no end-user interaction and recover spend fastest. Phase 2 follows once the verification round with the affected users has been completed, and Phase 3 structural projects can be planned alongside your broader roadmap.', { color: DARK, size: 22 })
], { after: 200 }));
children.push(para([
  txt('EASI will provide a formal quotation for the selected phases. The effort figures in this document support that scoping conversation; the final commercial proposal will reflect the agreed scope and your contractual pricing.', { color: DARK, size: 22 })
], { after: 200 }));
children.push(para([
  txt('We recommend reviewing this proposal alongside the interactive remediation dashboard, which provides per-user drill-down for every work package.', { color: GREY, size: 20, italics: true })
]));

// ── HEADER / FOOTER ─────────────────────────────────────────────────────────
const headerChildren = [];
if (fs.existsSync(headerPath)) {
  headerChildren.push(new Paragraph({
    alignment: AlignmentType.LEFT,
    children: [new ImageRun({
      type: 'jpg', data: fs.readFileSync(headerPath),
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
