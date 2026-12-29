#!/usr/bin/env node
// generate-report.js — Produces the EASI-branded Word assessment report from LOA summary data
// Usage: node report/generate-report.js <input.json> <output.docx> [--assets <dir>] [--cover <img>] [--cover-header <img>] [--header <img>] [--engagement <json>]
//
// Everything visual -- page geometry, fonts, colours, numbered headings, the artwork, the
// page/date footer, the cover and the Table of Contents -- comes from docx-brand.js, the
// EASI template as code, shared with remediation-doc.js so the two deliverables cannot
// drift apart. This file decides WHAT is said; the module decides how it looks.

const fs = require('fs');
const path = require('path');
const { Packer, HeadingLevel } = require('docx');
const template = require('./docx-brand.js');

// ── CLI Args ────────────────────────────────────────────────────────────────
const cli = template.parseCli(process.argv.slice(2), path.resolve(__dirname, '..'));
const inputPath  = cli.inputPath;
const outputPath = cli.outputPath;

if (!inputPath || !outputPath) {
  console.error('Usage: node report/generate-report.js <input.json> <output.docx> [--assets <dir>] [--cover <img>] [--cover-header <img>] [--header <img>] [--engagement <json>]');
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
const { text: txt, para, emptyPara, pageBreak, heading, bullet, calloutTable } = brand;
const PURPLE = brand.BRAND.ACCENT;


// ── Helper Functions ────────────────────────────────────────────────────────
// Defensive cap on cell text length: a pathological field in the input JSON
// (corrupted export, runaway rec text) must not bloat the docx or hang layout.
// 2000 chars comfortably exceeds any legitimate recommendation text.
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
/**
 * Normalises a payload field of [key, value] tuples, re-wrapping a collapsed single row.
 * @param {*} v
 * @returns {Array<[string, *]>}
 */
function asKvRows(v) {
  if (Array.isArray(v) && v.length === 2 && !Array.isArray(v[0]) && !Array.isArray(v[1])) {
    return [v];
  }
  return asArray(v);
}


// Two-column key/value table in the template grid (empty values are dropped, text capped).
/**
 * Key/value table wrapper: drops empty values and caps text before the template grid.
 * @param {Array<[string, *]>} items
 * @param {number} [labelWidth]
 * @param {number} [valueWidth]
 * @returns {Table}
 */
function kvTable(items, labelWidth = 5500, valueWidth = 3860) {
  return brand.kvTable(
    items.filter(([k, v]) => v != null && v !== '').map(([k, v]) => [k, capText(brand.reportText(v))]),
    labelWidth, valueWidth
  );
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
  return brand.gridTable(headers, rows.map(row => row.map(value => capText(brand.reportText(value)))), widths);
}

// ── Parse sections from data ────────────────────────────────────────────────
const d = { ...data, reportDate: brand.reportDate(data.reportDate) };

// ── Build Document Sections ─────────────────────────────────────────────────
const children = [];

// ── COVER PAGE + TABLE OF CONTENTS (the EASI template composition) ───────────
const coverChildren = [];
const coverLines = [];
if (d.customerName) coverLines.push([txt('Prepared for ', brand.coverLabel), txt(capText(d.customerName), { bold: true, ...brand.coverName })]);
if (d.reportDate)   coverLines.push([txt(capText(d.reportDate))]);
const identity = brand.readIdentity(cli.engagementPath);
coverChildren.push(...brand.coverPage({
  title: 'M365 License Optimization Assessment',
  lines: coverLines,
  identity,
  classification: 'Confidential'
}));
coverChildren.push(...brand.tocPage());

// ── INTRODUCTION ────────────────────────────────────────────────────────────
coverChildren.push(heading('About This Assessment'));
coverChildren.push(para([
  txt('This report presents the findings of a Microsoft 365 license optimization assessment conducted on your tenant. The assessment analyzed all licensed users, shared mailboxes, room and equipment accounts, and unlicensed accounts targeted by security policies.')
]));
coverChildren.push(para([
  txt('The audit uses available sign-in, application, licensing and policy evidence. The findings fall into three groups.')
]));
coverChildren.push(bullet([
  txt('Immediate optimization. ', { bold: true }),
  txt('Accounts where the full license cost may be reclaimable (disabled, dormant, inactive, or duplicate)')
]));
coverChildren.push(bullet([
  txt('License right-sizing. ', { bold: true }),
  txt('Active users whose usage pattern suggests a lighter license could meet their needs')
]));
coverChildren.push(bullet([
  txt('Compliance and additional findings. ', { bold: true }),
  txt('Security policy compliance gaps, informational observations, or areas requiring additional investment')
]));
coverChildren.push(para([
  txt('The recommendations are advisory. Your organization decides which changes to approve based on business needs, data retention and security requirements.')
]));
coverChildren.push(para([
  txt('This document should be read alongside the interactive HTML dashboard (for drill-down analysis) and the Excel workbook (for per-user detail).', { italics: true })
]));
coverChildren.push(emptyPara());

// ── DISCLAIMER ──────────────────────────────────────────────────────────────
coverChildren.push(heading('Disclaimer'));
coverChildren.push(para([
  txt('Estimates use Microsoft list prices in euros. Agreements, renewal dates and seasonal usage may affect the savings you can realize. Some usage reports have limited coverage.', { italics: true })
]));
coverChildren.push(emptyPara());
coverChildren.push(para([
  txt('About the figures in this report', { bold: true })
]));
// Display rows PR 2: M365-AssessmentDoc.ps1 sets d.reconciled only after every tier table (Tier 1, Tier 2, Other) adds
// up to its subtotal to the cent, so the report may then say so. A historical input (heatmap tiles without kinds, or a
// summary text written before the display rows) keeps the earlier caveat, which is what its rows actually are. The
// report presents no detail views, so the sentence about them has no place here.
coverChildren.push(para([
  txt(d.reconciled
    ? 'This report and the interactive HTML dashboard attribute each user\'s findings to one primary category. Category savings and savings from other findings on review-only accounts add up to each section\'s subtotal. The Excel workbook carries the full per-user detail, where a user may appear under multiple findings.'
    : 'This report and the interactive HTML dashboard attribute each user\'s findings to one primary category. Category rows show that attribution; tier subtotals are computed from the per-user savings partition, so rows marked \'—\' or \'(advisory)\' are excluded and displayed rows need not sum to the subtotal. The Excel workbook carries the full per-user detail, where a user may appear under multiple findings.', { italics: true })
]));

coverChildren.push(pageBreak());

// ── EXECUTIVE FINANCIAL SUMMARY ─────────────────────────────────────────────
coverChildren.push(heading('Executive Financial Summary'));
if (d.reportView) coverChildren.push(para(d.reportView.Label, { italics: true, after: 100 }));

// The headline money. M365-AssessmentDoc.ps1 sends each figure as a number when the run states it exactly, beside
// the text field earlier payloads carry. A number is tested for presence, never truthiness: a measured zero prints.
const isAmount = v => typeof v === 'number' && Number.isFinite(v);
/**
 * A euro amount in the report's own number format.
 * @param {number} v
 * @param {number} digits decimals shown (0 for the headline boxes, 2 for the reconciliation line)
 * @returns {string}
 */
function euro(v, digits) {
  return '€' + v.toLocaleString('de-DE', { minimumFractionDigits: digits, maximumFractionDigits: digits });
}
const spendText = isAmount(d.totalAnnualSpendAmount) ? euro(d.totalAnnualSpendAmount, 0) : brand.reportMoney(d.totalAnnualSpend);
const potentialText = isAmount(d.optimizationPotentialAmount) ? euro(d.optimizationPotentialAmount, 0) : brand.reportMoney(d.optimizationPotential);

// Big numbers callout
if (spendText || potentialText) {
  const hasTrialValue = d.reportView?.HasTrialValue || d.reportView?.TrialNotice;
  coverChildren.push(calloutTable([
    [
      brand.cellPara(hasTrialValue ? 'Annual License Value' : 'Total Annual Spend'),
      brand.cellPara([txt(spendText || '—', { bold: true, size: 36 })])
    ],
    [
      brand.cellPara(d.reportView?.TrialNotice ? 'Annual Optimization Potential' : 'Potential Annual Savings'),
      brand.cellPara([txt(potentialText || '—', { bold: true, color: PURPLE, size: 36 })]),
      brand.cellPara(hasTrialValue ? String(d.optimizationPct || '').replace('annual spend', 'annual license value') : d.optimizationPct || '')
    ]
  ]));
  coverChildren.push(emptyPara());
}

if (d.reportView?.AssessmentReview) coverChildren.push(para(d.reportView.AssessmentReview, { after: 120 }));
if (d.reportView?.TrialNotice) coverChildren.push(para(d.reportView.TrialNotice, { after: 120 }));

// Compliance cost callout -- its own guard: a compliance figure is reported whether or not the spend figures above
// are present. A run that carries no total says so; a measured zero is printed as zero.
coverChildren.push(para('Annual estimates are rounded for display. Totals use the original amounts, including cents.', { italics: true }));
const complianceText = isAmount(d.complianceCostAmount) ? `${euro(d.complianceCostAmount, 0)}/yr`
  : (brand.reportMoney(d.complianceCost) || (d.complianceCostUnavailable ? 'Not available' : ''));
if (complianceText) {
  let complianceNote = 'The audit identified accounts that may need additional licenses to maintain security and compliance coverage. These costs are separate from potential savings.';
  if (d.complianceCostAmount === 0) {
    complianceNote = 'No add-on license cost is booked for compliance findings in this assessment.';
  } else if (!isAmount(d.complianceCostAmount) && !d.complianceCost) {
    complianceNote = 'The files of this run carry no total for the compliance remediation cost.';
  }
  coverChildren.push(calloutTable([[
    brand.cellPara([
      txt('Potential Compliance Costs  '),
      txt(complianceText, { bold: true })
    ]),
    brand.cellPara([txt(complianceNote, { italics: true })])
  ]]));
  coverChildren.push(emptyPara());
}

// A countOnly row books no savings of its own (its euros are earned by another,
// co-fired finding on the same users) -- render a dash rather than a false amount.
// An advisory row keeps its real amount (informational, e.g. Copilot At Risk) but is
// excluded from the tier subtotal, so it's marked as such. See M365-AssessmentDoc.ps1's
// TILES parse (countOnly/advisory, sourced from M365-Heatmap.ps1's route-gated tiles).
/**
 * The amount cell of a tier row: a dash for count-only rows, an advisory suffix for advisory ones.
 * @param {{amount: *, countOnly?: boolean, advisory?: boolean}} item
 * @returns {string}
 */
function tierAmountCell(item) {
  if (item.countOnly) return '—';
  if (item.advisory) return `${item.amount} (advisory — not in subtotal)`;
  return item.amount;
}

// Display rows PR 2: the rows of a tier table. A co-fired row (compliance-route money: other findings' money on the
// row's accounts) carries the approved caption under its category, so the table never implies the compliance finding
// generated the saving; the residual row's account count is an overlapping subset (those accounts are counted on their
// own review rows too), labelled so it is never added to the other counts.
/**
 * Rows for a tier table: [category cell, amount cell, users cell].
 * @param {Array<{category: *, amount: *, count: *, countOnly?: boolean, advisory?: boolean, residual?: boolean, coFired?: boolean}>} items
 * @returns {Array<Array>}
 */
function tierRows(items) {
  return items.map(i => [
    i.coFired
      ? [brand.cellPara(capText(i.category)), brand.cellPara([txt('Savings from other findings on these accounts', { italics: true, size: 16 })])]
      : capText(i.category),
    capText(brand.reportText(tierAmountCell(i))),
    capText(i.residual ? `${i.count} (overlapping subset)` : i.count)
  ]);
}

// Tier 1 Quick Wins
const tier1Items = d.tier1 ? asArray(d.tier1.items) : [];
if (tier1Items.length > 0) {
  coverChildren.push(heading('Immediate Optimization Opportunities', HeadingLevel.HEADING_2));
  coverChildren.push(para('Potential license cost that may be recoverable by reviewing dormant, disabled, or unused licenses.'));
  coverChildren.push(brand.gridTable(['Category', 'Potential Annual Savings', 'Accounts'], tierRows(tier1Items), [5000, 2500, 1860]));
  if (d.tier1.subtotal) {
    coverChildren.push(para([
      txt('Immediate optimization subtotal   ', { bold: true }),
      txt(brand.reportText(d.tier1.subtotal), { bold: true, color: PURPLE })
    ], { after: 200 }));
  }
}

// Tier 2 Right-Sizing
const tier2Items = d.tier2 ? asArray(d.tier2.items) : [];
if (tier2Items.length > 0) {
  coverChildren.push(heading('License Right-Sizing Opportunities', HeadingLevel.HEADING_2));
  coverChildren.push(para('Usage patterns suggest that lower-cost licenses or consolidated subscriptions may meet current needs. Preserve required applications, services and security features.'));
  coverChildren.push(brand.gridTable(['Opportunity', 'Potential Annual Savings', 'Accounts'], tierRows(tier2Items), [5000, 2500, 1860]));
  if (d.tier2.subtotal) {
    coverChildren.push(para([
      txt('Right-sizing subtotal   ', { bold: true }),
      txt(brand.reportText(d.tier2.subtotal), { bold: true, color: PURPLE })
    ], { after: 200 }));
  }
}

// Tenant-level Teams Rooms Pro-to-Basic amount, parsed from the .txt's TENANT RIGHT-SIZING block. Null when the
// block is absent (no priced Pro room, or an older .txt): an empty object would be truthy, so the amount is the gate.
const tenantRs = (d.tenantRightSizing && d.tenantRightSizing.amount) ? d.tenantRightSizing : null;

// Other savings + reconciliation (Fix wave 1, FIX 3): deliberately OUTSIDE the Tier 2
// items gate above -- a tenant can have Other savings (secondary findings on
// compliance-primary users; since 2026-11-08 the subtotals follow each account's own tier, so
// only a Tier-3 card's row lands here) with zero Tier 2 tile rows, and the reconciliation
// line's meaning does not depend on Tier 2 having any rows to show either.
// Display rows PR 2: the Other table -- the Tier 3 rows and their residual, both input paths -- with OTHER SAVINGS as
// its subtotal line, never as a row. Every amount here is other findings' money by construction: OutputWriter never
// adds a Tier 3 card's own savings to its row. A historical input has no Other rows and keeps the single line below.
const otherItems = d.other ? asArray(d.other.items) : [];
if (otherItems.length > 0) {
  coverChildren.push(heading('Compliance and Additional Findings', HeadingLevel.HEADING_2));
  coverChildren.push(para('These accounts have a primary compliance or review finding. The savings below come from separate opportunities on the same accounts.'));
  coverChildren.push(brand.gridTable(['Finding', 'Potential Annual Savings', 'Accounts'], tierRows(otherItems), [5000, 2500, 1860]));
}
if (d.otherSavings) {
  // FIX 2: append the /yr unit so this figure matches its Tier 1/Tier 2 subtotal siblings,
  // which already carry it in the captured .txt value (e.g. "Right-sizing subtotal   €4.745,64/yr").
  coverChildren.push(para(otherItems.length > 0
    ? [txt('Other savings subtotal   ', { bold: true }), txt(`${brand.reportText(d.otherSavings)}/yr`, { bold: true, color: PURPLE })]
    : [txt('Other savings (secondary findings on compliance-primary users): '), txt(`${brand.reportText(d.otherSavings)}/yr`, { bold: true, color: PURPLE })], { after: 80 }));
  // Keep cents in the reconciliation equation. Older payloads fall back to the
  // summary text's exact-cents string, else (an older output folder) the whole-euro headline text.
  // With a Teams Rooms Pro-to-Basic amount (the tenant-level term that joined the headline 2026-10-11) the sum has a
  // fifth part; without one the sentence is the long-standing four-part form, unchanged.
  const equationTotal = isAmount(d.optimizationPotentialAmount) ? euro(d.optimizationPotentialAmount, 2)
    : brand.reportMoney(d.optimizationPotentialExact || d.optimizationPotential || '—', true);
  coverChildren.push(para([
    txt(tenantRs
      ? `Immediate optimization + Right-sizing + Other savings + Unassigned licenses + Tenant right-sizing = ${equationTotal}`
      : `Immediate optimization + Right-sizing + Other savings + Unassigned licenses = ${equationTotal}`, { italics: true })
  ], { after: 200 }));
}

// Pool waste
const poolWasteItems = d.poolWaste ? asArray(d.poolWaste.items) : [];
if (poolWasteItems.length > 0) {
  coverChildren.push(heading('Unassigned License Pool', HeadingLevel.HEADING_2));
  coverChildren.push(para('These unassigned licenses are included in the estimate. Consider reducing quantities at renewal if there is no planned use.'));
  coverChildren.push(dataTable(
    ['License', 'Unassigned seats', 'Potential Annual Savings'],
    poolWasteItems.map(i => [i.sku, i.seats, i.amount]),
    [4500, 2500, 2360]
  ));
  if (d.poolWaste.total) {
    coverChildren.push(para([
      txt('Unassigned licenses subtotal   ', { bold: true }),
      txt(brand.reportText(d.poolWaste.total), { bold: true, color: PURPLE })
    ], { after: 200 }));
  }
}

if (d.reportView?.Notes?.length) {
  coverChildren.push(heading(d.reportView.Heading, 2));
  for (const note of d.reportView.Notes) {
    coverChildren.push(para(brand.reportMoney(note.Notice), { after: 120 }));
  }
}

// Tenant-level right-sizing: the Teams Rooms Pro licences that can move to the free Basic licence. Like the pool it
// is a tenant figure no user row books, it is in Potential Annual Savings, and it is in neither tier subtotal.
if (tenantRs) {
  coverChildren.push(heading('Tenant-Level Right-Sizing', HeadingLevel.HEADING_2));
  coverChildren.push(dataTable(
    ['Opportunity', 'Rooms', 'Potential Annual Savings'],
    [['Teams Rooms Pro to Basic', `${tenantRs.rooms} of ${tenantRs.proRooms} rooms`, tenantRs.amount]],
    [4500, 2500, 2360]
  ));
}

// Spend the audit counts but does not assess, parsed from the .txt's SPEND COUNTED, NOT ASSESSED block into
// d.spendNotAssessed: the tenant-level subscriptions (bought for the tenant, never a per-user cost) and the Dynamics
// 365 user licences (the audit collects no Dynamics usage, so no assessment books them). Both are inside Total
// Annual Spend above and in no saving. Null when the block is absent; an empty object would be truthy, so the
// parsed items or the Dynamics amount are the gate.
const spendNa = d.spendNotAssessed || null;
const spendItems = spendNa ? asArray(spendNa.items) : [];
const spendDynamics = (spendNa && spendNa.dynamics && spendNa.dynamics.amount) ? spendNa.dynamics : null;
// The part of the Dynamics spend that a whole-account removal resting on sign-in evidence alone books (a disabled, dormant or never-signed-in account
// is dead on every channel): parsed from the .txt's own "booked for removal" line into d.spendNotAssessed.dynamicsClaimed. Null-safe, and read only
// beside the Dynamics line it is a part of; without it every sentence below is the one it always was.
const spendClaimed = (spendDynamics && spendNa.dynamicsClaimed && spendNa.dynamicsClaimed.amount) ? spendNa.dynamicsClaimed : null;
if (spendItems.length > 0 || spendDynamics) {
  coverChildren.push(heading('Spend Counted, Not Assessed', HeadingLevel.HEADING_2));
  coverChildren.push(para(spendClaimed
    ? 'These amounts are inside the Total Annual Spend above. They are not savings, with one exception: the Dynamics 365 amount booked for removal below is already inside the Potential Annual Savings.'
    : 'These amounts are inside the Total Annual Spend above. They are not savings, and no finding in this report books them.'));
  if (spendItems.length > 0) {
    coverChildren.push(dataTable(
      ['Tenant-level subscription', 'Units', 'EUR/yr'],
      spendItems.map(i => [i.name, i.units, i.amount]),
      [4500, 2500, 2360]
    ));
    if (spendNa.total) {
      coverChildren.push(para([
        txt('Tenant-level subscriptions total: ', { bold: true }),
        txt(brand.reportText(spendNa.total), { bold: true, color: PURPLE })
      ], { after: 200 }));
    }
  }
  if (spendDynamics) {
    coverChildren.push(para([
      txt(`Dynamics 365 user licenses: ${spendDynamics.accounts} ${Number(spendDynamics.accounts) === 1 ? 'account' : 'accounts'}, `),
      txt(`${brand.reportText(spendDynamics.amount)}/yr`, { bold: true, color: PURPLE }),
      txt(spendClaimed
        ? `, of which ${brand.reportText(spendClaimed.amount)}/yr on ${spendClaimed.accounts} disabled, dormant or never-signed-in ${Number(spendClaimed.accounts) === 1 ? 'account' : 'accounts'} is booked for removal. The assessment collects no Dynamics usage, so these licences are counted in spend and not assessed, apart from the amount booked for removal.`
        : '. The assessment collects no Dynamics usage, so these licences are counted in spend and are not assessed.')
    ], { after: 200 }));
  }
}

coverChildren.push(pageBreak());

// ── ACCOUNT & ROLE OVERVIEW ─────────────────────────────────────────────────
coverChildren.push(heading('Account & Role Overview'));
// The archive can carry a terse internal comment after a count. Keep the
// measured count. Compliance scope and limitations are handled separately.
function accountCounts(items) {
  return asKvRows(items).filter(([,v]) => v != null && !/^0\s*<-/.test(String(v))).map(([name,value]) => [
    brand.reportText(name), String(value).replace(/^(\d+(?:\s+\([^)]*\))?)\s*<-.*/, '$1')
  ]);
}
const accountFlags = accountCounts(d.accountFlags);
if (accountFlags.length > 0) {
  coverChildren.push(kvTable(accountFlags));
}

