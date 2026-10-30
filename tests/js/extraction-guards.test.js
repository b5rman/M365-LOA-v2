// extraction-guards.test.js -- non-vacuity net for the test harness itself.
//
// The unit suites work by slicing functions out of the two CLI sources by
// literal anchor. That technique has one failure mode worth more than any test
// it enables: if a rename or reformat makes an anchor stop matching, the suite
// could quietly stop testing anything real. So this file asserts that
//   (a) every function the suites depend on is still extractable AND callable,
//   (b) the extractors THROW on a miss instead of returning something empty,
//   (c) the docx reader really reads a document rather than returning ''.
//
// If this file fails, the other JS suites' results are not trustworthy.

const { test, describe, after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const {
  readSource,
  sliceBetween,
  extractFunction,
  extractConst,
  compile,
  REPO_ROOT,
  GENERATOR_DIR
} = require('./helpers/extract.js');
const zlib = require('zlib');
const {
  docxText,
  readZipEntry,
  zipEntryNames,
  partText,
  crc32,
  crc32Table
} = require('./helpers/docx.js');
const { runReport, makeTempDir, cleanupTempDirs } = require('./helpers/cli.js');

after(cleanupTempDirs);

// v0.9.208 moved imageType out of both generators into docx-brand.js, the shared
// house-template module. This map follows the code: each file is listed with the
// functions it actually declares.
const REQUIRED = {
  'generate-report.js': ['capText', 'asArray', 'asKvRows', 'tierAmountCell'],
  'remediation-doc.js': ['capText', 'asArray', 'num'],
  'docx-brand.js': ['imageType']
};

describe('the source files under test are present and non-trivial', () => {
  for (const file of Object.keys(REQUIRED)) {
    test(`${file} exists and has real content`, () => {
      const src = readSource(file);
      assert.ok(src.length > 5000, `${file} is suspiciously small (${src.length} bytes)`);
    });
  }
});

describe('every function the suites rely on is still extractable and callable', () => {
  for (const [file, names] of Object.entries(REQUIRED)) {
    const src = readSource(file);
    for (const name of names) {
      test(`${file}: ${name}() extracts to a callable function`, () => {
        const extracted = extractFunction(src, name, file);
        assert.ok(extracted.includes(`function ${name}(`), 'extract must contain the declaration');
        assert.ok(extracted.trim().endsWith('}'), 'extract must be a closed function body');

        const deps = name === 'capText' ? [extractConst(src, 'MAX_CELL_TEXT', file)] : [];
        const out = compile([...deps, extracted].join('\n\n'), [name], file, { path });
        assert.equal(typeof out[name], 'function', `${name} should compile to a function`);
      });
    }
  }

  test('imageType lives in the shared template module, not duplicated per generator', () => {
    // v0.9.208 consolidated it. Pinned positively so the identity guard that used to
    // compare the two copies could be dropped without losing what it defended: the two
    // customer documents cannot disagree about image type any more.
    // The positive half accepts any declaration form, so moving it to a const or an
    // arrow inside docx-brand.js does not fail this.
    const brand = readSource('docx-brand.js');
    assert.match(
      brand,
      /(?:function|const|let|var)\s+imageType\s*[(=]/,
      'docx-brand.js must declare imageType in some form'
    );

    // The negative half bans the TOKEN outright rather than a declaration shape.
    // Measured: neither generator contains the string at all today, so total absence
    // is available and is strictly stronger -- it catches a re-added declaration in
    // ANY form AND a re-added call site, both of which mean a generator is doing its
    // own image typing again. The one thing it also forbids is merely MENTIONING the
    // name in a comment there, which the message below says out loud.
    for (const file of ['generate-report.js', 'remediation-doc.js']) {
      assert.ok(
        !readSource(file).includes('imageType'),
        `${file} must not declare, call or even name imageType -- the shared template ` +
          'module owns it. If this fired on a comment, move the comment.'
      );
    }
  });

  test('remediation-doc.js: fmtEur is still a callable const binding', () => {
    const src = readSource('remediation-doc.js');
    const code = [extractFunction(src, 'num', 'x'), extractConst(src, 'fmtEur', 'x')].join('\n\n');
    const { fmtEur } = compile(code, ['fmtEur'], 'x');
    assert.equal(typeof fmtEur, 'function');
  });
});

describe('the extractors fail loudly rather than returning nothing', () => {
  const src = readSource('generate-report.js');

  test('extractFunction throws when the function does not exist', () => {
    assert.throws(
      () => extractFunction(src, 'noSuchFunctionAnywhere', 'x'),
      /not found/,
      'a missing function must throw, never return empty'
    );
  });

  test('extractConst throws when the const does not exist', () => {
    assert.throws(() => extractConst(src, 'NO_SUCH_CONST', 'x'), /not found/);
  });

  test('sliceBetween throws when the start anchor is missing', () => {
    assert.throws(() => sliceBetween(src, 'ANCHOR_THAT_IS_NOT_THERE', 'const', 'x'), /start anchor not found/);
  });

  test('sliceBetween throws when an anchor is ambiguous', () => {
    // "const " occurs many times; an ambiguous anchor must not silently pick one.
    assert.throws(() => sliceBetween(src, 'const ', 'function ', 'x'), /ambiguous/);
  });

  test('compile throws when extracted source does not parse', () => {
    assert.throws(() => compile('function broken( {', ['broken'], 'x'), /failed to compile/);
  });

  test('compile throws when a requested binding is absent', () => {
    // A missing binding surfaces at run time as a ReferenceError, which compile()
    // re-throws with its label -- it must never come back as a silent undefined.
    //
    // Pinned to the exact wording of THAT path. The former alternation also
    // admitted /undefined/, which compile's other failure path emits
    // ("extracted binding ... is undefined"), so a different failure mode could
    // satisfy this test. Measured message:
    //   x: extracted source failed to run: missingBinding is not defined
    assert.throws(
      () => compile('const a = 1;', ['missingBinding'], 'x'),
      /failed to run/
    );
  });

  test('readSource throws for a file that is not there', () => {
    assert.throws(() => readSource('no-such-file-here.js'));
  });
});

describe('the docx reader really reads documents', () => {
  test('a rendered document yields substantial text, not an empty string', () => {
    const res = runReport({ tenantName: 'Contoso', accountFlags: ['Admin Accounts', '3'] });
    assert.equal(res.status, 0, `stderr: ${res.stderr}`);
    const text = docxText(res.outputPath);
    assert.ok(text.length > 200, `expected real document text, got ${text.length} chars`);
    assert.ok(text.includes('Admin Accounts'), 'reader must surface payload-derived text');
  });

  test('reading a non-ZIP file throws instead of returning empty text', () => {
    // Otherwise every "assert.ok(!text.includes(...))" in the render suite would
    // pass against nothing at all.
    //
    // The fixture is WRITTEN to a temp dir rather than read from the repo. The
    // previous fixture was REPO_ROOT/package.json, which is gitignored: on a clone
    // (or in a git worktree) that read is an ENOENT, so the test failed for a reason
    // that has nothing to do with the ZIP reader. The bytes start with "PK" on
    // purpose, so passing this cannot mean the reader merely sniffs a 2-byte prefix.
    const p = path.join(makeTempDir(), 'not-a-zip.bin');
    fs.writeFileSync(p, 'PK-nope: this file is not a ZIP archive', 'utf8');
    assert.throws(() => docxText(p), /ZIP|central directory/i);
  });

  test('asking for an entry that is not in the archive throws', () => {
    const res = runReport({});
    assert.throws(() => readZipEntry(res.outputPath, 'word/not-a-real-part.xml'), /not found/);
  });

  test('the reader inflates real XML, not raw deflate bytes', () => {
    const res = runReport({});
    const xml = readZipEntry(res.outputPath, 'word/document.xml').toString('utf8');
    assert.ok(xml.startsWith('<?xml'), 'document.xml should decompress to XML');
    assert.ok(xml.includes('<w:document'), 'document.xml should contain the WordprocessingML root');
  });

  test('docxText covers the header and footer parts, not only the body', () => {
    // The render suite asserts a countOnly amount is absent from the WHOLE document.
    // While docxText read word/document.xml alone, that claim silently excluded the
    // header and footer, which both generators do emit.
    const res = runReport({});
    const parts = zipEntryNames(res.outputPath)
      .filter((n) => /^word\/(header|footer)\d*\.xml$/.test(n));
    assert.ok(parts.length > 0, 'the generator emits header/footer parts to cover');

    const whole = docxText(res.outputPath);
    // Each fragment is derived FROM its part rather than hardcoded, so a change to
    // the footer wording cannot make this test lie: it pins the COVERAGE, not the copy.
    // Built with docxText's OWN partText rather than a local tag-strip: partText also
    // decodes entities, so a header carrying "&amp;" would otherwise yield a fragment
    // that could never appear in the output, failing for the wrong reason.
    const fragments = parts
      .map((q) => partText(readZipEntry(res.outputPath, q).toString('utf8')))
      .filter((s) => s.length > 0);
    assert.ok(fragments.length > 0, 'at least one header/footer part carries visible text');
    for (const f of fragments) {
      assert.ok(whole.includes(f), `header/footer text must reach docxText: ${f}`);
    }
  });

  test('an escaped entity in the payload is not decoded into markup', () => {
    // A payload value containing the literal text "&lt;" is XML-escaped by the writer
    // to "&amp;lt;". Decoding &amp; FIRST turns that back into "&lt;" and then into
    // "<", reporting text that was never markup as markup -- and quietly changing what
    // an absence assertion in the render suite is actually testing.
    const literal = 'alpha &lt;beta&gt; gamma';
    const res = runReport({ compliance: ['Entity Probe', literal] });
    assert.equal(res.status, 0, `stderr: ${res.stderr}`);

    const xml = readZipEntry(res.outputPath, 'word/document.xml').toString('utf8');
    assert.ok(xml.includes('&amp;lt;beta&amp;gt;'), 'the writer should double-escape the ampersand');

    const text = docxText(res.outputPath);
    assert.ok(text.includes(literal), `the literal text must survive decoding. Got: ${text.slice(0, 200)}`);
    assert.ok(!text.includes('alpha <beta> gamma'), 'escaped text must not be decoded twice into markup');
  });

  test('a corrupt local file header is rejected, not read from the wrong offset', () => {
    // The central directory points at each local header. Without a signature check a
    // bad offset makes the name/extra lengths arbitrary, and the entry inflates from
    // somewhere else entirely (or dies inside zlib with no clue as to why).
    const res = runReport({});
    const buf = fs.readFileSync(res.outputPath);
    let flipped = 0;
    for (let i = 0; i + 4 <= buf.length; i++) {
      if (buf.readUInt32LE(i) === 0x04034b50) {
        buf.writeUInt8(0x05, i + 3);
        flipped++;
      }
    }
    assert.ok(flipped > 0, 'the fixture must actually have local headers to corrupt');

    const bad = path.join(makeTempDir(), 'bad-local-header.docx');
    fs.writeFileSync(bad, buf);
    assert.throws(() => docxText(bad), /local file header/i);
  });

  test('a corrupted entry is rejected by its CRC, not returned as real bytes', () => {
    // The length check cannot see corruption that preserves the length, so without a
    // CRC check altered bytes reach every assertion as if the writer had produced them.
    const res = runReport({});
    const buf = fs.readFileSync(res.outputPath);

    // Walk the central directory to word/document.xml and flip its CRC field.
    let eocd = -1;
    for (let i = buf.length - 22; i >= 0; i--) {
      if (buf.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
    }
    assert.ok(eocd !== -1, 'the fixture must have an end-of-central-directory record');
    const count = buf.readUInt16LE(eocd + 10);
    let cd = buf.readUInt32LE(eocd + 16);
    let flipped = false;
    for (let n = 0; n < count; n++) {
      const nlen = buf.readUInt16LE(cd + 28);
      const elen = buf.readUInt16LE(cd + 30);
      const clen = buf.readUInt16LE(cd + 32);
      if (buf.subarray(cd + 46, cd + 46 + nlen).toString('utf8') === 'word/document.xml') {
        buf.writeUInt32LE((buf.readUInt32LE(cd + 16) ^ 0xffffffff) >>> 0, cd + 16);
        flipped = true;
        break;
      }
      cd += 46 + nlen + elen + clen;
    }
    assert.ok(flipped, 'word/document.xml must be present for its CRC to be corrupted');

    const bad = path.join(makeTempDir(), 'bad-crc.docx');
    fs.writeFileSync(bad, buf);
    assert.throws(() => docxText(bad), /CRC-32 mismatch/);
  });

  test('a real generated document still passes the CRC check', () => {
    // The other half of that guard: it must not reject documents the generators really
    // produce.
    const res = runReport({ accountFlags: ['Admin Accounts', '3'] });
    const text = docxText(res.outputPath);
    assert.ok(text.includes('Admin Accounts'), 'an untouched document must read normally');
  });

  test('a ZIP comment containing the EOCD signature does not fool the reader', () => {
    // Those four bytes can legitimately appear inside a ZIP comment. Scanning backwards
    // and taking the FIRST match would then read the entry count and central-directory
    // offset out of comment bytes. The comment below puts the decoy exactly where the
    // backward scan starts.
    const res = runReport({});
    const orig = fs.readFileSync(res.outputPath);
    let eocd = -1;
    for (let i = orig.length - 22; i >= 0; i--) {
      if (orig.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
    }
    assert.ok(eocd !== -1, 'the fixture must have an end-of-central-directory record');
    assert.equal(orig.readUInt16LE(eocd + 20), 0, 'the fixture should carry no comment yet');

    const comment = Buffer.alloc(22);
    comment.writeUInt32LE(0x06054b50, 0);   // the decoy signature
    comment.writeUInt16LE(0xffff, 20);      // a comment length that cannot validate
    const withComment = Buffer.concat([orig, comment]);
    withComment.writeUInt16LE(comment.length, eocd + 20);

    const decoy = path.join(makeTempDir(), 'eocd-decoy.docx');
    fs.writeFileSync(decoy, withComment);

    // What the scan has to establish is that the REAL record was found and the body
    // decoded -- so the expectation is derived from the same archive before the comment
    // was appended, never from the report template's wording. Appending a comment
    // changes no entry, so the text must come back identical; a generator reword moves
    // both sides together and cannot fail this ZIP-reader test.
    const expected = docxText(res.outputPath);
    assert.ok(expected.length > 200, 'the fixture must decode to real text for this to mean anything');
    assert.equal(
      docxText(decoy),
      expected,
      'the real record must be found past the decoy, and decode to the same text'
    );
  });

  test('the CRC-32 table fallback hashes the published check values', () => {
    // crc32Table is called DIRECTLY, so this covers the Node 18/20 path whatever
    // version happens to be running. 0xCBF43926 is the standard CRC-32 check value
    // for the ASCII string '123456789'.
    assert.equal(crc32Table(Buffer.alloc(0)), 0, 'the empty buffer hashes to zero');
    assert.equal(crc32Table(Buffer.from('123456789', 'utf8')), 0xcbf43926);
  });

  test('the CRC-32 table fallback agrees with zlib.crc32, including past 64 KB', (t) => {
    // A multi-block buffer: a table implementation that mishandles carry or block
    // boundaries agrees on short inputs and diverges on long ones.
    const big = Buffer.alloc(70 * 1024);
    for (let i = 0; i < big.length; i++) big[i] = (i * 31 + 7) & 0xff;
    const cases = [Buffer.alloc(0), Buffer.from('123456789'), big];

    if (typeof zlib.crc32 !== 'function') {
      // Node < 22.2: there is nothing to compare against. Recorded as a SKIP rather
      // than returning silently, which would bank a pass for a comparison that never
      // happened. The published check values in the test above still pin the
      // implementation on those runtimes.
      t.skip('zlib.crc32 is unavailable before Node 22.2, so there is nothing to compare against');
      return;
    }
    for (const b of cases) {
      assert.equal(
        crc32Table(b),
        zlib.crc32(b) >>> 0,
        `the table path must match zlib.crc32 for a ${b.length}-byte buffer`
      );
      assert.equal(crc32(b), crc32Table(b), 'the dispatcher must agree with the table path');
    }
  });

  test('a ZIP64 sentinel is rejected rather than read as a real offset', () => {
    // This reader implements only the classic 32-bit central directory, so a ZIP64
    // sentinel must be an explicit error -- reading 0xFFFFFFFF as an offset would
    // return silent garbage instead.
    const res = runReport({});
    const buf = fs.readFileSync(res.outputPath);
    let eocd = -1;
    for (let i = buf.length - 22; i >= 0; i--) {
      if (buf.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
    }
    assert.ok(eocd !== -1, 'the fixture must have an end-of-central-directory record');
    buf.writeUInt32LE(0xffffffff, eocd + 16);

    const z64 = path.join(makeTempDir(), 'zip64-sentinel.docx');
    fs.writeFileSync(z64, buf);
    assert.throws(() => docxText(z64), /ZIP64/);
  });
});

describe('the CLI harness targets the real repo sources', () => {
  for (const file of Object.keys(REQUIRED)) {
    test(`${file} resolves inside the repo root`, () => {
      assert.ok(fs.existsSync(path.join(GENERATOR_DIR, file)), `${file} should exist at GENERATOR_DIR`);
    });
  }

  test('temp output is written outside the repository', () => {
    const res = runReport({});
    assert.ok(res.outputExists, 'a document should have been produced');
    // Windows paths are case-insensitive, so a case-sensitive startsWith reports
    // "outside the repo" for a path that IS inside it -- i.e. the guard could pass
    // while an artifact sat in the working tree. Compare case-folded on win32 only,
    // where the filesystem semantics actually justify it.
    const fold = (s) => (process.platform === 'win32' ? s.toLowerCase() : s);
    assert.ok(
      !fold(path.resolve(res.outputPath)).startsWith(fold(path.resolve(REPO_ROOT) + path.sep)),
      'tests must never write artifacts into the repo working tree'
    );
  });
});
