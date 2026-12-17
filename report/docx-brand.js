// docx-brand.js -- the EASI Word template, as code.
//
// Both Word deliverables (generate-report.js and remediation-doc.js) build their documents
// through this module so they render as one document family: page geometry, fonts, colours,
// numbered headings, the three artwork pieces, the page/date footer, the Table of Contents
// page and the cover composition all live here, once. Every value below was read from the
// EASI template's own parts (styles.xml, theme1.xml, numbering.xml, the header/footer
// parts and the section properties) -- change the template, change it here, and both
// documents follow. tests/DocxBrand.Tests.ps1 pins the rendered result of each value.
//
// Fonts are NAMED, not embedded, exactly as in the template: Axiforma is a commercial font
// and Word substitutes on a machine that lacks it, for the template and for these
// documents alike.
//
// Artwork is read from the (gitignored) assets folder and is OPTIONAL by decision: a missing
// file prints a warning naming the expected path and the document renders without it --
// silence is the one outcome this module never produces.

'use strict';

const fs = require('fs');
const path = require('path');
const {
  Document, Paragraph, TextRun, Table, TableRow, TableCell, ImageRun, Header, Footer,
  AlignmentType, HeadingLevel, BorderStyle, WidthType, PageBreak, PageNumber, LevelFormat,
  TableOfContents, TabStopType, LineRuleType, HorizontalPositionRelativeFrom,
  HorizontalPositionAlign, VerticalPositionRelativeFrom, TextWrappingType, Tab
} = require('docx');

// ── Template constants (source: the EASI template) ──────────────────────────
const BRAND = Object.freeze({
  FONT:         'Axiforma',           // theme minor font (body)
  FONT_HEADING: 'Axiforma SemiBold',  // theme major font (Title, headings)
  TEXT:         '120C3A',             // theme text1 / dk1
  ACCENT:       '412888',             // theme accent1 -- the only colour used on figures
  HYPERLINK:    'FFA086',             // theme hlink
  BODY_SIZE:    20,                   // 10pt, half-points
  LANGUAGE:     'en-GB',
  PAGE:         { width: 11906, height: 16838 },     // A4 in twips
  MARGIN:       1417,                                  // 2.5 cm all round
  HEADER_FOOTER_MARGIN: 708,
  CONTENT_WIDTH: 11906 - 2 * 1417,                     // 9072 twips, also the template's right tab stop
  DEFAULT_TAB_STOP: 708,
  CREATOR:      'EASI'
});

const HEADINGS_REF = 'easi-headings';
const BULLETS_REF  = 'easi-bullets';

// The three pictures, by the names the template itself gives them, with the anchored
// geometry of each (EMU). 9525 EMU = 1 px is docx-js's conversion; the extents are
// handed over in px so the library lands within one EMU of the template.
const ASSET_NAMES = Object.freeze({
  headerAllPages:  'header-allpages.jpg',
  headerFrontPage: 'header-frontpage.jpg',
  footerFrontPage: 'footer-frontpage.jpg'
});

const EMU_PER_PX = 9525;
// zIndex is the template's own relativeHeight for each picture, so the three pieces keep
// their stacking order and never fall back on a library default.
const ARTWORK = Object.freeze({
  headerAllPages: {
    cx: 7574999, cy: 899999,
    horizontal: { relative: HorizontalPositionRelativeFrom.PAGE, align: HorizontalPositionAlign.LEFT },
    verticalOffset: -449580,
    zIndex: 251660288,
    alt: 'EASI logo strip'
  },
  headerFrontPage: {
    cx: 7574999, cy: 899999,
    horizontal: { relative: HorizontalPositionRelativeFrom.COLUMN, offset: -880745 },
    verticalOffset: -449580,
    zIndex: 251658240,
    alt: 'EASI colour bar'
  },
  footerFrontPage: {
    cx: 7581600, cy: 3045508,
    horizontal: { relative: HorizontalPositionRelativeFrom.PAGE, align: HorizontalPositionAlign.LEFT },
    verticalOffset: -2411730,
    zIndex: 251659264,
    alt: 'EASI watermark'
  }
});

// Longest consultant name or role the cover will carry (the identity file is local
// configuration, not report data, but it goes through the same cap discipline).
const MAX_IDENTITY_TEXT = 200;

// ── CLI ─────────────────────────────────────────────────────────────────────
// Shared flag vocabulary. --cover keeps its historical meaning for the PowerShell
// wrappers (-LogoPath) and now overrides the first-page watermark, the largest brand piece.
/**
 * Parses the generator CLI: positional input/output paths plus the shared flags.
 * @param {string[]} argv Arguments after the script name.
 * @param {string} rootDir The repository root (both CLIs pass path.resolve(__dirname, '..')); assets/ and LOA-Engagement.json default to it.
 * @returns {{inputPath: string, outputPath: string, assetsDir: string, engagementPath: string, overrides: Object<string,string>}}
 */
