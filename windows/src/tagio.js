'use strict';

// Порт TagIO.swift: чтение/запись тегов MP3 (ID3v2), M4A/MP4, FLAC, WAV, AIFF.
const fs = require('fs');

function emptyTags() {
  return { title: '', artist: '', album: '', genre: '', year: '', trackNumber: '', comment: '' };
}

function trimTags(input) {
  const t = input || {};
  const clean = (v) => String(v == null ? '' : v).trim();
  return {
    title: clean(t.title),
    artist: clean(t.artist),
    album: clean(t.album),
    genre: clean(t.genre),
    year: clean(t.year),
    trackNumber: clean(t.trackNumber),
    comment: clean(t.comment),
  };
}

function be32(buf, off) {
  if (off < 0 || off + 4 > buf.length) return null;
  return buf.readUInt32BE(off);
}
function le32(buf, off) {
  if (off < 0 || off + 4 > buf.length) return null;
  return buf.readUInt32LE(off);
}
function be64(buf, off) {
  if (off < 0 || off + 8 > buf.length) return null;
  return buf.readBigUInt64BE(off);
}
function packBE32(v) {
  const b = Buffer.alloc(4);
  b.writeUInt32BE(Number(v) >>> 0, 0);
  return b;
}
function packBE16(v) {
  const b = Buffer.alloc(2);
  b.writeUInt16BE(Number(v) & 0xffff, 0);
  return b;
}
function packLE32(v) {
  const b = Buffer.alloc(4);
  b.writeUInt32LE(Number(v) >>> 0, 0);
  return b;
}
function syncsafeValue(buf, off) {
  if (off < 0 || off + 4 > buf.length) return null;
  if (buf[off] >= 0x80 || buf[off + 1] >= 0x80 || buf[off + 2] >= 0x80 || buf[off + 3] >= 0x80) return null;
  return (buf[off] << 21) | (buf[off + 1] << 14) | (buf[off + 2] << 7) | buf[off + 3];
}
function packSyncsafe(v) {
  const n = Math.max(0, v);
  return Buffer.from([(n >> 21) & 0x7f, (n >> 14) & 0x7f, (n >> 7) & 0x7f, n & 0x7f]);
}
function fourCC(str) {
  const out = Buffer.alloc(4, 0x20);
  Buffer.from(str, 'latin1').copy(out, 0, 0, 4);
  return out;
}
function fourCCString(buf) {
  return Buffer.from(buf).toString('latin1');
}

class TagError extends Error {}

// MARK: - ID3v2

const ID3Tag = {
  build(inputTags) {
    const tags = trimTags(inputTags);
    const frames = [];
    const utf16WithBOM = (str) => {
      const b = Buffer.alloc(2 + str.length * 2);
      b[0] = 0xff;
      b[1] = 0xfe;
      for (let i = 0; i < str.length; i++) {
        b.writeUInt16LE(str.charCodeAt(i), 2 + i * 2);
      }
      return b;
    };
    const makeFrame = (id, payload) => {
      const idBuf = fourCC(id);
      const size = packBE32(payload.length);
      return Buffer.concat([idBuf, size, Buffer.from([0, 0]), payload]);
    };
    const addText = (id, value) => {
      if (!value) return;
      frames.push(makeFrame(id, Buffer.concat([Buffer.from([0x01]), utf16WithBOM(value)])));
    };
    addText('TIT2', tags.title);
    addText('TPE1', tags.artist);
    addText('TALB', tags.album);
    addText('TCON', tags.genre);
    addText('TYER', tags.year);
    addText('TRCK', tags.trackNumber);
    if (tags.comment) {
      const payload = Buffer.concat([
        Buffer.from([0x01]),
        Buffer.from('eng', 'ascii'),
        utf16WithBOM(''),
        Buffer.from([0, 0]),
        utf16WithBOM(tags.comment),
      ]);
      frames.push(makeFrame('COMM', payload));
    }
    if (!frames.length) return Buffer.alloc(0);
    const body = Buffer.concat(frames);
    return Buffer.concat([
      Buffer.from([0x49, 0x44, 0x33, 0x03, 0x00, 0x00]),
      packSyncsafe(body.length),
      body,
    ]);
  },

  parse(bytes) {
    const buf = Buffer.isBuffer(bytes) ? bytes : Buffer.from(bytes);
    if (buf.length < 10 || buf[0] !== 0x49 || buf[1] !== 0x44 || buf[2] !== 0x33) return null;
    const version = buf[3];
    if (version !== 2 && version !== 3 && version !== 4) return null;
    const flags = buf[5];
    const size = syncsafeValue(buf, 6);
    if (size == null) return null;
    let pos = 10;
    if (flags & 0x40) {
      if (version === 3) {
        const extSize = be32(buf, pos);
        if (extSize == null) return null;
        pos += 4 + extSize;
      } else if (version === 4) {
        const extSize = syncsafeValue(buf, pos);
        if (extSize == null) return null;
        pos += extSize;
      }
    }
    const end = Math.min(buf.length, 10 + size);
    const tags = emptyTags();
    let found = false;

    while (pos < end) {
      if (version === 2) {
        if (pos + 6 > end) break;
        const id = buf.subarray(pos, pos + 3).toString('latin1');
        if (!id.trim()) break;
        const frameSize = (buf[pos + 3] << 16) | (buf[pos + 4] << 8) | buf[pos + 5];
        if (frameSize < 0 || pos + 6 + frameSize > end) break;
        const payload = buf.subarray(pos + 6, pos + 6 + frameSize);
        applyFrame(id, payload, version, tags, (v) => { found = v; });
        pos += 6 + frameSize;
      } else {
        if (pos + 10 > end) break;
        const id = buf.subarray(pos, pos + 4).toString('latin1');
        if (!id.trim()) break;
        let frameSize;
        if (version === 4) frameSize = syncsafeValue(buf, pos + 4);
        else {
          const v = be32(buf, pos + 4);
          frameSize = v == null ? null : v;
        }
        if (frameSize == null || frameSize < 0 || pos + 10 + frameSize > end) break;
        const payload = buf.subarray(pos + 10, pos + 10 + frameSize);
        applyFrame(id, payload, version, tags, (v) => { found = v; });
        pos += 10 + frameSize;
      }
    }
    return found ? tags : null;
  },
};