coverChildren.push(emptyPara());

// ── ACTIVITY-BASED FINDINGS ─────────────────────────────────────────────────
coverChildren.push(heading('Activity-Based Findings'));
const activityFlags = accountCounts(d.activityFlags);
if (activityFlags.length > 0) {
  coverChildren.push(kvTable(activityFlags));
  if (activityFlags.some(([name]) => /^Dormant \(/i.test(name))) {
    coverChildren.push(para('Dormant accounts had no recent interactive sign-in or qualifying workload activity. Reassignment may be appropriate once any continued access and data retention needs are addressed.'));
  }
}

coverChildren.push(emptyPara());

// ── QUICK WINS DETAIL ───────────────────────────────────────────────────────
coverChildren.push(pageBreak());

// ── COMPLIANCE GAPS ─────────────────────────────────────────────────────────
coverChildren.push(heading('Licensing Compliance'));
const compliance = asKvRows(d.compliance)
  .filter(([,v]) => v != null && !/^0\s*<-/.test(String(v)))
  .map(([label,v]) => [label,String(v).replace(/\s*<-\s*/g,' — ')
    .replace('no licence to buy P1 against; exclude from policy or license the account',
      'Appropriate licensing or a security-approved policy exception could be considered while maintaining required protection.')
    .replace('Options: license the remaining population (MDO P1), or disable the workload protection.',
      'Preserve required coverage. Consider Defender for Office 365 Plan 1 for accounts that need it.')]);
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
    txt('Note: ', { bold: true }),
    txt('Preserve required protection. Retain or acquire appropriate licensing where needed. Any exception to policy coverage requires explicit security owner approval.')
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

  coverChildren.push(calloutTable([
    [
      brand.cellPara('Adoption Rate'),
      brand.cellPara([txt(adoptionPct + '%', { bold: true, color: PURPLE, size: 32 })]),
      brand.cellPara(cpActive + ' of ' + cpTotal + ' holders')
    ],
    [
      brand.cellPara('Annual Investment'),
      brand.cellPara([txt('\u20AC' + annualInvest.toLocaleString('de-DE', {maximumFractionDigits:0}), { bold: true, size: 28 })]),
      brand.cellPara('\u20AC' + (cpTotal > 0 ? (annualInvest / cpTotal / 12).toLocaleString('de-DE', {maximumFractionDigits:2}) : 0) + '/user/month')
    ],
    [
      brand.cellPara('Cost per Active User'),
      brand.cellPara([txt(costPerActive > 0 ? '\u20AC' + costPerActive.toLocaleString('de-DE') + '/yr' : '\u2014', { bold: true, size: 28 })]),
      brand.cellPara(cpReclaim > 0 ? cpReclaim + (cpReclaim === 1 ? ' reassignment candidate' : ' reassignment candidates') : cpWatchlist > 0 ? cpWatchlist + ' on watchlist' : 'All holders active')
    ]
  ]));
  coverChildren.push(emptyPara());

  // Pipeline detail
  coverChildren.push(para('Annual investment is existing expenditure. Active users with no recorded Copilot activity may benefit from training. Their license cost is excluded from reclaim savings unless a separate finding supports a change.'));
  const cpItems = asKvRows(d.copilot.items).map(([label,v]) => [label, String(v).replace(/\s*<-\s*/g, ' — ')]);
  const cpRows = cpItems.filter(([k,v]) => !(k === 'Watchlist (at risk)' && cpItems.some(([label]) => label === 'WATCHLIST (at risk)')) && !/^€?0(?:[.,]00)?(?:\/yr)?(?:\s|$)/.test(v))
    .map(([k,v]) => [String(k).replace('KEEP (active usage)','Active usage').replace('WATCHLIST (at risk)','Adoption opportunity').replace('RECLAIM (no readiness)','Reassignment candidates'),v]);
  if (cpRows.length) coverChildren.push(kvTable(cpRows));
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
  coverChildren.push(para('The following subscriptions are expiring within 90 days or have non-standard status.'));
  coverChildren.push(dataTable(
    ['License', 'Status', 'Days Remaining'],
    subscriptionAlerts.map(a => [a.sku, a.status, a.days]),
    [5500, 2000, 1860]
  ));
  coverChildren.push(emptyPara());
}