function parseCli(argv, rootDir) {
  const out = {
    inputPath: argv[0],
    outputPath: argv[1],
    assetsDir: path.join(rootDir, 'assets'),
    engagementPath: path.join(rootDir, 'LOA-Engagement.json'),
    overrides: {}
  };
  for (let i = 2; i < argv.length; i++) {
    const next = argv[i + 1];
    if (!next) continue;
    switch (argv[i]) {
      case '--assets':       out.assetsDir = next; i++; break;
      case '--engagement':   out.engagementPath = next; i++; break;
      case '--cover':        out.overrides.footerFrontPage = next; i++; break;
      case '--cover-header': out.overrides.headerFrontPage = next; i++; break;
      case '--header':       out.overrides.headerAllPages = next; i++; break;
      default: break;
    }
  }
  return out;
}

// Pixel size of a PNG or JPEG (baseline or progressive) from its header bytes; null for
// anything else. Dependency-free on purpose (the repo ships no image library).
/**
 * Reads the pixel size of a PNG or JPEG (baseline or progressive) from its header bytes.
 * @param {Buffer} buf Image bytes.
 * @returns {{width: number, height: number}|null} null when the bytes are not a PNG/JPEG.
 */
function imageDimensions(buf) {
  if (buf.length >= 24 && buf.readUInt32BE(0) === 0x89504e47 && buf.toString('ascii', 12, 16) === 'IHDR') {
    return { width: buf.readUInt32BE(16), height: buf.readUInt32BE(20) };
  }
  if (buf.length >= 4 && buf[0] === 0xff && buf[1] === 0xd8) {
    let i = 2;
    while (i + 9 < buf.length) {
      if (buf[i] !== 0xff) { i++; continue; }
      const marker = buf[i + 1];
      if (marker === 0xd8 || (marker >= 0xd0 && marker <= 0xd7) || marker === 0x01 || marker === 0xff) { i += 2; continue; }
      const len = buf.readUInt16BE(i + 2);
      const isStartOfFrame = marker >= 0xc0 && marker <= 0xcf && marker !== 0xc4 && marker !== 0xc8 && marker !== 0xcc;
      if (isStartOfFrame) return { height: buf.readUInt16BE(i + 5), width: buf.readUInt16BE(i + 7) };
      if (marker === 0xd9 || marker === 0xda) break;
      i += 2 + len;
    }
  }
  return null;
}

// Resolves and READS the three artwork pieces. A file that is missing or cannot be read is
// reported on stderr with the exact path that was looked for and yields null, so the
// document still renders -- an unreadable override must not abort the deliverable.
/**
 * Resolves and reads the three artwork pieces; a missing or unreadable file warns and yields null.
 * @param {{assetsDir: string, overrides?: Object<string,string>, warn?: function(string): void}} options
 * @returns {Object<string, {path: string, data: Buffer, dimensions: ({width: number, height: number}|null)}|null>}
 */
function resolveAssets({ assetsDir, overrides = {}, warn = (m) => console.warn(m) }) {
  const resolved = {};
  for (const key of Object.keys(ASSET_NAMES)) {
    const candidate = overrides[key] || path.join(assetsDir, ASSET_NAMES[key]);
    let data = null;
    try {
      if (!fs.existsSync(candidate)) throw new Error('not found');
      data = fs.readFileSync(candidate);
    } catch (err) {
      resolved[key] = null;
      const cause = err.message === 'not found' ? 'not found' : `not readable (${err.message})`;
      warn(`[docx-brand] WARNING: brand image ${cause}: ${candidate} -- the document renders without it (expected file name: ${ASSET_NAMES[key]})`);
      continue;
    }
    resolved[key] = { path: candidate, data, dimensions: imageDimensions(data) };
  }
  return resolved;
}

// The consultant identity on the cover comes from the optional, gitignored
// LOA-Engagement.json (ConsultantName, and ConsultantRole beneath it). No name -> null and
// the cover names EASI alone; a role is never printed without a name above it.
/**
 * Reads the consultant identity (name required, role optional) from the engagement file.
 * @param {string} engagementPath Path to LOA-Engagement.json.
 * @returns {{name: string, role: string}|null} null when absent, unreadable, or without a name.
 */
function readIdentity(engagementPath) {
  try {
    if (!engagementPath || !fs.existsSync(engagementPath)) return null;
    const j = JSON.parse(fs.readFileSync(engagementPath, 'utf8'));
    if (j === null || typeof j !== 'object' || Array.isArray(j)) return null;
    const clean = v => (typeof v === 'string' ? v.trim().slice(0, MAX_IDENTITY_TEXT) : '');
    const name = clean(j.ConsultantName);
    if (!name) return null;
    return { name, role: clean(j.ConsultantRole) };
  } catch (err) {
    console.warn(`[docx-brand] WARNING: could not read ${engagementPath}: ${err.message} -- the cover names EASI alone`);
    return null;
  }
}