function applyFrame(id, payload, version, tags, setFound) {
  const digits4 = (text) => {
    const d = [...text].filter((c) => /\d/.test(c)).join('');
    return d.length >= 4 ? d.slice(0, 4) : text;
  };
  switch (id) {
    case 'TIT2': case 'TT2': {
      if (!tags.title) { tags.title = decodeText(payload); setFound(true); }
      break;
    }
    case 'TPE1': case 'TP1': {
      if (!tags.artist) { tags.artist = decodeText(payload); setFound(true); }
      break;
    }
    case 'TALB': case 'TAL': {
      if (!tags.album) { tags.album = decodeText(payload); setFound(true); }
      break;
    }
    case 'TCON': case 'TCO': {
      if (!tags.genre) { tags.genre = decodeText(payload); setFound(true); }
      break;
    }
    case 'TYER': case 'TYE': case 'TDRC': {
      const text = decodeText(payload);
      if (!tags.year) { tags.year = digits4(text); setFound(true); }
      break;
    }
    case 'TRCK': case 'TRK': {
      if (!tags.trackNumber) { tags.trackNumber = decodeText(payload); setFound(true); }
      break;
    }
    case 'COMM': case 'COM': {
      const text = decodeComment(payload);
      if (!tags.comment && text) { tags.comment = text; setFound(true); }
      break;
    }
    default:
      break;
  }
}

function decodeText(payload) {
  if (!payload || !payload.length) return '';
  const enc = payload[0];
  return clean(decode(enc, payload.subarray(1)));
}

function decodeComment(payload) {
  if (!payload || payload.length < 5) return '';
  const enc = payload[0];
  let pos = 4;
  if (enc === 0 || enc === 3) {
    while (pos < payload.length && payload[pos] !== 0) pos++;
    pos += 1;
  } else {
    while (pos + 1 < payload.length) {
      if (payload[pos] === 0 && payload[pos + 1] === 0) { pos += 2; break; }
      pos += 2;
    }
  }
  if (pos >= payload.length) return '';
  return clean(decode(enc, payload.subarray(pos)));
}

function decode(enc, bytes) {
  let body = Buffer.from(bytes);
  if (enc === 0) return body.toString('latin1');
  if (enc === 3) return body.toString('utf8');
  if (body.length >= 2 && body[0] === 0xff && body[1] === 0xfe) {
    body = body.subarray(2);
    return decodeUtf16(body, 'LE');
  }
  if (body.length >= 2 && body[0] === 0xfe && body[1] === 0xff) {
    body = body.subarray(2);
    return decodeUtf16(body, 'BE');
  }
  if (enc === 2) return decodeUtf16(body, 'BE');
  return decodeUtf16(body, 'LE');
}

