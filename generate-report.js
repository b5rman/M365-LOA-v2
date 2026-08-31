#!/usr/bin/env node
// generate-report.js — Produces a branded EASI Word document from LOA summary data
// Usage: node generate-report.js <input.json> <output.docx> [--cover <cover.jpg>] [--header <header.jpg>]

const fs = require('fs');
const path = require('path');
const {
  Document, Packer, Paragraph, TextRun, Table, TableRow, TableCell,
  ImageRun, Header, Footer, AlignmentType, HeadingLevel,
  BorderStyle, WidthType, ShadingType, PageBreak, PageNumber,
  LevelFormat
} = require('docx');

// ── EASI Brand Constants ────────────────────────────────────────────────────
const PURPLE = '412888';
const DARK   = '120C3A';
const LIGHT_BG = 'F3F0FA';  // light purple tint for table headers
const ACCENT_BG = 'E8E0F5'; // slightly stronger purple tint for callouts
const FONT  = 'Axiforma';
const FONT_FALLBACK = 'Calibri';
const GREY  = '6A6A8E';

// ── CLI Args ────────────────────────────────────────────────────────────────
const args = process.argv.slice(2);
const inputPath  = args[0];
const outputPath = args[1];

let coverPath  = path.join(__dirname, 'assets', 'easi-cover.jpg');
let headerPath = path.join(__dirname, 'assets', 'easi-header.jpg');

for (let i = 2; i < args.length; i++) {
  if (args[i] === '--cover'  && args[i+1]) coverPath  = args[++i];
  if (args[i] === '--header' && args[i+1]) headerPath = args[++i];
}