// Derive the docx ImageRun `type` from the actual file extension -- a .png declared as
// image/jpeg renders broken in strict OOXML consumers.
/**
 * Derives the docx image type from a file's extension.
 * @param {string} imagePath
 * @returns {'png'|'jpg'}
 */
function imageType(imagePath) {
  return path.extname(imagePath).toLowerCase() === '.png' ? 'png' : 'jpg';
}

// ── Styles ──────────────────────────────────────────────────────────────────
const singleSpaced = { after: 0, line: 240, lineRule: LineRuleType.AUTO };

// The heading numbering (1 / 1.1 / 1.1.1) is attached to each heading PARAGRAPH by
// heading() below rather than to the style: a numbering reference inside a style makes
// docx-js emit a stray <w:pStyle> element into the style definition, which is not what
// the template carries and not something Word should have to ignore.
/**
 * Builds one heading style definition (font, size, keep-with-next, spacing, indent, outline level).
 * @param {number} size Half-points.
 * @param {number} level Outline level (0-based).
 * @param {{left: number, hanging: number}|undefined} indent
 * @returns {Object} docx-js paragraph style options.
 */
function headingStyle(size, level, indent) {
  return {
    run: { font: BRAND.FONT_HEADING, bold: true, size },
    paragraph: {
      keepNext: true, keepLines: true,
      spacing: level === 0 ? { before: 240, after: 120 } : { before: 40, after: 120 },
      indent,
      outlineLevel: level
    }
  };
}

/**
 * The template's style set: document defaults, Title, Heading 1-3, List Paragraph, Hyperlink, TOC and Header/Footer styles.
 * @returns {Object} docx-js styles options.
 */
function documentStyles() {
  return {
    default: {
      document: {
        run: { font: BRAND.FONT, size: BRAND.BODY_SIZE, color: BRAND.TEXT, language: { value: BRAND.LANGUAGE } },
        paragraph: { spacing: { after: 160, line: 259, lineRule: LineRuleType.AUTO } }
      },
      title: {
        run: { font: BRAND.FONT_HEADING, bold: true, size: 56, characterSpacing: -10, kern: 28 },
        paragraph: { alignment: AlignmentType.CENTER, spacing: singleSpaced, contextualSpacing: true }
      },
      heading1: headingStyle(32, 0, { left: 431, hanging: 431 }),
      heading2: headingStyle(26, 1, { left: 578, hanging: 578 }),
      heading3: headingStyle(24, 2, undefined),
      listParagraph: { paragraph: { indent: { left: 720 }, contextualSpacing: true } },
      hyperlink: { run: { color: BRAND.HYPERLINK, underline: {} } }
    },
    paragraphStyles: [
      { id: 'TOCHeading', name: 'TOC Heading', basedOn: 'Heading1', next: 'Normal',
        paragraph: { numbering: false, outlineLevel: 9 } },
      { id: 'TOC1', name: 'toc 1', basedOn: 'Normal', next: 'Normal', paragraph: { spacing: { after: 100 } } },
      { id: 'TOC2', name: 'toc 2', basedOn: 'Normal', next: 'Normal', paragraph: { spacing: { after: 100 }, indent: { left: 220 } } },
      { id: 'TOC3', name: 'toc 3', basedOn: 'Normal', next: 'Normal', paragraph: { spacing: { after: 100 }, indent: { left: 400 } } },
      // The template's Header/Footer styles carry a centre tab at 4536 and a right tab at
      // 9072. The typed style API exposes only the right tab; the centre tab is set on the
      // footer paragraph itself (see footers()), which renders identically.
      { id: 'Header', name: 'header', basedOn: 'Normal', paragraph: { spacing: singleSpaced, rightTabStop: 9072 } },
      { id: 'Footer', name: 'footer', basedOn: 'Normal', paragraph: { spacing: singleSpaced, rightTabStop: 9072 } }
    ]
  };
}

/**
 * The template's numbering definitions: the decimal heading ladder and the dash bullet.
 * @returns {Object} docx-js numbering options.
 */
function numberingConfig() {
  return {
    config: [
      { reference: HEADINGS_REF, levels: [
        { level: 0, format: LevelFormat.DECIMAL, text: '%1',       alignment: AlignmentType.LEFT, style: { paragraph: { indent: { left: 432, hanging: 432 } } } },
        { level: 1, format: LevelFormat.DECIMAL, text: '%1.%2',    alignment: AlignmentType.LEFT, style: { paragraph: { indent: { left: 576, hanging: 576 } } } },
        { level: 2, format: LevelFormat.DECIMAL, text: '%1.%2.%3', alignment: AlignmentType.LEFT, style: { paragraph: { indent: { left: 720, hanging: 720 } } } }
      ] },
      { reference: BULLETS_REF, levels: [
        { level: 0, format: LevelFormat.BULLET, text: '-', alignment: AlignmentType.LEFT,
          style: { run: { font: BRAND.FONT }, paragraph: { indent: { left: 720, hanging: 360 } } } },
        { level: 1, format: LevelFormat.BULLET, text: 'o', alignment: AlignmentType.LEFT,
          style: { run: { font: 'Courier New' }, paragraph: { indent: { left: 1440, hanging: 360 } } } }
      ] }
    ]
  };
}