function decodeUtf16(buf, order) {
  const len = buf.length - (buf.length % 2);
  let out = '';
  for (let i = 0; i < len; i += 2) {
    out += String.fromCharCode(order === 'LE' ? buf.readUInt16LE(i) : buf.readUInt16BE(i));
  }
  return out;
}

function clean(s) {
  return String(s || '').replace(/\0/g, '').trim();
}

// MARK: - MP4

function parseMP4Boxes(bytes, baseOffset = 0) {
  const buf = Buffer.from(bytes);
  const boxes = [];
  let i = 0;
  while (i < buf.length) {
    if (i + 8 > buf.length) return null;
    const size32 = buf.readUInt32BE(i);
    let size = size32;
    let headerSize = 8;
    if (size === 1) {
      if (i + 16 > buf.length) return null;
      const large = buf.readBigUInt64BE(i + 8);
      if (large > BigInt(Number.MAX_SAFE_INTEGER)) return null;
      size = Number(large);
      headerSize = 16;
    } else if (size === 0) {
      size = buf.length - i;
    }
    if (size < headerSize || i + size > buf.length) return null;
    const type = buf.subarray(i + 4, i + 8).toString('latin1');
    boxes.push({
      type,
      start: baseOffset + i,
      raw: buf.subarray(i, i + size),
      payload: buf.subarray(i + headerSize, i + size),
    });
    i += size;
  }
  return i === buf.length ? boxes : null;
}

function makeMP4Box(type, payload) {
  const total = payload.length + 8;
  if (total <= 0xffffffff) {
    return Buffer.concat([packBE32(total), fourCC(type), payload]);
  }
  const large = BigInt(total + 8);
  return Buffer.concat([
    packBE32(1),
    fourCC(type),
    packBE32(Number(large >> 32n)),
    packBE32(Number(large & 0xffffffffn)),
    payload,
  ]);
}

function writeMP4(tags, input) {
  const top = parseMP4Boxes(input);
  if (!top) throw new TagError('не удалось разобрать MP4-атомы');
  const moovIndex = top.findIndex((b) => b.type === 'moov');
  if (moovIndex < 0) throw new TagError('не найден атом moov');
  const oldMoov = top[moovIndex];
  const newMoovPayload = transformMoov(oldMoov.payload, tags);
  let newMoov = makeMP4Box('moov', newMoovPayload);
  const oldMoovEnd = oldMoov.start + oldMoov.raw.length;
  const delta = newMoov.length - oldMoov.raw.length;
  if (delta !== 0) {
    newMoov = shiftChunkOffsets(newMoov, BigInt(oldMoovEnd), BigInt(delta));
  }
  const parts = top.map((box, i) => (i === moovIndex ? newMoov : box.raw));
  return Buffer.concat(parts);
}

function transformMoov(payload, tags) {
  const boxes = parseMP4Boxes(payload);
  if (!boxes) throw new TagError('повреждён атом moov');
  const out = [];
  let hasUdta = false;
  for (const box of boxes) {
    if (box.type === 'udta') {
      hasUdta = true;
      out.push(makeMP4Box('udta', transformUdta(box.payload, tags)));
    } else if (box.type === 'meta') {
      out.push(makeMP4Box('meta', transformMeta(box.payload, tags)));
    } else {
      out.push(box.raw);
    }
  }
  if (!hasUdta) {
    const meta = makeMeta(tags);
    out.push(makeMP4Box('udta', makeMP4Box('meta', meta)));
  }
  return Buffer.concat(out);
}

function transformUdta(payload, tags) {
  const boxes = parseMP4Boxes(payload);
  if (!boxes) throw new TagError('повреждён атом udta');
  const out = [];
  let hasMeta = false;
  for (const box of boxes) {
    if (box.type === 'meta') {
      hasMeta = true;
      out.push(makeMP4Box('meta', transformMeta(box.payload, tags)));
    } else {
      out.push(box.raw);
    }
  }
  if (!hasMeta) out.push(makeMP4Box('meta', makeMeta(tags)));
  return Buffer.concat(out);
}