// ── SKU INVENTORY (conditional) ──────────────────────────────────────────────
const skuInventory = asArray(d.skuInventory);
if (skuInventory.length > 0) {
  coverChildren.push(heading('License Inventory'));
  coverChildren.push(para('Active license subscriptions with consumed seats and annual cost.'));
  coverChildren.push(dataTable(
    ['License', 'Consumed / Total', 'Available', 'Annual Cost', 'Status'],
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
  coverChildren.push(pageBreak());
  coverChildren.push(heading('Assessment Distribution'));
  coverChildren.push(para('Primary assessment category assigned to each user. Users may have multiple secondary findings.'));
  coverChildren.push(dataTable(
    ['Category', 'Users'],
    recDistribution.map(r => [r.category, r.count]),
    [7000, 2360]
  ));
}

// ── CREATE DOCUMENT (template chrome: artwork, page/date footer, styles) ─────
const doc = brand.createDocument({
  children: coverChildren,
  assets: brand.resolveAssets({ assetsDir: cli.assetsDir, overrides: cli.overrides }),
  footerDate: capText(d.reportDate || ''),
  title: 'M365 License Optimization Assessment',
  subject: d.customerName ? 'Prepared for ' + capText(d.customerName) : undefined,
  author: identity ? identity.name : undefined
});

// ── WRITE OUTPUT ────────────────────────────────────────────────────────────
Packer.toBuffer(doc).then(buffer => {
  fs.writeFileSync(outputPath, buffer);
  console.log(`Report written to: ${outputPath}`);
}).catch(err => {
  console.error('Error generating report:', err);
  process.exit(1);
});