/**
 * A4 page, template margins and a distinct first page.
 * @returns {Object} docx-js section properties.
 */
function sectionProperties() {
  const m = BRAND.MARGIN;
  return {
    page: {
      size: { width: BRAND.PAGE.width, height: BRAND.PAGE.height },
      margin: { top: m, right: m, bottom: m, left: m, header: BRAND.HEADER_FOOTER_MARGIN, footer: BRAND.HEADER_FOOTER_MARGIN, gutter: 0 }
    },
    titlePage: true
  };
}

// ── Runs and paragraphs ─────────────────────────────────────────────────────
// Only the properties actually given reach the run, so everything else inherits the
// template defaults (Axiforma 10pt in the text colour).
/**
 * A text run carrying only the properties given, so everything else inherits the template defaults.
 * @param {*} str Text (coerced to string).
 * @param {{bold?: boolean, italics?: boolean, size?: number, color?: string, break?: number}} [opts]
 * @returns {TextRun}
 */
function text(str, opts = {}) {
  const o = { text: String(str ?? '') };
  if (opts.bold)    o.bold = true;
  if (opts.italics) o.italics = true;
  if (opts.size)    o.size = opts.size;
  if (opts.color)   o.color = opts.color;
  if (opts.break)   o.break = opts.break;
  return new TextRun(o);
}

/**
 * Normalises content to an array of runs.
 * @param {string|Array} content A string or an array of runs.
 * @param {Object} [opts] Run options applied when content is a string.
 * @returns {Array}
 */
function runsOf(content, opts = {}) {
  if (Array.isArray(content)) return content;
  return [text(content, opts)];
}

/**
 * A body paragraph.
 * @param {string|Array} content
 * @param {{align?: string, after?: number, bold?: boolean, italics?: boolean}} [opts]
 * @returns {Paragraph}
 */
function para(content, opts = {}) {
  const o = { children: runsOf(content, opts) };
  if (opts.keepNext) o.keepNext = true;
  if (opts.align) o.alignment = opts.align;
  if (opts.after !== undefined) o.spacing = { after: opts.after };
  return new Paragraph(o);
}

const emptyPara = () => new Paragraph({ children: [] });
const pageBreak = () => new Paragraph({ children: [new PageBreak()] });

// Headings rely on the style for font, size and colour (which is also what the Table of
// Contents requires) and carry the template's decimal numbering at their outline level.
const HEADING_NUMBER_LEVEL = Object.freeze({
  [HeadingLevel.HEADING_1]: 0,
  [HeadingLevel.HEADING_2]: 1,
  [HeadingLevel.HEADING_3]: 2
});

/**
 * A heading paragraph on the template style, numbered at its outline level.
 * @param {string} str
 * @param {string} [level] A HeadingLevel value; defaults to Heading 1.
 * @returns {Paragraph}
 */
function heading(str, level = HeadingLevel.HEADING_1) {
  const o = { heading: level, children: [text(str)] };
  const numberLevel = HEADING_NUMBER_LEVEL[level];
  if (numberLevel !== undefined) o.numbering = { reference: HEADINGS_REF, level: numberLevel };
  return new Paragraph(o);
}

/**
 * A dash-bullet list paragraph.
 * @param {string|Array} content
 * @param {number} [level] Bullet level (0 or 1).
 * @returns {Paragraph}
 */
function bullet(content, level = 0, keepNext = false) {
  return new Paragraph({
    style: 'ListParagraph', keepNext,
    numbering: { reference: BULLETS_REF, level },
    children: runsOf(content)
  });
}

// ── Tables (the template's Table Grid: 0.5pt automatic-colour lines, bold first row) ──
const GRID_LINE = { style: BorderStyle.SINGLE, size: 4, space: 0, color: 'auto' };
const GRID = { top: GRID_LINE, bottom: GRID_LINE, left: GRID_LINE, right: GRID_LINE, insideHorizontal: GRID_LINE, insideVertical: GRID_LINE };
const NO_LINE = { style: BorderStyle.NONE, size: 0, color: 'auto' };
const NO_GRID = { top: NO_LINE, bottom: NO_LINE, left: NO_LINE, right: NO_LINE, insideHorizontal: NO_LINE, insideVertical: NO_LINE };
const CELL_MARGINS = { top: 0, bottom: 0, left: 108, right: 108 };