function transformMeta(payload, tags) {
  if (payload.length < 4) throw new TagError('повреждён атом meta');
  const header = payload.subarray(0, 4);
  const children = payload.subarray(4);
  const boxes = parseMP4Boxes(children);
  if (!boxes) throw new TagError('повреждён атом meta');
  const out = [];
  let hasIlst = false;
  let hasHdlr = false;
  for (const box of boxes) {
    if (box.type === 'ilst') {
      hasIlst = true;
      out.push(makeMP4Box('ilst', transformIlst(box.payload, tags)));
    } else {
      if (box.type === 'hdlr') hasHdlr = true;
      out.push(box.raw);
    }
  }
  if (!hasHdlr) {
    const handler = makeMP4Box('hdlr', Buffer.concat([
      Buffer.alloc(8), fourCC('mdir'), fourCC('appl'), Buffer.alloc(8),
    ]));
    if (hasIlst) {
      out.unshift(handler);
    } else {
      out.push(handler);
    }
  }
  if (!hasIlst) out.push(makeMP4Box('ilst', transformIlst(Buffer.alloc(0), tags)));
  return Buffer.concat([header, ...out]);
}

function makeMeta(tags) {
  const handler = makeMP4Box('hdlr', Buffer.concat([
    Buffer.alloc(8), fourCC('mdir'), fourCC('appl'), Buffer.alloc(8),
  ]));
  const ilst = makeMP4Box('ilst', transformIlst(Buffer.alloc(0), tags));
  return Buffer.concat([Buffer.alloc(4), handler, ilst]);
}

function transformIlst(payload, tags) {
  const managed = new Set(['©nam', '©ART', '©alb', '©gen', '©day', '©cmt', 'trkn', 'gnre']);
  const out = [];
  const existing = parseMP4Boxes(payload);
  if (existing) {
    for (const box of existing) {
      if (!managed.has(box.type)) out.push(box.raw);
    }
  }
  const textItem = (type, value) => {
    if (!value) return;
    const dataAtom = makeMP4Box('data', Buffer.concat([
      Buffer.from([0, 0, 0, 1, 0, 0, 0, 0]), Buffer.from(value, 'utf8'),
    ]));
    out.push(makeMP4Box(type, dataAtom));
  };
  textItem('©nam', tags.title);
  textItem('©ART', tags.artist);
  textItem('©alb', tags.album);
  textItem('©gen', tags.genre);
  textItem('©day', tags.year);
  textItem('©cmt', tags.comment);
  if (tags.trackNumber) {
    const parts = tags.trackNumber.split('/');
    let number = parseInt((parts[0] || '').trim(), 10);
    if (!Number.isFinite(number)) number = 0;
    let total = parts.length > 1 ? parseInt((parts[1] || '').trim(), 10) : 0;
    if (!Number.isFinite(total)) total = 0;
    if (number > 0 || total > 0) {
      const n = Math.min(Math.max(number, 0), 65535);
      const t = Math.min(Math.max(total, 0), 65535);
      const body = Buffer.concat([Buffer.from([0, 0]), packBE16(n), packBE16(t), Buffer.from([0, 0])]);
      const dataAtom = makeMP4Box('data', Buffer.concat([Buffer.alloc(8), body]));
      out.push(makeMP4Box('trkn', dataAtom));
    }
  }
  return Buffer.concat(out);
}

function shiftChunkOffsets(box, threshold, delta) {
  const parsed = parseMP4Boxes(box);
  if (!parsed || !parsed.length || parsed[0].type !== 'moov') return box;
  return makeMP4Box('moov', shiftChildren(parsed[0].payload, threshold, delta));
}

function shiftChildren(payload, threshold, delta) {
  const boxes = parseMP4Boxes(payload);
  if (!boxes) return payload;
  const containers = new Set(['moov', 'trak', 'mdia', 'minf', 'stbl', 'edts', 'dinf', 'udta', 'mvex']);
  const out = [];
  for (const box of boxes) {
    switch (box.type) {
      case 'stco': {
        if (box.payload.length >= 8) {
          const count = box.payload.readUInt32BE(4);
          const p = Buffer.from(box.payload.subarray(0, 8));
          const chunks = [p];
          let ok = true;
          for (let i = 0; i < count; i++) {
            const off = 8 + i * 4;
            if (off + 4 > box.payload.length) { ok = false; break; }
            const value = box.payload.readUInt32BE(off);
            const adjusted = BigInt(value) + (BigInt(value) >= threshold ? delta : 0n);
            if (adjusted < 0n || adjusted > 0xffffffffn) { ok = false; break; }
            chunks.push(packBE32(Number(adjusted)));
          }
          if (ok && 8 + count * 4 === box.payload.length) {
            out.push(makeMP4Box('stco', Buffer.concat(chunks)));
          } else out.push(box.raw);
        } else out.push(box.raw);
        break;
      }
      case 'co64': {
        if (box.payload.length >= 8) {
          const count = box.payload.readUInt32BE(4);
          const p = Buffer.from(box.payload.subarray(0, 8));
          const chunks = [p];
          let ok = true;
          for (let i = 0; i < count; i++) {
            const off = 8 + i * 8;
            if (off + 8 > box.payload.length) { ok = false; break; }
            const value = box.payload.readBigUInt64BE(off);
            let adjusted = value + (value >= threshold ? delta : 0n);
            if (adjusted < 0n) adjusted = 0n;
            if (adjusted > 0xffffffffffffffffn) { ok = false; break; }
            const tmp = Buffer.alloc(8);
            tmp.writeBigUInt64BE(adjusted, 0);
            chunks.push(tmp);
          }
          if (ok && 8 + count * 8 === box.payload.length) {
            out.push(makeMP4Box('co64', Buffer.concat(chunks)));
          } else out.push(box.raw);
        } else out.push(box.raw);
        break;
      }
      case 'meta': {
        if (box.payload.length >= 4) {
          const shifted = shiftChildren(box.payload.subarray(4), threshold, delta);
          out.push(makeMP4Box('meta', Buffer.concat([box.payload.subarray(0, 4), shifted])));
        } else out.push(box.raw);
        break;
      }
      default:
        if (containers.has(box.type)) {
          out.push(makeMP4Box(box.type, shiftChildren(box.payload, threshold, delta)));
        } else out.push(box.raw);
    }
  }
  return Buffer.concat(out);
}

