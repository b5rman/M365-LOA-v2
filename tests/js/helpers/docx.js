// docx.js -- minimal, dependency-free reader for the .docx files the two
// generators produce, so tests can assert on REAL rendered document text
// rather than on source substrings.
//
// A .docx is a ZIP. Node ships no ZIP reader, and this repo's constraint is
// "no new runtime dependencies", so this walks the ZIP central directory by
// hand and inflates the one entry we care about with node:zlib. Central
// directory (not the local headers) is authoritative: a local header may
// carry zeroed sizes when the writer used a data descriptor.

const fs = require('fs');
const zlib = require('zlib');

const SIG_EOCD = 0x06054b50;
const SIG_CDIR = 0x02014b50;
const SIG_LOCAL = 0x04034b50;

// zlib.crc32 landed in Node 22.2, and this suite supports Node 18+, so fall back to
// the standard table-driven CRC-32 (polynomial 0xEDB88320) rather than skipping the
// integrity check on an older runtime.
const CRC_TABLE = (() => {
  const t = new Int32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    t[n] = c;
  }
  return t;
})();

// Exported separately from crc32 so the suite can exercise it DIRECTLY. crc32 prefers
// zlib.crc32 wherever it exists, so on a modern runtime this path is never reached
// through the reader -- and the Pester wrapper admits Node 18, where it is the only
// path there is. An untested fallback is not a fallback.
function crc32Table(buf) {
  let c = -1;
  for (let i = 0; i < buf.length; i++) c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  return (c ^ -1) >>> 0;
}

function crc32(buf) {
  if (typeof zlib.crc32 === 'function') return zlib.crc32(buf) >>> 0;
  return crc32Table(buf);
}

// ZIP64 puts these "everything above me is in the ZIP64 extra field" sentinels in the
// classic records. This reader only understands the 32-bit layout, so it must REJECT a
// sentinel rather than read it as a real offset/size and return silent garbage.
const SENTINEL_32 = 0xffffffff;
const SENTINEL_16 = 0xffff;

function findEocd(buf) {
  // EOCD is 22 bytes + up to 65535 of comment. Scan backwards for the signature, but
  // accept a candidate ONLY when its own comment-length field accounts for exactly the
  // bytes that follow it. Those four bytes can legitimately appear inside a ZIP comment
  // (or in compressed data), and taking the first match seen would then read the entry
  // count and central-directory offset out of unrelated bytes.
  //
  // Deliberately NARROW: requiring the comment length to reach exactly the end of
  // the file also rejects an archive carrying trailing bytes after the comment.
  // Some tools append such padding; the two generators never do, and this reader
  // exists only to read their output, so the stricter rule is the safer one here.
  if (buf.length < 22) {
    throw new Error('not a ZIP archive: file is shorter than an end-of-central-directory record');
  }
  const min = Math.max(0, buf.length - (22 + 0xffff));
  for (let i = buf.length - 22; i >= min; i--) {
    if (buf.readUInt32LE(i) !== SIG_EOCD) continue;
    const commentLen = buf.readUInt16LE(i + 20);
    if (i + 22 + commentLen === buf.length) return i;
  }
  throw new Error('not a ZIP archive: end-of-central-directory record not found');
}

/**
 * Walk the central directory once, calling `visit(entry)` per entry. Returning a
 * value from `visit` stops the walk and yields that value; returning undefined
 * continues. Shared by readZipEntry and zipEntryNames so there is exactly one
 * copy of the parsing rules.
 */
function walkCentralDirectory(zipPath, visit) {
  const buf = fs.readFileSync(zipPath);
  const eocd = findEocd(buf);
  const count = buf.readUInt16LE(eocd + 10);
  let p = buf.readUInt32LE(eocd + 16); // central directory offset

  if (count === SENTINEL_16 || p === SENTINEL_32) {
    throw new Error(
      `ZIP64 archive: ${zipPath} carries ZIP64 sentinels in its end-of-central-directory ` +
      'record, and this reader implements only the classic 32-bit central directory'
    );
  }

  for (let n = 0; n < count; n++) {
    if (buf.readUInt32LE(p) !== SIG_CDIR) {
      throw new Error(`corrupt central directory at entry ${n}`);
    }
    const method = buf.readUInt16LE(p + 10);
    const crc = buf.readUInt32LE(p + 16);
    const csize = buf.readUInt32LE(p + 20);
    const usize = buf.readUInt32LE(p + 24);
    const nlen = buf.readUInt16LE(p + 28);
    const elen = buf.readUInt16LE(p + 30);
    const clen = buf.readUInt16LE(p + 32);
    const lho = buf.readUInt32LE(p + 42);
    const name = buf.subarray(p + 46, p + 46 + nlen).toString('utf8');

    const out = visit({ buf, name, method, crc, csize, usize, lho, index: n });
    if (out !== undefined) return out;

    p += 46 + nlen + elen + clen;
  }
  return undefined;
}

