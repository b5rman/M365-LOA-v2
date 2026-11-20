// cli.js -- runs the two generator CLIs as real child processes against a
// throwaway temp directory.
//
// Both scripts do their work at import time, so a subprocess is the only way to
// exercise their end-to-end behaviour (argv handling, payload validation, exit
// codes, and the bytes that actually reach the customer's .docx). Runs take
// ~150ms each. Nothing is written inside the repo.

const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');
const { REPO_ROOT, GENERATOR_DIR } = require('./extract.js');

// PREFLIGHT: `docx` is a real prerequisite of both generators -- generate-report.js
// and remediation-doc.js each `require('docx')` at import time -- but it is installed
// from a gitignored package.json, so a fresh clone has no node_modules at all. Without
// this check every CLI test failed as an opaque `status 1` carrying a MODULE_NOT_FOUND
// stack in stderr, which is indistinguishable from a real regression in the generator.
// Resolve it once, here, and say exactly what is missing. The Pester wrapper
// (tests/JsSuite.Tests.ps1) runs the SAME check and SKIPS the suite rather than failing
// it, so the repo's gate stays runnable on a machine without the docx install.
function resolveDocx() {
  try {
    return require.resolve('docx', { paths: [REPO_ROOT] });
  } catch {
    return null;
  }
}

const DOCX_PATH = resolveDocx();
if (!DOCX_PATH) {
  throw new Error(
    'the "docx" package is not installed under ' + REPO_ROOT + ', so generate-report.js ' +
    'and remediation-doc.js cannot be run. Install it in the repo root: ' +
    'npm install --no-save docx@9.6.1'
  );
}

/** A generator run takes ~150ms; 60s means "this has hung", not "this is slow". */
const RUN_TIMEOUT_MS = 60000;
/** Generous, but bounded: an unbounded pipe can wedge the run instead of failing it. */
const MAX_OUTPUT_BYTES = 8 * 1024 * 1024;

const tempDirs = [];

function makeTempDir() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'loa-js-test-'));
  tempDirs.push(dir);
  return dir;
}

function cleanupTempDirs() {
  while (tempDirs.length) {
    const dir = tempDirs.pop();
    try {
      fs.rmSync(dir, { recursive: true, force: true });
    } catch {
      /* best effort -- a leaked temp dir must never fail a test run */
    }
  }
}

/**
 * Write `payload` as JSON and run `script` on it.
 * `payload` may be a string, in which case it is written verbatim (so a test can
 * feed deliberately malformed JSON).
 */
function runGenerator(script, payload, { args = [] } = {}) {
  const dir = makeTempDir();
  const inputPath = path.join(dir, 'input.json');
  const outputPath = path.join(dir, 'output.docx');
  fs.writeFileSync(
    inputPath,
    typeof payload === 'string' ? payload : JSON.stringify(payload),
    'utf8'
  );

  const res = spawnSync(
    process.execPath,
    [path.join(GENERATOR_DIR, script), inputPath, outputPath, ...args],
    { encoding: 'utf8', cwd: REPO_ROOT, timeout: RUN_TIMEOUT_MS, maxBuffer: MAX_OUTPUT_BYTES }
  );

  // A child that never started, was killed by the timeout, or died on a signal all
  // report `status === null`. Passing that straight through turned a hang or a spawn
  // failure into "expected 0, got null" with the cause thrown away -- res.error and
  // res.signal carry the only explanation there is, so read them.
  if (res.error) {
    const code = res.error.code || res.error.message;
    throw new Error(
      script + ' could not be run (' + code + ')' +
      (code === 'ETIMEDOUT'
        ? ' -- the child exceeded the ' + RUN_TIMEOUT_MS + 'ms test timeout'
        : '')
    );
  }
  if (res.signal) {
    throw new Error(script + ' was killed by signal ' + res.signal);
  }

  return {
    status: res.status,
    stdout: res.stdout || '',
    stderr: res.stderr || '',
    outputPath,
    outputExists: fs.existsSync(outputPath)
  };
}

const runReport = (payload, opts) => runGenerator('generate-report.js', payload, opts);
const runRemediationDoc = (payload, opts) => runGenerator('remediation-doc.js', payload, opts);

/** Smallest payload remediation-doc.js's validator accepts. Deliberately all-zero. */
function validRemediationPayload(overrides = {}) {
  return {
    plan: {
      Phases: [],
      ComplianceLane: [],
      Unplanned: [],
      TargetLicense: {},
      Totals: { SavingsEUR: 0, UserCount: 0, ComplianceCostEUR: 0 },
      ...overrides
    }
  };
}

module.exports = {
  makeTempDir,
  cleanupTempDirs,
  runReport,
  runRemediationDoc,
  validRemediationPayload
};