// MARK: - FLAC

function writeFLAC(tags, input) {
  if (input.length < 4 || input[0] !== 0x66 || input[1] !== 0x4c || input[2] !== 0x61 || input[3] !== 0x43) {
    throw new TagError('нет сигнатуры fLaC');
  }
  const blocks = [];
  let pos = 4;
  let lastFound = false;
  while (pos + 4 <= input.length) {
    const first = input[pos];
    const isLast = (first & 0x80) !== 0;
    const type = first & 0x7f;
    const length = (input[pos + 1] << 16) | (input[pos + 2] << 8) | input[pos + 3];
    if (pos + 4 + length > input.length) throw new TagError('повреждён блок метаданных FLAC');
    const payload = input.subarray(pos + 4, pos + 4 + length);
    blocks.push({ type, payload });
    pos += 4 + length;
    if (isLast) { lastFound = true; break; }
  }
  if (!lastFound || !blocks.length || blocks[0].type !== 0) {
    throw new TagError('не найден блок STREAMINFO');
  }
  const audio = input.subarray(pos);
  let vendor = 'theatramp';
  const preserved = [];
  const managedKeys = new Set(['TITLE', 'ARTIST', 'ALBUM', 'GENRE', 'DATE', 'YEAR', 'TRACKNUMBER', 'COMMENT']);
  const old = blocks.find((b) => b.type === 4);
  if (old) {
    const p = old.payload;
    let o = 0;
    if (o + 4 <= p.length) {
      const vlen = p.readUInt32LE(o);
      o += 4;
      if (o + vlen <= p.length) {
        const v = p.subarray(o, o + vlen).toString('utf8');
        if (v) vendor = v;
        o += vlen;
        if (o + 4 <= p.length) {
          const count = p.readUInt32LE(o);
          o += 4;
          for (let i = 0; i < count; i++) {
            if (o + 4 > p.length) break;
            const clen = p.readUInt32LE(o);
            o += 4;
            if (o + clen > p.length) break;
            const item = p.subarray(o, o + clen).toString('utf8');
            const key = item.split('=')[0].toUpperCase();
            if (!managedKeys.has(key)) preserved.push(item);
            o += clen;
          }
        }
      }
    }
  }
  const comments = [];
  const add = (key, value) => { if (value) comments.push(`${key}=${value}`); };
  add('TITLE', tags.title);
  add('ARTIST', tags.artist);
  add('ALBUM', tags.album);
  add('GENRE', tags.genre);
  add('DATE', tags.year);
  add('TRACKNUMBER', tags.trackNumber);
  add('COMMENT', tags.comment);
  comments.push(...preserved);
  const vendorBytes = Buffer.from(vendor, 'utf8');
  const parts = [packLE32(vendorBytes.length), vendorBytes, packLE32(comments.length)];
  for (const c of comments) {
    const b = Buffer.from(c, 'utf8');
    parts.push(packLE32(b.length), b);
  }
  const payload = Buffer.concat(parts);

  const newBlocks = [];
  let replaced = false;
  for (const block of blocks) {
    if (block.type === 4) {
      newBlocks.push({ type: 4, payload });
      replaced = true;
    } else newBlocks.push(block);
  }
  if (!replaced) newBlocks.splice(Math.min(1, newBlocks.length), 0, { type: 4, payload });

  const out = [Buffer.from('fLaC', 'ascii')];
  newBlocks.forEach((block, index) => {
    const isLast = index === newBlocks.length - 1;
    const len = block.payload.length;
    out.push(Buffer.from([
      (isLast ? 0x80 : 0x00) | (block.type & 0x7f),
      (len >> 16) & 0xff,
      (len >> 8) & 0xff,
      len & 0xff,
    ]));
    out.push(block.payload);
  });
  out.push(audio);
  return Buffer.concat(out);
}