// Column widths are given as proportions and scaled to the template's content width, so a
// table written for another page geometry still spans the text block exactly.
/**
 * Scales column proportions to the template's content width; degenerate input yields equal columns.
 * @param {number[]} widths Proportions (any unit).
 * @returns {number[]} Twips summing exactly to the content width.
 */
function fitWidths(widths) {
  if (!Array.isArray(widths) || widths.length === 0) return [BRAND.CONTENT_WIDTH];
  const total = widths.reduce((a, b) => a + (Number.isFinite(b) && b > 0 ? b : 0), 0);
  // No usable proportions (all zero or non-numeric): equal columns rather than NaN widths.
  const proportions = total > 0 ? widths.map(w => (Number.isFinite(w) && w > 0 ? w : 0)) : widths.map(() => 1);
  const sum = proportions.reduce((a, b) => a + b, 0);
  const scaled = proportions.map(w => Math.floor(w * BRAND.CONTENT_WIDTH / sum));
  scaled[scaled.length - 1] += BRAND.CONTENT_WIDTH - scaled.reduce((a, b) => a + b, 0);
  return scaled;
}

/**
 * A single-spaced cell paragraph.
 * @param {string|Array} content
 * @param {{bold?: boolean, align?: string}} [opts]
 * @returns {Paragraph}
 */
function cellPara(content, opts = {}) {
  const o = { spacing: singleSpaced, children: runsOf(content, opts) };
  if (opts.keepNext) o.keepNext = true;
  if (opts.align) o.alignment = opts.align;
  return new Paragraph(o);
}

// Borders come from the table (the template's grid lives on the table style), so a cell
// carries only its width, padding and content.
/**
 * A table cell (borders come from the table).
 * @param {string|Array|Paragraph[]} content Text, runs, or ready paragraphs.
 * @param {{width: number, bold?: boolean, align?: string, margins?: Object}} opts
 * @returns {TableCell}
 */
function cell(content, opts = {}) {
  return new TableCell({
    width: { size: opts.width, type: WidthType.DXA },
    margins: opts.margins || CELL_MARGINS,
    children: Array.isArray(content) && content.length > 0 && content[0] instanceof Paragraph
      ? content
      : [cellPara(content, { bold: opts.bold, align: opts.align })]
  });
}

/**
 * A header-plus-rows table in the template grid.
 * @param {string[]} headers
 * @param {Array<Array>} rows
 * @param {number[]} widths Column proportions.
 * @returns {Table}
 */
function gridTable(headers, rows, widths) {
  const w = fitWidths(widths);
  return new Table({
    width: { size: BRAND.CONTENT_WIDTH, type: WidthType.DXA },
    borders: GRID,
    columnWidths: w,
    rows: [
      new TableRow({ tableHeader: true, children: headers.map((h, i) => cell(h, { width: w[i], bold: true })) }),
      ...rows.map(row => new TableRow({ children: row.map((v, i) => cell(v, { width: w[i] })) }))
    ]
  });
}

/**
 * A two-column key/value table in the template grid, keys bold.
 * @param {Array<[string, *]>} items
 * @param {number} [labelWidth]
 * @param {number} [valueWidth]
 * @returns {Table}
 */
function kvTable(items, labelWidth = 5500, valueWidth = 3860) {
  const w = fitWidths([labelWidth, valueWidth]);
  return new Table({
    width: { size: BRAND.CONTENT_WIDTH, type: WidthType.DXA },
    borders: GRID,
    columnWidths: w,
    rows: items.map(([k, v]) => new TableRow({
      children: [cell(k, { width: w[0], bold: true }), cell(v, { width: w[1] })]
    }))
  });
}

// A row of bordered boxes for headline figures (the template has no tinted tile, so a
// figure box is a grid cell with generous padding; the figure itself is bold accent).
/**
 * A row of bordered boxes for headline figures.
 * @param {Paragraph[][]} cells One array of paragraphs per box.
 * @returns {Table}
 */
function calloutTable(cells) {
  const w = fitWidths(cells.map(() => 1));
  return new Table({
    width: { size: BRAND.CONTENT_WIDTH, type: WidthType.DXA },
    borders: GRID,
    columnWidths: w,
    rows: [new TableRow({
      children: cells.map((paragraphs, i) => cell(paragraphs, { width: w[i], margins: { top: 120, bottom: 120, left: 160, right: 160 } }))
    })]
  });
}

// ── Cover and Table of Contents ─────────────────────────────────────────────
// The template cover: Title, centred lines, the identity block (a borderless two-column
// table: EASI, consultant name, consultant role), then the classification line.
/**
 * The cover's borderless identity block (the consultancy, then the consultant's name and role).
 * @param {{name: string, role: string}|null} identity
 * @returns {Table}
 */