if (!inputPath || !outputPath) {
  console.error('Usage: node generate-report.js <input.json> <output.docx>');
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
// (corrupted export, runaway rec text) must not bloat the docx or hang layout.
// 2000 chars comfortably exceeds any legitimate recommendation text.
const MAX_CELL_TEXT = 2000;
function capText(v) {
  const s = String(v ?? '');
  return s.length > MAX_CELL_TEXT ? s.slice(0, MAX_CELL_TEXT) + '…' : s;
}

// Derive the docx ImageRun `type` from the actual file extension instead of
// assuming jpg -- a .png cover/header (allowed by the PowerShell LogoPath
// allowlist in M365-AssessmentDoc.ps1) would otherwise have its PNG bytes
// declared as image/jpeg, which strict OOXML consumers can render broken.
function imageType(imagePath) {
  return path.extname(imagePath).toLowerCase() === '.png' ? 'png' : 'jpg';
}

// PowerShell's ConvertTo-Json collapses single-element arrays to scalars --
// every iterated payload field must pass through this guard.
function asArray(v) {
  if (v == null) return [];
  return Array.isArray(v) ? v : [v];
}

// kvTable() fields (accountFlags, activityFlags, compliance, cloudPc,
// copilot.items) are PowerShell arrays-of-2-element-[key,value]-tuples
// (`$result.X += @(, @($key, $val))`). ConvertTo-Json's single-element
// collapse applies one level up from what asArray() can see: an outer
// array holding exactly one tuple serializes to the flat tuple itself
// (["Admin Accounts","3"], not [["Admin Accounts","3"]]) -- asArray()
// is a no-op here because the collapsed value is already an Array, so
// it can't tell "one valid row" from "a collapsed one-row array of
// rows". Detect that shape (length-2, both elements non-array scalars)
// and re-wrap it as a single row before generic asArray() handling.
function asKvRows(v) {
  if (Array.isArray(v) && v.length === 2 && !Array.isArray(v[0]) && !Array.isArray(v[1])) {
    return [v];
  }
  return asArray(v);
}

// Build a simple two-column key-value table
function kvTable(items, labelWidth = 5500, valueWidth = 3860) {
  const totalWidth = labelWidth + valueWidth;
  return new Table({
    width: { size: totalWidth, type: WidthType.DXA },
    columnWidths: [labelWidth, valueWidth],
    rows: items.filter(([k, v]) => v != null && v !== '').map(([k, v]) => new TableRow({
      children: [
        cell(k, { width: labelWidth, bold: true, size: 18, shading: LIGHT_BG }),
        cell(capText(v), { width: valueWidth, size: 18 })
      ]
    }))
  });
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

// ── Parse sections from data ────────────────────────────────────────────────
const d = data;

// ── Build Document Sections ─────────────────────────────────────────────────
const children = [];

// ── COVER PAGE ──────────────────────────────────────────────────────────────
const coverChildren = [];

// Cover image
if (fs.existsSync(coverPath)) {
  coverChildren.push(new Paragraph({
    alignment: AlignmentType.CENTER,
    spacing: { after: 400 },
    children: [new ImageRun({
      type: imageType(coverPath), data: fs.readFileSync(coverPath),
      transformation: { width: 500, height: 200 },
      altText: { title: 'EASI', description: 'EASI logo banner', name: 'cover' }
    })]
  }));
}

coverChildren.push(emptyPara(), emptyPara(), emptyPara());

coverChildren.push(para([
  txt('Microsoft 365', { bold: true, color: PURPLE, size: 48 })
], { align: AlignmentType.CENTER }));

coverChildren.push(para([
  txt('M365 License Optimization Assessment', { bold: true, color: PURPLE, size: 40 })
], { align: AlignmentType.CENTER }));

coverChildren.push(emptyPara(), emptyPara());

if (d.customerName) {
  coverChildren.push(para([
    txt('Prepared for: ', { color: GREY, size: 24 }),
    txt(d.customerName, { bold: true, color: DARK, size: 28 })
  ], { align: AlignmentType.CENTER }));
}

coverChildren.push(para([
  txt(d.reportDate || '', { color: GREY, size: 22 })
], { align: AlignmentType.CENTER }));

coverChildren.push(emptyPara());

coverChildren.push(para([
  txt('Confidential', { color: GREY, size: 18, italics: true })
], { align: AlignmentType.CENTER }));

coverChildren.push(new Paragraph({ children: [new PageBreak()] }));

// ── INTRODUCTION ────────────────────────────────────────────────────────────
coverChildren.push(para([
  txt('About This Assessment', { bold: true, color: PURPLE, size: 28 })
]));
coverChildren.push(para([
  txt('This report presents the findings of a Microsoft 365 license optimization assessment conducted on your tenant. The assessment analyzed all licensed users, shared mailboxes, room and equipment accounts, and unlicensed accounts targeted by security policies.', {
    color: GREY, size: 22
  })
]));
coverChildren.push(para([
  txt('Data was collected from 13+ Microsoft Graph usage-report endpoints, Exchange Online, Entra ID, and Security & Compliance \u2014 covering the last 90 days of activity. Each user was evaluated against this tool\u2019s full set of optimization checks across three tiers:', {
    color: GREY, size: 22
  })
]));
coverChildren.push(para([
  txt('\u2022 Tier 1 \u2014 Quick Wins: ', { bold: true, color: PURPLE, size: 22 }),
  txt('Accounts where the full license cost may be reclaimable (disabled, dormant, inactive, or duplicate)', { color: GREY, size: 22 })
]));
coverChildren.push(para([
  txt('\u2022 Tier 2 \u2014 Right-Sizing: ', { bold: true, color: PURPLE, size: 22 }),
  txt('Active users whose usage pattern suggests a lighter license could meet their needs', { color: GREY, size: 22 })
]));
coverChildren.push(para([
  txt('\u2022 Tier 3 \u2014 Compliance & Review: ', { bold: true, color: PURPLE, size: 22 }),
  txt('Security policy compliance gaps, informational observations, or areas requiring additional investment', { color: GREY, size: 22 })
]));
coverChildren.push(para([
  txt('All findings are advisory. This report presents options, not decisions \u2014 the appropriate action for each user depends on your organization\u2019s specific requirements and policies.', {
    color: GREY, size: 22
  })
]));
coverChildren.push(para([
  txt('This document should be read alongside the interactive HTML dashboard (for drill-down analysis) and the Excel workbook (for per-user detail).', {
    color: GREY, size: 22, italics: true
  })
]));
coverChildren.push(emptyPara());

// ── DISCLAIMER ──────────────────────────────────────────────────────────────
coverChildren.push(para([
  txt('Disclaimer', { bold: true, color: PURPLE, size: 28 })
]));
coverChildren.push(para([
  txt('All cost figures in this report are indicative estimates based on vendor list prices (EUR). Actual costs may differ due to EA, CSP, or volume pricing agreements. Copilot usage and Cloud PC analytics rely on Microsoft Graph beta APIs; these sections may show limited results until the APIs become generally available. All assessments are advisory and should be validated with stakeholders before any changes are made. Usage data is based on the last 90 days and may not reflect seasonal patterns.', {
    color: GREY, size: 22, italics: true
  })
]));
coverChildren.push(emptyPara());
coverChildren.push(para([
  txt('About the figures in this report', { bold: true, color: GREY, size: 22 })
]));
coverChildren.push(para([
  txt('This report and the interactive HTML dashboard attribute each user\'s findings to one primary category. Category rows show that attribution; tier subtotals are computed from the per-user savings partition, so rows marked \'—\' or \'(advisory)\' are excluded and displayed rows need not sum to the subtotal. The Excel workbook carries the full per-user detail, where a user may appear under multiple findings.', {
    color: GREY, size: 22, italics: true
  })
]));

coverChildren.push(new Paragraph({ children: [new PageBreak()] }));

// ── EXECUTIVE FINANCIAL SUMMARY ─────────────────────────────────────────────
coverChildren.push(heading('Executive Financial Summary'));

// Big numbers callout
if (d.totalAnnualSpend || d.optimizationPotential) {
  coverChildren.push(new Table({
    width: { size: 9360, type: WidthType.DXA },
    columnWidths: [4680, 4680],
    rows: [new TableRow({
      children: [
        new TableCell({
          borders: noBorders,
          width: { size: 4680, type: WidthType.DXA },
          shading: { fill: ACCENT_BG, type: ShadingType.CLEAR },
          margins: { top: 200, bottom: 200, left: 200, right: 200 },
          children: [
            para([txt('Total Annual Spend', { color: GREY, size: 16 })]),
            para([txt(d.totalAnnualSpend || '—', { bold: true, color: DARK, size: 36 })])
          ]
        }),
        new TableCell({
          borders: noBorders,
          width: { size: 4680, type: WidthType.DXA },
          shading: { fill: ACCENT_BG, type: ShadingType.CLEAR },
          margins: { top: 200, bottom: 200, left: 200, right: 200 },
          children: [
            para([txt('Estimated Optimization Potential', { color: GREY, size: 16 })]),
            para([txt(d.optimizationPotential || '—', { bold: true, color: PURPLE, size: 36 })]),
            para([txt(d.optimizationPct || '', { color: GREY, size: 16 })])
          ]
        })
      ]
    })]
  }));

  // Compliance cost callout (if available)
  if (d.complianceCost) {
    coverChildren.push(emptyPara());
    coverChildren.push(new Table({
      width: { size: 9360, type: WidthType.DXA },
      columnWidths: [9360],
      rows: [new TableRow({
        children: [
          new TableCell({
            borders: noBorders,
            width: { size: 9360, type: WidthType.DXA },
            shading: { fill: 'FFF0EB', type: ShadingType.CLEAR },
            margins: { top: 150, bottom: 150, left: 200, right: 200 },
            children: [
              para([
                txt('Estimated Compliance Remediation Cost: ', { color: GREY, size: 18 }),
                txt(d.complianceCost, { bold: true, color: 'D94070', size: 22 })
              ]),
              para([txt('This represents the estimated annual cost of add-on licenses needed to close identified compliance gaps (Conditional Access, Defender for Office 365, Privileged Identity Management). Alternatively, affected users or mailboxes can be excluded from the relevant policies to avoid this cost.', { color: GREY, size: 16, italics: true })])
            ]
          })
        ]
      })]
    }));
  }

  coverChildren.push(emptyPara());
}

// A countOnly row books no savings of its own (its euros are earned by another,
// co-fired finding on the same users) -- render a dash rather than a false amount.
// An advisory row keeps its real amount (informational, e.g. Copilot At Risk) but is
// excluded from the tier subtotal, so it's marked as such. See M365-AssessmentDoc.ps1's
// TILES parse (countOnly/advisory, sourced from M365-Heatmap.ps1's route-gated tiles).
function tierAmountCell(item) {
  if (item.countOnly) return '—';
  if (item.advisory) return `${item.amount} (advisory — not in subtotal)`;
  return item.amount;
}

// Tier 1 Quick Wins
const tier1Items = d.tier1 ? asArray(d.tier1.items) : [];
if (tier1Items.length > 0) {
  coverChildren.push(heading('Tier 1 — Quick Wins', HeadingLevel.HEADING_2));
  coverChildren.push(para('Potential license cost that may be recoverable by reviewing dormant, disabled, or unused licenses.', { color: GREY, size: 18 }));
  coverChildren.push(dataTable(
    ['Category', 'Potential Annual Savings', 'Users'],
    tier1Items.map(i => [i.category, tierAmountCell(i), i.count]),
    [5000, 2500, 1860]
  ));
  if (d.tier1.subtotal) {
    coverChildren.push(para([
      txt('Tier 1 Subtotal: ', { bold: true, size: 20 }),
      txt(d.tier1.subtotal, { bold: true, color: PURPLE, size: 20 })
    ], { after: 200 }));
  }
}

// Tier 2 Right-Sizing
const tier2Items = d.tier2 ? asArray(d.tier2.items) : [];
if (tier2Items.length > 0) {
  coverChildren.push(heading('Tier 2 — Right-Sizing Opportunities', HeadingLevel.HEADING_2));
  coverChildren.push(para('Potential savings identified through SKU downgrades, consolidation, and plan alignment. These opportunities should be reviewed with stakeholders before implementation.', { color: GREY, size: 18 }));
  coverChildren.push(dataTable(
    ['Opportunity', 'Potential Annual Savings', 'Users'],
    tier2Items.map(i => [i.category, tierAmountCell(i), i.count]),
    [5000, 2500, 1860]
  ));
  if (d.tier2.subtotal) {
    coverChildren.push(para([
      txt('Tier 2 Subtotal: ', { bold: true, size: 20 }),
      txt(d.tier2.subtotal, { bold: true, color: PURPLE, size: 20 })
    ], { after: 200 }));
  }
}

// Other savings + reconciliation (Fix wave 1, FIX 3): deliberately OUTSIDE the Tier 2
// items gate above -- a tenant can have Other savings (secondary findings on
// compliance/hygiene-primary users) with zero Tier 2 tile rows, and the reconciliation
// line's meaning does not depend on Tier 2 having any rows to show either.
if (d.otherSavings) {
  // FIX 2: append the /yr unit so this figure matches its Tier 1/Tier 2 subtotal siblings,
  // which already carry it in the captured .txt value (e.g. "Tier 2 Subtotal: €4.745,64/yr").
  coverChildren.push(para([
    txt('Other savings (secondary findings on compliance/hygiene-primary users): ', { size: 20 }),
    txt(`${d.otherSavings}/yr`, { bold: true, color: PURPLE, size: 20 })
  ], { after: 80 }));
  // FIX 1: prefer the .txt-parsed exact-cents figure so this equation's two sides actually
  // balance; fall back to the (whole-euro, heatmap-KPI-derived) optimizationPotential for an
  // older output folder whose .txt predates the exact field.
  coverChildren.push(para([
    txt(`Tier 1 + Tier 2 + Other savings + Unassigned pool = ${d.optimizationPotentialExact || d.optimizationPotential || '—'}`, { color: GREY, size: 16, italics: true })
  ], { after: 200 }));
}

// Pool waste
const poolWasteItems = d.poolWaste ? asArray(d.poolWaste.items) : [];
if (poolWasteItems.length > 0) {
  coverChildren.push(heading('Unassigned License Pool', HeadingLevel.HEADING_2));
  coverChildren.push(para('Paid licenses with unassigned seats. Consider reducing seat count at next renewal or assigning to users who need them.', { color: GREY, size: 18 }));
  coverChildren.push(dataTable(
    ['SKU', 'Unassigned / Total', 'Potential Reclaim'],
    poolWasteItems.map(i => [i.sku, i.seats, i.amount]),
    [4500, 2500, 2360]
  ));
  if (d.poolWaste.total) {
    coverChildren.push(para([
      txt('Pool Waste Total: ', { bold: true, size: 20 }),
      txt(d.poolWaste.total, { bold: true, color: PURPLE, size: 20 })
    ], { after: 200 }));
  }
}

coverChildren.push(new Paragraph({ children: [new PageBreak()] }));

// ── ACCOUNT & ROLE OVERVIEW ─────────────────────────────────────────────────
coverChildren.push(heading('Account & Role Overview'));
const accountFlags = asKvRows(d.accountFlags);
if (accountFlags.length > 0) {
  coverChildren.push(kvTable(accountFlags));
}

coverChildren.push(emptyPara());

// ── ACTIVITY-BASED FINDINGS ─────────────────────────────────────────────────
coverChildren.push(heading('Activity-Based Findings'));
const activityFlags = asKvRows(d.activityFlags);
if (activityFlags.length > 0) {
  coverChildren.push(kvTable(activityFlags));
}

coverChildren.push(emptyPara());

// ── QUICK WINS DETAIL ───────────────────────────────────────────────────────
coverChildren.push(new Paragraph({ children: [new PageBreak()] }));

// ── COMPLIANCE GAPS ─────────────────────────────────────────────────────────
coverChildren.push(heading('Licensing Compliance'));
const compliance = asKvRows(d.compliance);
// The Note below DEFINES a licensing gap -- a licence that may need to be added. The Purview
// deployment row is deliberately not one: it reports how much Purview is CONFIGURED and makes
// no claim about entitlement (see the PURVIEW DEPLOYMENT NOTICE block in SummaryEngine.psm1).
// Printing it above that Note tells the customer to buy a licence to close something the row
// itself says is not a licensing question -- and on a tenant with no other gap it would be the
// only row under it. So it is split out and rendered without the Note. The banned-phrase tests
// guard the emitted STRINGS; they cannot see this frame, which lives here.
const PURVIEW_ROW_LABEL = 'Purview deployment';
const complianceGapRows = compliance.filter(r => String(r[0]).trim() !== PURVIEW_ROW_LABEL);
const purviewRows       = compliance.filter(r => String(r[0]).trim() === PURVIEW_ROW_LABEL);
if (complianceGapRows.length > 0) {
  coverChildren.push(kvTable(complianceGapRows));
  coverChildren.push(emptyPara());
  coverChildren.push(para([
    txt('Note: ', { bold: true, color: GREY, size: 18 }),
    txt('Compliance gaps represent licenses that may need to be added to maintain policy coverage. Alternatively, exclude affected users from the policy to avoid the compliance cost.', { color: GREY, size: 18 })
  ]));
}
if (purviewRows.length > 0) {
  if (complianceGapRows.length > 0) { coverChildren.push(emptyPara()); }
  coverChildren.push(kvTable(purviewRows));
}

coverChildren.push(emptyPara());

// ── COPILOT ADOPTION (conditional) ──────────────────────────────────────────
if (d.copilot && d.copilot.totalHolders > 0) {
  coverChildren.push(heading('Copilot Adoption'));

  // Adoption metrics callout
  const cpTotal = d.copilot.totalHolders;
  const cpActive = d.copilot.activeCount || 0;
  const cpWatchlist = d.copilot.watchlistCount || 0;
  const cpReclaim = d.copilot.reclaimCount || 0;
  const adoptionPct = cpTotal > 0 ? Math.round(cpActive / cpTotal * 100) : 0;
  // typeof-check (not ||) so a genuine €0 (e.g. every holder on an unpriced Copilot
  // SKU) renders as €0 instead of falling back -- only an absent field (older
  // payload pre-dating the real per-holder computation) falls back to €26/mo.
  const annualInvest = (typeof d.copilot.annualInvestment === 'number') ? d.copilot.annualInvestment : (cpTotal * 312);
  const costPerActive = cpActive > 0 ? Math.round(annualInvest / cpActive) : 0;

  coverChildren.push(new Table({
    width: { size: 9360, type: WidthType.DXA },
    columnWidths: [3120, 3120, 3120],
    rows: [new TableRow({
      children: [
        new TableCell({
          borders: noBorders, width: { size: 3120, type: WidthType.DXA },
          shading: { fill: ACCENT_BG, type: ShadingType.CLEAR },
          margins: { top: 150, bottom: 150, left: 150, right: 150 },
          children: [
            para([txt('Adoption Rate', { color: GREY, size: 14 })]),
            para([txt(adoptionPct + '%', { bold: true, color: PURPLE, size: 32 })]),
            para([txt(cpActive + ' of ' + cpTotal + ' holders', { color: GREY, size: 14 })])
          ]
        }),
        new TableCell({
          borders: noBorders, width: { size: 3120, type: WidthType.DXA },
          shading: { fill: ACCENT_BG, type: ShadingType.CLEAR },
          margins: { top: 150, bottom: 150, left: 150, right: 150 },
          children: [
            para([txt('Annual Investment', { color: GREY, size: 14 })]),
            para([txt('\u20AC' + annualInvest.toLocaleString('de-DE'), { bold: true, color: DARK, size: 28 })]),
            para([txt('\u20AC' + (cpTotal > 0 ? Math.round(annualInvest / cpTotal / 12) : 0) + '/user/month', { color: GREY, size: 14 })])
          ]
        }),
        new TableCell({
          borders: noBorders, width: { size: 3120, type: WidthType.DXA },
          shading: { fill: ACCENT_BG, type: ShadingType.CLEAR },
          margins: { top: 150, bottom: 150, left: 150, right: 150 },
          children: [
            para([txt('Cost per Active User', { color: GREY, size: 14 })]),
            para([txt(costPerActive > 0 ? '\u20AC' + costPerActive.toLocaleString('de-DE') + '/yr' : '\u2014', { bold: true, color: DARK, size: 28 })]),
            para([txt(cpReclaim > 0 ? cpReclaim + ' reclaim candidate(s)' : cpWatchlist > 0 ? cpWatchlist + ' on watchlist' : 'All holders active', { color: GREY, size: 14 })])
          ]
        })
      ]
    })]
  }));
  coverChildren.push(emptyPara());

  // Pipeline detail
  coverChildren.push(kvTable(asKvRows(d.copilot.items)));
  coverChildren.push(emptyPara());
}

// ── CLOUD PC (conditional) ──────────────────────────────────────────────────
const cloudPc = asKvRows(d.cloudPc);
if (cloudPc.length > 0) {
  coverChildren.push(heading('Cloud PC Utilization'));
  coverChildren.push(kvTable(cloudPc));
  coverChildren.push(emptyPara());
}

// ── SUBSCRIPTION ALERTS (conditional) ───────────────────────────────────────
const subscriptionAlerts = asArray(d.subscriptionAlerts);
if (subscriptionAlerts.length > 0) {
  coverChildren.push(heading('Subscription Alerts'));
  coverChildren.push(para('The following subscriptions are expiring within 90 days or have non-standard status.', { color: GREY, size: 18 }));
  coverChildren.push(dataTable(
    ['SKU', 'Status', 'Days Remaining'],
    subscriptionAlerts.map(a => [a.sku, a.status, a.days]),
    [5500, 2000, 1860]
  ));
  coverChildren.push(emptyPara());
}

// ── SKU INVENTORY (conditional) ──────────────────────────────────────────────
const skuInventory = asArray(d.skuInventory);
if (skuInventory.length > 0) {
  coverChildren.push(heading('SKU Inventory'));
  coverChildren.push(para('Active license subscriptions with consumed seats and annual cost.', { color: GREY, size: 18 }));
  coverChildren.push(dataTable(
    ['SKU', 'Consumed / Total', 'Available', 'Annual Cost', 'Status'],
    skuInventory.map(s => [s.sku, s.consumed, s.available, s.cost, s.status]),
    [3800, 1600, 1100, 1500, 1360]
  ));
  coverChildren.push(emptyPara());
}

// ── COST BY DEPARTMENT ──────────────────────────────────────────────────────
const departments = asArray(d.departments);
if (departments.length > 0) {
  coverChildren.push(heading('Cost by Department'));
  coverChildren.push(dataTable(
    ['Department', 'Users', 'Annual Cost'],
    departments.map(dep => [dep.name, dep.users, dep.cost]),
    [5000, 1500, 2860]
  ));
  coverChildren.push(emptyPara());
}

// ── RECOMMENDATION DISTRIBUTION ─────────────────────────────────────────────
const recDistribution = asArray(d.recDistribution);
if (recDistribution.length > 0) {
  coverChildren.push(new Paragraph({ children: [new PageBreak()] }));
  coverChildren.push(heading('Assessment Distribution'));
  coverChildren.push(para('Primary assessment category assigned to each user. Users may have multiple secondary findings.', { color: GREY, size: 18 }));
  coverChildren.push(dataTable(
    ['Category', 'Users'],
    recDistribution.map(r => [r.category, r.count]),
    [7000, 2360]
  ));
}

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
    children: coverChildren
  }]
});

// ── WRITE OUTPUT ────────────────────────────────────────────────────────────
Packer.toBuffer(doc).then(buffer => {
  fs.writeFileSync(outputPath, buffer);
  console.log(`Report written to: ${outputPath}`);
}).catch(err => {
  console.error('Error generating report:', err);
  process.exit(1);
});