// MARK: - WAV / RIFF

function writeRIFF(tags, input) {
  if (input.length < 12 || input.toString('latin1', 0, 4) !== 'RIFF' ||
      input.toString('latin1', 8, 12) !== 'WAVE') {
    throw new TagError('нет сигнатуры RIFF/WAVE');
  }
  const chunks = [];
  let pos = 12;
  while (pos + 8 <= input.length) {
    const id = input.subarray(pos, pos + 4);
    const size = input.readUInt32LE(pos + 4);
    if (pos + 8 + size > input.length) break;
    chunks.push({ id: Buffer.from(id), payload: input.subarray(pos + 8, pos + 8 + size) });
    pos += 8 + size + (size % 2);
  }
  const id3Id = Buffer.from('id3 ', 'ascii');
  const id3Upper = Buffer.from('ID3 ', 'ascii');
  const managedInfo = new Set(['INAM', 'IART', 'IPRD', 'IGNR', 'ICRD', 'ITRK', 'ICMT']);
  const preservedInfo = [];
  const cleanedChunks = [];
  const listId = Buffer.from('LIST', 'ascii');
  for (const chunk of chunks) {
    if (chunk.id.equals(listId) && chunk.payload.length >= 4 &&
        chunk.payload.toString('latin1', 0, 4) === 'INFO') {
      const info = chunk.payload.subarray(4);
      let p = 0;
      while (p + 8 <= info.length) {
        const subId = info.toString('latin1', p, p + 4);
        const subSize = info.readUInt32LE(p + 4);
        if (p + 8 + subSize > info.length) break;
        const padded = subSize % 2 === 0 ? subSize : subSize + 1;
        const rawEnd = Math.min(info.length, p + 8 + padded);
        const rawSub = Buffer.from(info.subarray(p, rawEnd));
        if (!managedInfo.has(subId)) preservedInfo.push(rawSub);
        p += 8 + padded;
      }
    } else if (!chunk.id.equals(id3Id) && !chunk.id.equals(id3Upper)) {
      cleanedChunks.push(chunk);
    }
  }
  const infoSub = (id, value) => {
    if (!value) return null;
    const data = Buffer.concat([Buffer.from(value, 'utf8'), Buffer.from([0])]);
    const head = Buffer.concat([Buffer.from(id, 'ascii'), packLE32(data.length), data]);
    return data.length % 2 === 1 ? Buffer.concat([head, Buffer.from([0])]) : head;
  };
  const infoChunks = [...preservedInfo];
  for (const [id, value] of [
    ['INAM', tags.title], ['IART', tags.artist], ['IPRD', tags.album],
    ['IGNR', tags.genre], ['ICRD', tags.year], ['ITRK', tags.trackNumber], ['ICMT', tags.comment],
  ]) {
    const sub = infoSub(id, value);
    if (sub) infoChunks.push(sub);
  }
  if (infoChunks.length) {
    cleanedChunks.push({
      id: listId,
      payload: Buffer.concat([Buffer.from('INFO', 'ascii'), ...infoChunks]),
    });
  }
  const tag = ID3Tag.build(tags);
  if (tag.length) cleanedChunks.push({ id: id3Id, payload: tag });

  const bodyParts = [Buffer.from('WAVE', 'ascii')];
  for (const chunk of cleanedChunks) {
    bodyParts.push(chunk.id, packLE32(chunk.payload.length), chunk.payload);
    if (chunk.payload.length % 2 === 1) bodyParts.push(Buffer.from([0]));
  }
  const body = Buffer.concat(bodyParts);
  return Buffer.concat([Buffer.from('RIFF', 'ascii'), packLE32(body.length), body]);
}

// MARK: - AIFF