function identityTable(identity) {
  const runs = [text('EASI')];
  if (identity && identity.name) runs.push(text(identity.name, { break: 1 }));
  if (identity && identity.role) runs.push(text(identity.role, { break: 1 }));
  const margins = { top: 0, bottom: 0, left: 70, right: 70 };
  return new Table({
    width: { size: BRAND.CONTENT_WIDTH, type: WidthType.DXA },
    borders: NO_GRID,
    columnWidths: [4542, 4530],
    rows: [new TableRow({ children: [
      new TableCell({ width: { size: 4542, type: WidthType.DXA }, margins, children: [new Paragraph({ children: runs })] }),
      new TableCell({ width: { size: 4530, type: WidthType.DXA }, margins, children: [emptyPara()] })
    ] })]
  });
}

/**
 * The template cover: Title, centred lines, identity block, classification line, page break.
 * @param {{title: string, lines?: Array, identity?: Object|null, classification?: string}} options
 * @returns {Array} Paragraphs and the identity table.
 */
function coverPage({ title, lines = [], identity = null, classification = 'Confidential' }) {
  const out = [];
  out.push(new Paragraph({ heading: HeadingLevel.TITLE, children: [text(title)] }));
  out.push(new Paragraph({ heading: HeadingLevel.TITLE, children: [] }));
  for (const line of lines) {
    out.push(new Paragraph({ alignment: AlignmentType.CENTER, children: runsOf(line) }));
  }
  out.push(emptyPara(), emptyPara());
  out.push(identityTable(identity));
  out.push(emptyPara());
  out.push(para(`Classification: ${classification}.`));
  out.push(pageBreak());
  return out;
}

// The Table of Contents gets its own page: our documents run to ten pages and more, and
// the first-page watermark occupies the bottom third of page one. Word fills the field on
// first open (features.updateFields), as it does for any generated TOC.
/**
 * The Table of Contents page (heading, field, page break).
 * @returns {Array}
 */
function tocPage() {
  return [
    new Paragraph({ style: 'TOCHeading', children: [text('Table of Contents')] }),
    new TableOfContents('Table of Contents', { hyperlink: true, headingStyleRange: '1-3' }),
    pageBreak()
  ];
}

// ── Headers and footers ─────────────────────────────────────────────────────
// The slot geometry is the template's. An image of another shape (an override handed in
// through --cover / -LogoPath) is fitted to the slot WIDTH at its own aspect ratio, with
// its bottom edge kept where the template's picture ends, so it is never stretched; the
// fit is reported so the caller knows the slot was not filled as designed.
/**
 * Fits an image to its slot: template geometry when the shape matches, else slot width at the image's own aspect ratio with the bottom edge kept.
 * @param {{path: string, data: Buffer, dimensions: Object|null}} asset
 * @param {Object} spec The slot spec from ARTWORK.
 * @param {function(string): void} warn
 * @returns {{cx: number, cy: number, verticalOffset: number}} EMU.
 */
function artworkGeometry(asset, spec, warn) {
  const dims = asset.dimensions;
  if (!dims || dims.width <= 0 || dims.height <= 0) return { cx: spec.cx, cy: spec.cy, verticalOffset: spec.verticalOffset };
  const slotRatio = spec.cx / spec.cy;
  const imageRatio = dims.width / dims.height;
  if (Math.abs(imageRatio - slotRatio) / slotRatio < 0.02) return { cx: spec.cx, cy: spec.cy, verticalOffset: spec.verticalOffset };
  const cy = Math.round(spec.cx / imageRatio);
  warn(`[docx-brand] NOTE: ${path.basename(asset.path)} is ${dims.width}x${dims.height} px, not the ${spec.alt} slot's proportions -- fitted to the slot width at its own aspect ratio, bottom edge kept in place`);
  return { cx: spec.cx, cy, verticalOffset: spec.verticalOffset + (spec.cy - cy) };
}

/**
 * A floating image run anchored as the template anchors it.
 * @param {Object} asset A resolved asset.
 * @param {Object} spec The slot spec from ARTWORK.
 * @param {function(string): void} warn
 * @returns {ImageRun}
 */
function artworkRun(asset, spec, warn) {
  const g = artworkGeometry(asset, spec, warn);
  return new ImageRun({
    type: imageType(asset.path),
    data: asset.data,
    transformation: { width: g.cx / EMU_PER_PX, height: g.cy / EMU_PER_PX },
    altText: { title: spec.alt, description: spec.alt, name: path.basename(asset.path) },
    floating: {
      horizontalPosition: spec.horizontal,
      verticalPosition: { relative: VerticalPositionRelativeFrom.PARAGRAPH, offset: g.verticalOffset },
      wrap: { type: TextWrappingType.NONE },
      allowOverlap: true,
      layoutInCell: true,
      behindDocument: false,
      zIndex: spec.zIndex
    }
  });
}

/**
 * A header/footer paragraph carrying the artwork, or empty when the asset is missing.
 * @param {string} style Paragraph style id.
 * @param {Object|null} asset
 * @param {Object} spec
 * @param {string} [align]
 * @param {function(string): void} [warn]
 * @returns {Paragraph}
 */