/** Every entry name in the archive, in central-directory order. */
function zipEntryNames(zipPath) {
  const names = [];
  walkCentralDirectory(zipPath, (e) => { names.push(e.name); });
  return names;
}

/** Read and inflate one entry by exact name. Returns a Buffer. */
function readZipEntry(zipPath, entryName) {
  const found = walkCentralDirectory(zipPath, (e) => {
    if (e.name !== entryName) return undefined;

    if (e.csize === SENTINEL_32 || e.usize === SENTINEL_32 || e.lho === SENTINEL_32) {
      throw new Error(
        `ZIP64 archive: "${entryName}" carries ZIP64 sentinels for its size or local ` +
        'header offset, which this 32-bit reader cannot resolve'
      );
    }

    // The local header must actually be a local header. Without this check a bad
    // offset makes the two reads below return arbitrary bytes as name/extra lengths,
    // and the entry silently inflates from the wrong place (or throws deep inside
    // zlib with no indication of the real cause).
    if (e.buf.readUInt32LE(e.lho) !== SIG_LOCAL) {
      throw new Error(
        `corrupt local file header for "${entryName}": no local-header signature at ` +
        `offset ${e.lho}`
      );
    }

    // Re-read the local header to skip its (independently sized) name+extra fields.
    const lNlen = e.buf.readUInt16LE(e.lho + 26);
    const lElen = e.buf.readUInt16LE(e.lho + 28);
    const start = e.lho + 30 + lNlen + lElen;
    const data = e.buf.subarray(start, start + e.csize);
    if (data.length !== e.csize) {
      throw new Error(
        `truncated archive: "${entryName}" declares ${e.csize} compressed bytes but only ` +
        `${data.length} are present`
      );
    }

    let out;
    if (e.method === 0) out = Buffer.from(data);
    else if (e.method === 8) out = zlib.inflateRawSync(data);
    else throw new Error(`unsupported ZIP compression method ${e.method} for "${entryName}"`);

    // The central directory is authoritative about the uncompressed size, so a
    // disagreement means the bytes tests are about to assert on are not the bytes
    // the writer produced.
    if (out.length !== e.usize) {
      throw new Error(
        `"${entryName}" decompressed to ${out.length} bytes but the central directory ` +
        `declares ${e.usize}`
      );
    }

    // The length check above catches truncation; only the CRC catches corruption that
    // happens to preserve the length. Without it, altered bytes reach the assertions as
    // though they were what the writer produced.
    const actualCrc = crc32(out);
    if (actualCrc !== e.crc) {
      throw new Error(
        `CRC-32 mismatch for "${entryName}": the bytes decompress to ` +
        `0x${actualCrc.toString(16)} but the central directory declares ` +
        `0x${e.crc.toString(16)}`
      );
    }
    return out;
  });

  if (found === undefined) throw new Error(`entry "${entryName}" not found in ${zipPath}`);
  return found;
}

/** Strip WordprocessingML markup from one part and normalise its visible text. */
function partText(xml) {
  return xml
    .replace(/<w:tab\b[^>]*\/?>/g, ' ')
    .replace(/<[^>]+>/g, '\u0001')
    .split('\u0001')
    .join(' ')
    // &amp; is decoded LAST. Decoding it first turns "&amp;lt;" -- the XML encoding of
    // the LITERAL text "&lt;" -- into "&lt;" and then into "<", so text that never was
    // markup gets reported as markup. Every other entity here is unambiguous, so the
    // order only matters for this one.
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#39;|&apos;/g, "'")
    .replace(/&amp;/g, '&')
    .replace(/\s+/g, ' ')
    .trim();
}

/**
 * Visible text of the WHOLE document -- the body first, then any header and footer
 * parts present -- with each <w:t> run separated by a space and whitespace collapsed.
 * Enough to assert "this sentence reached the customer" / "this row did not".
 *
 * Headers and footers are included because the render suite asserts a countOnly row's
 * amount is absent from the WHOLE document, not merely from the body: reading only
 * word/document.xml left word/header1.xml and word/footer1.xml -- which both generators
 * do emit -- outside that claim. Body text stays FIRST, so index-order assertions
 * within the body are unaffected.
 */
function docxText(docxPath) {
  const names = zipEntryNames(docxPath);
  const headers = names.filter((n) => /^word\/header\d*\.xml$/.test(n)).sort();
  const footers = names.filter((n) => /^word\/footer\d*\.xml$/.test(n)).sort();

  return ['word/document.xml', ...headers, ...footers]
    .map((n) => partText(readZipEntry(docxPath, n).toString('utf8')))
    .filter((t) => t.length > 0)
    .join(' ');
}

module.exports = { readZipEntry, zipEntryNames, partText, docxText, crc32, crc32Table };