function writeAIFF(tags, input) {
  if (input.length < 12 || input.toString('latin1', 0, 4) !== 'FORM' ||
      input.toString('latin1', 8, 11) !== 'AIF') {
    throw new TagError('нет сигнатуры FORM/AIFF');
  }
  const formType = Buffer.from(input.subarray(8, 12));
  let chunks = [];
  let pos = 12;
  while (pos + 8 <= input.length) {
    const id = Buffer.from(input.subarray(pos, pos + 4));
    const size = input.readUInt32BE(pos + 4);
    if (pos + 8 + size > input.length) break;
    chunks.push({ id, payload: input.subarray(pos + 8, pos + 8 + size) });
    pos += 8 + size + (size % 2);
  }
  const id3Id = Buffer.from('ID3 ', 'ascii');
  const id3Lower = Buffer.from('id3 ', 'ascii');
  const legacy = new Set(['NAME', 'AUTH', 'ANNO', '(c) ']);
  chunks = chunks.filter((c) => !c.id.equals(id3Id) && !c.id.equals(id3Lower) && !legacy.has(c.id.toString('latin1')));
  const textChunk = (id, value) => {
    if (!value) return null;
    return { id: Buffer.from(id, 'ascii'), payload: Buffer.concat([Buffer.from(value, 'utf8'), Buffer.from([0])]) };
  };
  for (const [id, val] of [['NAME', tags.title], ['AUTH', tags.artist], ['ANNO', tags.comment]]) {
    const c = textChunk(id, val);
    if (c) chunks.push(c);
  }
  const tag = ID3Tag.build(tags);
  if (tag.length) chunks.push({ id: id3Id, payload: tag });
  const bodyParts = [formType];
  for (const chunk of chunks) {
    bodyParts.push(chunk.id, packBE32(chunk.payload.length), chunk.payload);
    if (chunk.payload.length % 2 === 1) bodyParts.push(Buffer.from([0]));
  }
  const body = Buffer.concat(bodyParts);
  return Buffer.concat([Buffer.from('FORM', 'ascii'), packBE32(body.length), body]);
}

// MARK: - Чтение

function readTagsFromFile(filePath) {
  const ext = (filePath.split('.').pop() || '').toLowerCase();
  try {
    if (ext === 'mp3') return readMP3Tags(filePath);
    if (ext === 'wav' || ext === 'wave') return readID3ChunkTags(filePath, true);
    if (ext === 'aif' || ext === 'aiff' || ext === 'aifc') return readID3ChunkTags(filePath, false);
    if (ext === 'flac') return readFLACTags(filePath);
  } catch (_) { /* ignore */ }
  return null;
}

function readMP3Tags(filePath) {
  const buf = fs.readFileSync(filePath);
  if (buf.length < 10 || buf[0] !== 0x49 || buf[1] !== 0x44 || buf[2] !== 0x33) return null;
  const size = syncsafeValue(buf, 6);
  if (size == null) return null;
  const total = Math.min(10 + size, 4 * 1024 * 1024);
  return ID3Tag.parse(buf.subarray(0, total + 10));
}

function readID3ChunkTags(filePath, isRIFF) {
  const fd = fs.openSync(filePath, 'r');
  try {
    const stat = fs.fstatSync(fd);
    let pos = 12;
    const header = Buffer.alloc(8);
    while (pos + 8 <= stat.size) {
      const n = fs.readSync(fd, header, 0, 8, pos);
      if (n < 8) break;
      const id = header.toString('latin1', 0, 4);
      const size = isRIFF ? header.readUInt32LE(4) : header.readUInt32BE(4);
      if (id.toLowerCase() === 'id3 ') {
        const len = Math.min(size, 4 * 1024 * 1024);
        const payload = Buffer.alloc(len);
        const got = fs.readSync(fd, payload, 0, len, pos + 8);
        return ID3Tag.parse(payload.subarray(0, got));
      }
      pos += 8 + size + (size % 2);
    }
    return null;
  } finally {
    fs.closeSync(fd);
  }
}