function artworkParagraph(style, asset, spec, align, warn) {
  const o = { style, children: asset ? [artworkRun(asset, spec, warn)] : [] };
  if (align) o.alignment = align;
  return new Paragraph(o);
}

/**
 * The template's headers and footers: artwork on the first page, logo strip and page/date footer after it.
 * @param {{assets: Object, footerDate: string, warn?: function(string): void}} options
 * @returns {{headers: Object, footers: Object}}
 */
function headersAndFooters({ assets, footerDate, warn = (m) => console.warn(m) }) {
  const dateRuns = footerDate ? [new Tab(), String(footerDate)] : [new Tab()];
  return {
    headers: {
      default: new Header({ children: [artworkParagraph('Header', assets.headerAllPages, ARTWORK.headerAllPages, AlignmentType.CENTER, warn)] }),
      first:   new Header({ children: [artworkParagraph('Header', assets.headerFrontPage, ARTWORK.headerFrontPage, undefined, warn)] })
    },
    footers: {
      default: new Footer({ children: [new Paragraph({
        style: 'Footer',
        tabStops: [{ type: TabStopType.CENTER, position: 4536 }, { type: TabStopType.RIGHT, position: 9072 }],
        children: [
          new TextRun({ children: [PageNumber.CURRENT] }),
          new TextRun({ text: '/ ' }),
          new TextRun({ children: [PageNumber.TOTAL_PAGES] }),
          new TextRun({ children: [...dateRuns, new Tab()] })
        ]
      })] }),
      first: new Footer({ children: [artworkParagraph('Footer', assets.footerFrontPage, ARTWORK.footerFrontPage, undefined, warn)] })
    }
  };
}

// ── Document ────────────────────────────────────────────────────────────────
// Document properties name the consultant (or EASI) as author and last editor -- a
// library placeholder there would read as a generated file. Word's own refresh
// (modules/DocxFinalize.psm1) then rewrites these as it would for any document.
/**
 * Assembles the document with the template styles, numbering, geometry, chrome and properties.
 * @param {{children: Array, assets: Object, footerDate: string, title?: string, subject?: string, author?: string}} options
 * @returns {Document}
 */
function createDocument({ children, assets, footerDate, title, subject, author }) {
  const person = (author && String(author).trim()) || BRAND.CREATOR;
  return new Document({
    creator: person,
    lastModifiedBy: person,
    title, subject,
    styles: documentStyles(),
    numbering: numberingConfig(),
    // Word fills the Table of Contents when the document is first opened; the wrappers'
    // Word refresh does it beforehand where Word is available, so the prompt never shows.
    features: { updateFields: true },
    defaultTabStop: BRAND.DEFAULT_TAB_STOP,
    sections: [{
      properties: sectionProperties(),
      ...headersAndFooters({ assets, footerDate }),
      children
    }]
  });
}

// English-language customer reports use the same date and amount conventions as the dashboard.
function reportDate(value) {
  const match = /^(\d{2})\/(\d{2})\/(\d{4})$/.exec(value) || /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
  if (!match) return value;
  const [, a, m, b] = match;
  const [day, year] = a.length === 4 ? [b, a] : [a, b];
  const month = 'Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split(' ')[Number(m)-1];
  return month ? [day,month,year].join(' ') : value;
}

function reportText(value) {
  return reportMoney(value).replace(/\bSKU(?:s\b|\(s\))/gi, 'licenses').replace(/\bSKU\b/g, 'license')
    .replace(/ -- /g, ' — ');
}

function reportMoney(value, exact = false) {
  return String(value ?? '').replace(/€(\d{1,3}(?:[.,\u00a0\u202f]\d{3})+|\d+)(?:[.,](\d{2}))?(?!\d|[.,]\d)/g,
      (price, units, cents, offset, source) => {
        const monthly = /^\s*(?:\/(?:user\/)?mo|(?:per|a|each) month|monthly)/i.test(source.slice(offset+price.length)) ||
            /\bmonthly (?:cost|price|rate)(?: is|:)?\s*$/i.test(source.slice(0,offset));
        const digits = (monthly || exact) && cents ? 2 : 0;
        return '€' + Number(units.replace(/\D/g, '') + '.' + (cents || '00'))
          .toLocaleString('de-DE', {minimumFractionDigits: digits, maximumFractionDigits: digits});
      });
}

