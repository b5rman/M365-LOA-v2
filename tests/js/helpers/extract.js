// extract.js -- pulls pure functions out of the two generator CLIs so they can
// be unit-tested.
//
// WHY NOT require(): generate-report.js and remediation-doc.js are CLIs that do
// their work at import time. Requiring either one parses argv, and with no
// arguments hits `process.exit(1)` before a single helper is reachable. Neither
// file exports anything.
//
// So these tests follow the convention already established on the PowerShell
// side in tests/SummaryEngine.Tests.ps1 / tests/AssessmentDoc.Tests.ps1: locate
// the real, currently-shipped block in the source file by literal anchors
// (indexOf substring search, never a regex -- these sources are CRLF), then
// compile and execute THAT text. The behaviour under test is the shipped
// behaviour, not a hand-copied stand-in that could silently drift from it.
//
// Every extractor throws on failure rather than returning empty. A refactor that
// moves or renames one of these functions makes the suite fail loudly instead of
// passing vacuously against nothing.

const fs = require('fs');
const path = require('path');

const REPO_ROOT = path.resolve(__dirname, '..', '..', '..');
const GENERATOR_DIR = path.join(REPO_ROOT, 'report');

function readSource(fileName) {
  const p = path.join(GENERATOR_DIR, fileName);
  const src = fs.readFileSync(p, 'utf8');
  if (!src.trim()) throw new Error(`source file is empty: ${p}`);
  return src;
}

function countOccurrences(haystack, needle) {
  return haystack.split(needle).length - 1;
}

/**
 * Slice the source between two literal anchors (start inclusive, end exclusive).
 * Both anchors must occur exactly once, so an ambiguous anchor fails loudly
 * instead of silently grabbing the wrong block.
 */
function sliceBetween(src, startAnchor, endAnchor, label) {
  const pairs = [['start', startAnchor], ['end', endAnchor]];
  for (const pair of pairs) {
    const which = pair[0];
    const anchor = pair[1];
    const n = countOccurrences(src, anchor);
    if (n === 0) throw new Error(`${label}: ${which} anchor not found: ${JSON.stringify(anchor)}`);
    if (n > 1) throw new Error(`${label}: ${which} anchor is ambiguous (${n} occurrences): ${JSON.stringify(anchor)}`);
  }
  const start = src.indexOf(startAnchor);
  const end = src.indexOf(endAnchor, start + startAnchor.length);
  if (end === -1) throw new Error(`${label}: end anchor does not follow start anchor`);
  const block = src.slice(start, end);
  if (!block.trim()) throw new Error(`${label}: extracted block is empty`);
  return block;
}

/**
 * Extract a top-level `function NAME(...) { ... }` declaration.
 * Relies on the repo's actual formatting: top-level declarations start at
 * column 0 and close with a `}` at column 0.
 */
function extractFunction(src, name, label) {
  const header = '\nfunction ' + name + '(';
  const idx = src.indexOf(header);
  if (idx === -1) throw new Error(`${label}: top-level "function ${name}(" not found`);
  if (src.indexOf(header, idx + 1) !== -1) {
    throw new Error(`${label}: "function ${name}(" declared more than once`);
  }
  const close = src.indexOf('\n}', idx + header.length);
  if (close === -1) throw new Error(`${label}: could not find closing brace for ${name}`);
  const body = src.slice(idx + 1, close + 2);
  if (!body.includes('{')) throw new Error(`${label}: extracted ${name} has no body`);
  return body;
}

/**
 * Extract a top-level single-line `const NAME ...` binding.
 * Literal substring search (no regex): these sources are CRLF, and a
 * string-built regex anchored with ^/$ does not behave the same as a literal
 * one against CRLF input.
 */
function extractConst(src, name, label) {
  const header = '\nconst ' + name + ' ';
  const idx = src.indexOf(header);
  if (idx === -1) throw new Error(`${label}: top-level "const ${name}" not found`);
  if (src.indexOf(header, idx + 1) !== -1) {
    throw new Error(`${label}: "const ${name}" declared more than once`);
  }
  const eol = src.indexOf('\n', idx + 1);
  let line = src.slice(idx + 1, eol === -1 ? src.length : eol);
  if (line.endsWith('\r')) line = line.slice(0, -1);
  if (!line.includes('=')) throw new Error(`${label}: extracted "const ${name}" has no initializer`);
  return line;
}

/**
 * Compile extracted source and return the named bindings.
 *
 * Deliberately `new Function` and NOT `vm.runInNewContext`: a vm context is a
 * separate realm, so arrays the extracted code creates there carry a different
 * Array.prototype and assert.deepStrictEqual rejects them against ordinary
 * test-realm arrays even when the contents are identical. Same-realm
 * compilation keeps those assertions meaningful.
 *
 * Trust boundary: `code` is only ever a slice of this repo's own committed
 * source files, read from disk by the test harness -- never user input, never
 * anything that crosses a network. This is the JS equivalent of the scriptblock
 * compilation tests/AssessmentDoc.Tests.ps1 already does on the PowerShell side.
 */
function compile(code, exportNames, label, extraGlobals = {}) {
  const globalNames = Object.keys(extraGlobals);
  const globalValues = globalNames.map((n) => extraGlobals[n]);
  const body = code + '\nreturn { ' + exportNames.join(', ') + ' };';

  let factory;
  try {
    factory = new Function('require', 'console', ...globalNames, body);
  } catch (err) {
    throw new Error(`${label}: extracted source failed to compile: ${err.message}`);
  }

  let out;
  try {
    out = factory(require, console, ...globalValues);
  } catch (err) {
    throw new Error(`${label}: extracted source failed to run: ${err.message}`);
  }

  for (const n of exportNames) {
    if (out[n] === undefined) throw new Error(`${label}: extracted binding "${n}" is undefined`);
  }
  return out;
}

module.exports = { readSource, sliceBetween, extractFunction, extractConst, compile, REPO_ROOT, GENERATOR_DIR };