function readFLACTags(filePath) {
  const fd = fs.openSync(filePath, 'r');
  try {
    const sig = Buffer.alloc(4);
    if (fs.readSync(fd, sig, 0, 4, 0) < 4 || sig.toString('latin1') !== 'fLaC') return null;
    let pos = 4;
    const header = Buffer.alloc(4);
    const stat = fs.fstatSync(fd);
    while (pos + 4 <= stat.size) {
      if (fs.readSync(fd, header, 0, 4, pos) < 4) return null;
      const isLast = (header[0] & 0x80) !== 0;
      const type = header[0] & 0x7f;
      const length = (header[1] << 16) | (header[2] << 8) | header[3];
      pos += 4;
      if (type === 4) {
        const p = Buffer.alloc(length);
        if (fs.readSync(fd, p, 0, length, pos) < length) return null;
        if (p.length < 4) return null;
        const vlen = p.readUInt32LE(0);
        let o = 4 + vlen;
        if (o + 4 > p.length) return null;
        const count = p.readUInt32LE(o);
        o += 4;
        const tags = emptyTags();
        let found = false;
        for (let i = 0; i < count; i++) {
          if (o + 4 > p.length) break;
          const clen = p.readUInt32LE(o);
          o += 4;
          if (o + clen > p.length) break;
          const item = p.subarray(o, o + clen).toString('utf8');
          o += clen;
          const eq = item.indexOf('=');
          if (eq < 0) continue;
          const key = item.slice(0, eq).toUpperCase();
          const value = item.slice(eq + 1);
          switch (key) {
            case 'TITLE': tags.title = value; found = true; break;
            case 'ARTIST': tags.artist = value; found = true; break;
            case 'ALBUM': tags.album = value; found = true; break;
            case 'GENRE': tags.genre = value; found = true; break;
            case 'DATE': case 'YEAR': {
              const digits = [...value].filter((c) => /\d/.test(c)).join('');
              tags.year = digits.length >= 4 ? digits.slice(0, 4) : value;
              found = true;
              break;
            }
            case 'TRACKNUMBER': tags.trackNumber = value; found = true; break;
            case 'COMMENT': tags.comment = value; found = true; break;
            default: break;
          }
        }
        return found ? tags : null;
      }
      if (isLast) return null;
      pos += length;
    }
    return null;
  } finally {
    fs.closeSync(fd);
  }
}

const SUPPORTED_EXTENSIONS = new Set([
  'mp3', 'm4a', 'm4b', 'mp4', 'flac', 'wav', 'wave', 'aif', 'aiff', 'aifc',
]);

const TagIO = {
  supportedExtensions: SUPPORTED_EXTENSIONS,
  isWritable(filePath) {
    const ext = (filePath.split('.').pop() || '').toLowerCase();
    return SUPPORTED_EXTENSIONS.has(ext);
  },
  write(inputTags, filePath) {
    const tags = trimTags(inputTags);
    const ext = (filePath.split('.').pop() || '').toLowerCase();
    if (!SUPPORTED_EXTENSIONS.has(ext)) {
      const shown = ext ? ext.toUpperCase() : 'без расширения';
      throw new TagError(`Запись тегов для формата ${shown} не поддерживается.\nПоддерживаются: MP3, M4A/MP4, FLAC, WAV, AIFF.`);
    }
    let data;
    try {
      data = fs.readFileSync(filePath);
    } catch (_) {
      throw new TagError('не удалось прочитать файл');
    }
    let result;
    switch (ext) {
      case 'mp3': result = writeMP3(tags, data); break;
      case 'm4a': case 'm4b': case 'mp4': result = writeMP4(tags, data); break;
      case 'flac': result = writeFLAC(tags, data); break;
      case 'wav': case 'wave': result = writeRIFF(tags, data); break;
      case 'aif': case 'aiff': case 'aifc': result = writeAIFF(tags, data); break;
      default: throw new TagError(`Запись тегов для формата ${ext.toUpperCase()} не поддерживается.`);
    }
    const tmp = filePath + '.theatramp-tmp';
    fs.writeFileSync(tmp, result);
    fs.renameSync(tmp, filePath);
  },
  readTags: readTagsFromFile,
};

function writeMP3(tags, input) {
  if (input.length <= 4) throw new TagError('слишком маленький файл');
  let audioStart = 0;
  if (input[0] === 0x49 && input[1] === 0x44 && input[2] === 0x33) {
    const tagSize = syncsafeValue(input, 6);
    if (tagSize != null) {
      const footer = (input[5] & 0x10) !== 0 ? 10 : 0;
      const total = 10 + tagSize + footer;
      if (total <= input.length) audioStart = total;
    }
  }
  let audioEnd = input.length;
  if (audioEnd - audioStart >= 128) {
    const tail = audioEnd - 128;
    if (input[tail] === 0x54 && input[tail + 1] === 0x41 && input[tail + 2] === 0x47) {
      audioEnd = tail;
    }
  }
  const tag = ID3Tag.build(tags);
  return Buffer.concat([tag, input.subarray(audioStart, audioEnd)]);
}

module.exports = {
  emptyTags,
  trimTags,
  ID3Tag,
  TagIO,
  TagError,
  SUPPORTED_EXTENSIONS,
};