// The original July reports used a text-only cover, Axiforma and lightly
// shaded tables. Share content with the current template, including all
// disclosures, but leave the page design independent of the installed assets.
function classicTemplate() {
  const purple = '412888', grey = '6A6A8E', dark = '120C3A', font = 'Axiforma';
  const run = (value, opts = {}) => new TextRun({
    text: String(value ?? ''), font, color: dark, size: 20, ...opts
  });
  const paragraph = (value, opts = {}) => new Paragraph({
    spacing: { after: opts.after ?? 120 }, alignment: opts.align || AlignmentType.LEFT,
    keepNext: opts.keepNext, children: Array.isArray(value) ? value : [run(value, opts)]
  });
  const centered = (value, opts) => paragraph([run(value, opts)], { align: AlignmentType.CENTER });
  const title = (value, level = HeadingLevel.HEADING_1) => {
    const main = level === HeadingLevel.HEADING_1;
    return new Paragraph({ heading: level, keepNext: true, spacing: { before: main ? 360 : 240, after: 120 },
      children: [run(value, { bold: true, color: purple, size: main ? 28 : 24 })] });
  };
  const cellText = (value, opts = {}) => paragraph(value, { size: 18, color: grey, ...opts });
  function table(rows, proportions, type) {
    const widths = proportions.map(w => Math.round(w * 9360 / proportions.reduce((a,b) => a+b, 0)));
    widths[0] += 9360 - widths.reduce((a,b) => a+b, 0);
    const line = { style: BorderStyle.SINGLE, size: 1, color: 'CCCCCC' };
    const boxes = type === 'boxes';
    return new Table({
      width: { size: 9360, type: WidthType.DXA }, columnWidths: widths,
      rows: rows.map((row, i) => {
        const header = type === 'grid' && i === 0;
        return new TableRow({ tableHeader: header, cantSplit: true, children: row.map((v, j) => {
          const label = header || (type === 'pairs' && j === 0);
          const fill = boxes ? (row.length === 1 ? 'FFF0EB' : 'E8E0F5') : label ? 'F3F0FA' : null;
          return new TableCell({
            borders: { top: line, bottom: line, left: line, right: line },
            width: { size: widths[j], type: WidthType.DXA },
            shading: fill ? { fill, type: 'clear' } : undefined,
            margins: boxes ? { top: 120, bottom: 120, left: 140, right: 140 } :
              { top: 60, bottom: 60, left: 100, right: 100 },
            children: Array.isArray(v) ? v : [cellText(v, { bold: label, color: label ? purple : dark })]
          });
        }) });
      })
    });
  }
  function cover({ title: name, lines, classification }) {
    return [emptyPara(), emptyPara(), emptyPara(), centered('Microsoft 365', { size: 48, bold: true, color: purple }),
      centered(name, { size: 40, bold: true, color: purple }), emptyPara(), emptyPara(),
      ...lines.map(line => paragraph(line, { align: AlignmentType.CENTER })),
      emptyPara(), emptyPara(), centered(classification, { size: 18, italics: true, color: 'D94070' }), pageBreak()];
  }
  function document({ children, author, subject, title: name }) {
    const footer = new Footer({ children: [new Paragraph({ alignment: AlignmentType.CENTER,
      children: [run('Confidential', { size: 14, color: grey, italics: true }),
        run('  |  Prepared by EASI  |  Page ', { size: 14, color: grey }),
        new TextRun({ children: [PageNumber.CURRENT], font, size: 14, color: grey })] })] });
    const person = (author && String(author).trim()) || BRAND.CREATOR;
    return new Document({ creator: person, lastModifiedBy: person, subject, title: name,
      styles: { default: { document: { run: { font, color: dark, size: 20 } } } },
      sections: [{ properties: { page: { size: { width: 11906, height: 16838 },
        margin: { top: 1440, bottom: 1440, left: 1260, right: 1260 } } },
        footers: { default: footer }, children }] });
  }
  return { ...module.exports, coverLabel: { color: grey, size: 24 }, coverName: { size: 28 }, text: run, para: paragraph, heading: title,
    bullet: (v, level = 0, keepNext = false) => new Paragraph({ bullet: { level }, keepNext,
      spacing: { after: 60 }, children: Array.isArray(v) ? v : [run(v)] }),
    cellPara: cellText, gridTable: (h, rows, w) => table([h, ...rows], w, 'grid'),
    kvTable: (rows, a = 5500, b = 3860) => table(rows, [a,b], 'pairs'),
    calloutTable: cells => table([cells], cells.map(() => 1), 'boxes'),
    coverPage: cover, tocPage: () => [], resolveAssets: () => ({}), createDocument: document };
}

// A payload without a style is a normal LOA run. Only the Current design
// uses the newer artwork, numbered headings and contents page.
function forReport(data) {
  const style = data?.wordStyle ?? data?.reportView?.WordStyle ?? 'Classic';
  return String(style).toLowerCase() === 'current' ? module.exports : classicTemplate();
}

module.exports = {
  forReport, classicTemplate, reportDate, reportText, reportMoney,
  BRAND, ASSET_NAMES, ARTWORK,
  parseCli, resolveAssets, readIdentity, imageType, imageDimensions,
  documentStyles, numberingConfig, sectionProperties, headersAndFooters, createDocument,
  text, para, emptyPara, pageBreak, heading, bullet,
  gridTable, kvTable, calloutTable, cellPara, fitWidths,
  coverPage, tocPage
};
