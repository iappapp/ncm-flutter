/*
 * ncm-decrypt.js — 网易云音乐 NCM 文件纯前端解密
 *
 * 从 ncm.worthsee.com 的前端逻辑（script.js + decrypt.js）中提取并重写为
 * 无依赖、可读的原生 JS。全部在浏览器本地运行，不上传文件。
 *
 * NCM 容器结构（小端序）：
 *   0..8    "CTENFDAM" 魔数
 *   8..10   2 字节未知
 *   +0      u32  key 长度
 *   +len    key 密文（每字节 ^0x64）→ AES-128-ECB 解密 → "neteasecloudmusic" + RC4 密钥(17 字节之后)
 *   +0      u32  元数据长度（可能为 0）
 *   +len    元数据（每字节 ^0x63）→ 去掉前 22 字节 → base64 → AES-128-ECB 解密 → "dj:{json}" 或 "{json}"
 *   +13     4B crc + 1B 版本 + 4B 封面长度 + 4B 保留；再跳过「封面长度」字节
 *   剩余    音频数据：第 i 字节 ^ keybox[i & 0xff]
 *
 * keybox 由 RC4 密钥经 KSA 洗牌再重排生成（与 ncmdump 等工具一致）。
 *
 * AES-128-ECB 不在 WebCrypto 支持范围内，这里自带一个教科书式实现。
 */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.NCM = factory();
})(typeof self !== 'undefined' ? self : this, function () {
  'use strict';

  /* ============================================================
   * 1. AES-128（仅需 ECB 解密，两个固定密钥）
   * ============================================================ */
  const SBOX = new Uint8Array([
    99,124,119,123,242,107,111,197,48,1,103,43,254,215,171,118,202,130,201,125,250,89,71,240,173,212,162,175,156,164,114,192,
    183,253,147,38,54,63,247,204,52,165,229,241,113,216,49,21,4,199,35,195,24,150,5,154,7,18,128,226,235,39,178,117,
    9,131,44,26,27,110,90,160,82,59,214,179,41,227,47,132,83,209,0,237,32,252,177,91,106,203,190,57,74,76,88,207,
    208,239,170,251,67,77,51,133,69,249,2,127,80,60,159,168,81,163,64,143,146,157,56,245,188,182,218,33,16,255,243,210,
    205,12,19,236,95,151,68,23,196,167,126,61,100,93,25,115,96,129,79,220,34,42,144,136,70,238,184,20,222,94,11,219,
    224,50,58,10,73,6,36,92,194,211,172,98,145,149,228,121,231,200,55,109,141,213,78,169,108,86,244,234,101,122,174,8,
    186,120,37,46,28,166,180,198,232,221,116,31,75,189,139,138,112,62,181,102,72,3,246,14,97,53,87,185,134,193,29,158,
    225,248,152,17,105,217,142,148,155,30,135,233,206,85,40,223,140,161,137,13,191,230,66,104,65,153,45,15,176,84,187,22
  ]);
  const INV_SBOX = new Uint8Array(256);
  for (let i = 0; i < 256; i++) INV_SBOX[SBOX[i]] = i;

  function xtime(a) { return ((a << 1) ^ ((a & 0x80) ? 0x1b : 0)) & 0xff; }
  function gmul(a, b) {
    let r = 0;
    for (let i = 0; i < 8; i++) {
      if (b & 1) r ^= a;
      a = xtime(a);
      b >>= 1;
    }
    return r;
  }

  function aes128ExpandKey(key) {
    const rk = new Uint8Array(176);
    rk.set(key);
    let rcon = 1;
    for (let i = 16; i < 176; i += 4) {
      let t0 = rk[i - 4], t1 = rk[i - 3], t2 = rk[i - 2], t3 = rk[i - 1];
      if (i % 16 === 0) {
        const tmp = t0;
        t0 = SBOX[t1] ^ rcon; t1 = SBOX[t2]; t2 = SBOX[t3]; t3 = SBOX[tmp];
        rcon = xtime(rcon);
      }
      rk[i]     = rk[i - 16] ^ t0;
      rk[i + 1] = rk[i - 15] ^ t1;
      rk[i + 2] = rk[i - 14] ^ t2;
      rk[i + 3] = rk[i - 13] ^ t3;
    }
    return rk;
  }

  function addRoundKey(s, rk, round) {
    const o = round * 16;
    for (let i = 0; i < 16; i++) s[i] ^= rk[o + i];
  }

  function invShiftRows(s) {
    // 行 r 循环右移 r 格（列主序：index = c*4 + r）
    const t = s.slice();
    for (let r = 1; r < 4; r++) {
      for (let c = 0; c < 4; c++) {
        s[c * 4 + r] = t[((c - r + 4) & 3) * 4 + r];
      }
    }
  }

  function invSubBytes(s) {
    for (let i = 0; i < 16; i++) s[i] = INV_SBOX[s[i]];
  }

  function invMixColumns(s) {
    for (let c = 0; c < 4; c++) {
      const o = c * 4;
      const a0 = s[o], a1 = s[o + 1], a2 = s[o + 2], a3 = s[o + 3];
      s[o]     = gmul(a0, 14) ^ gmul(a1, 11) ^ gmul(a2, 13) ^ gmul(a3, 9);
      s[o + 1] = gmul(a0, 9)  ^ gmul(a1, 14) ^ gmul(a2, 11) ^ gmul(a3, 13);
      s[o + 2] = gmul(a0, 13) ^ gmul(a1, 9)  ^ gmul(a2, 14) ^ gmul(a3, 11);
      s[o + 3] = gmul(a0, 11) ^ gmul(a1, 13) ^ gmul(a2, 9)  ^ gmul(a3, 14);
    }
  }

  function aes128DecryptBlock(keySchedule, block) {
    const s = new Uint8Array(block); // 拷贝：不能依赖 Buffer#slice 之类的视图行为
    addRoundKey(s, keySchedule, 10);
    for (let round = 9; round >= 1; round--) {
      invShiftRows(s);
      invSubBytes(s);
      addRoundKey(s, keySchedule, round);
      invMixColumns(s);
    }
    invShiftRows(s);
    invSubBytes(s);
    addRoundKey(s, keySchedule, 0);
    return s;
  }

  /** 解密一段 AES-128-ECB 密文并去掉 PKCS#7 填充 */
  function aes128EcbDecrypt(cipher, key) {
    if (cipher.length === 0 || cipher.length % 16 !== 0) throw new Error('AES 密文长度非法');
    const ks = aes128ExpandKey(key);
    const out = new Uint8Array(cipher.length);
    for (let i = 0; i < cipher.length; i += 16) {
      out.set(aes128DecryptBlock(ks, cipher.subarray(i, i + 16)), i);
    }
    const pad = out[out.length - 1];
    if (pad < 1 || pad > 16) return out; // 填充异常时宽容处理
    return out.subarray(0, out.length - pad);
  }

  /* ============================================================
   * 2. 小工具
   * ============================================================ */
  const textDecoder = new TextDecoder('utf-8');
  const textEncoder = new TextEncoder();

  function asciiBytes(str) {
    const a = new Uint8Array(str.length);
    for (let i = 0; i < str.length; i++) a[i] = str.charCodeAt(i) & 0xff;
    return a;
  }
  function hexBytes(hex) {
    const a = new Uint8Array(hex.length / 2);
    for (let i = 0; i < a.length; i++) a[i] = parseInt(hex.substr(i * 2, 2), 16);
    return a;
  }
  function startsWith(u8, str) {
    if (u8.length < str.length) return false;
    for (let i = 0; i < str.length; i++) if (u8[i] !== str.charCodeAt(i)) return false;
    return true;
  }

  const B64_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  const B64_MAP = {};
  for (let i = 0; i < 64; i++) B64_MAP[B64_CHARS[i]] = i;

  function base64Decode(str) {
    let clean = str.replace(/[^A-Za-z0-9+/]/g, '');
    const out = new Uint8Array((clean.length * 3) >> 2);
    let o = 0, buffer = 0, bits = 0;
    for (let i = 0; i < clean.length; i++) {
      buffer = (buffer << 6) | B64_MAP[clean[i]];
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        out[o++] = (buffer >> bits) & 0xff;
      }
    }
    return out.subarray(0, o);
  }

  // 原站 decrypt.js 中写死的两把 AES 密钥
  const KEY_CIPHER = hexBytes('687a4852416d736f356b496e62617857');       // "hzHRAmso5kInbaxW"
  const META_CIPHER = hexBytes('2331346C6A6B5F215C5D2630553C2728');      // 元数据 AES 密钥

  /* ============================================================
   * 3. NCM 解析
   * ============================================================ */

  /** 由 RC4 密钥生成 256 字节 keybox（原站 _getKeyBox 的逻辑） */
  function buildKeyBox(key) {
    const box = new Uint8Array(256);
    for (let i = 0; i < 256; i++) box[i] = i;
    let j = 0;
    for (let i = 0; i < 256; i++) {
      j = (box[i] + j + key[i % key.length]) & 0xff;
      const t = box[i]; box[i] = box[j]; box[j] = t;
    }
    const map = new Uint8Array(256);
    for (let t = 0; t < 256; t++) {
      const k = (t + 1) & 0xff;
      const i = box[k];
      const n = box[(k + i) & 0xff];
      map[t] = box[(i + n) & 0xff];
    }
    return map;
  }

  const MIME = {
    mp3: 'audio/mpeg',
    flac: 'audio/flac',
    m4a: 'audio/mp4',
    ogg: 'audio/ogg',
    wav: 'audio/wav'
  };

  function sniffFormat(audio) {
    if (startsWith(audio, 'fLaC')) return 'flac';
    if (startsWith(audio, 'OggS')) return 'ogg';
    if (startsWith(audio, 'RIFF')) return 'wav';
    if (startsWith(audio, 'ID3')) {
      // 有些 FLAC 前面挂了一个 ID3v2 标签，跳过它再看真实魔数
      const inner = stripId3v2(audio);
      if (inner !== audio && startsWith(inner, 'fLaC')) return 'flac';
      return 'mp3';
    }
    if (audio.length > 1 && audio[0] === 0xff && (audio[1] & 0xe0) === 0xe0) return 'mp3';
    return '';
  }

  /**
   * 解密 NCM 文件。
   * @param {Uint8Array} buf 文件内容
   * @param {string} filename 原始文件名（用于兜底曲名）
   * @returns {{audio: Uint8Array, meta: object, ext: string}}
   */
  function decryptNCM(buf, filename) {
    if (!(buf instanceof Uint8Array)) throw new Error('输入必须是 Uint8Array');
    if (buf.length < 12) throw new Error('文件过小，不是有效的 NCM 文件');
    if (!startsWith(buf, 'CTENFDAM')) throw new Error('文件头不是 CTENFDAM，不是有效的 NCM 文件');

    const view = new DataView(buf.buffer, buf.byteOffset, buf.byteLength);
    let off = 10; // 跳过魔数 + 2 字节未知

    // --- 3.1 RC4 密钥 ---
    const keyLen = view.getUint32(off, true); off += 4;
    if (off + keyLen > buf.length) throw new Error('NCM 文件已损坏（密钥区越界）');
    const keyEnc = buf.subarray(off, off + keyLen).map(function (b) { return b ^ 0x64; });
    off += keyLen;
    const keyPlain = aes128EcbDecrypt(keyEnc, KEY_CIPHER);
    // 明文前 17 字节是 "neteasecloudmusic"
    const rc4Key = keyPlain.subarray(17);
    if (rc4Key.length === 0) throw new Error('NCM 密钥解析失败');
    const keybox = buildKeyBox(rc4Key);

    // --- 3.2 元数据 ---
    let meta = {};
    const metaLen = view.getUint32(off, true); off += 4;
    if (metaLen > 0) {
      if (off + metaLen > buf.length) throw new Error('NCM 文件已损坏（元数据区越界）');
      const metaEnc = buf.subarray(off, off + metaLen).map(function (b) { return b ^ 0x63; });
      off += metaLen;
      try {
        // 形如 "163 key(Don't modify):<base64>"
        const b64 = textDecoder.decode(metaEnc.subarray(22));
        const plain = textDecoder.decode(aes128EcbDecrypt(base64Decode(b64), META_CIPHER));
        const colon = plain.indexOf(':');
        const payload = JSON.parse(plain.slice(colon + 1));
        meta = plain.slice(0, colon) === 'dj' ? (payload.mainMusic || payload) : payload;
      } catch (e) {
        meta = {}; // 元数据损坏不影响音频解密
      }
    }

    // --- 3.3 跳过封面区（4B crc + 1B 版本 + 4B 封面长度 + 4B 保留） ---
    if (off + 13 > buf.length) throw new Error('NCM 文件已损坏（封面区越界）');
    const picLen = view.getUint32(off + 5, true);
    off += 13 + picLen;
    if (off >= buf.length) throw new Error('NCM 文件不含音频数据');

    // --- 3.4 音频逐字节 XOR ---
    const enc = buf.subarray(off);
    const audio = new Uint8Array(enc.length);
    for (let i = 0; i < enc.length; i++) audio[i] = enc[i] ^ keybox[i & 0xff];

    // --- 3.5 判定真实格式 ---
    let ext = sniffFormat(audio);
    if (!ext && meta.format && MIME[meta.format]) ext = meta.format;
    if (!ext) throw new Error('解出的音频格式无法识别');

    // --- 3.6 组织曲目信息（与站点的兜底规则一致）---
    const baseName = filename.replace(/\.[^.]*$/, '');
    // 文件名本身已带目标后缀（如 "song.mp3.ncm"）时不再重复追加
    const outBase = baseName.toLowerCase().endsWith('.' + ext)
      ? baseName.slice(0, baseName.length - ext.length - 1)
      : baseName;
    const dash = outBase.indexOf('-');
    let title = meta.musicName || '';
    let artist = Array.isArray(meta.artist)
      ? meta.artist.map(function (a) { return Array.isArray(a) ? a[0] : String(a); }).filter(Boolean).join(' / ')
      : (meta.artist || '');
    if (!title && dash > 0) title = outBase.slice(dash + 1).trim();
    if (!title) title = outBase;
    if (!artist && dash > 0 && outBase.slice(0, dash).trim()) artist = outBase.slice(0, dash).trim();

    return {
      audio: audio,
      ext: ext,
      info: {
        title: title,
        artist: artist,
        album: meta.album || '',
        albumPic: typeof meta.albumPic === 'string' ? meta.albumPic : '',
        baseName: outBase
      }
    };
  }

  /* ============================================================
   * 4. 元数据写回
   * ============================================================ */

  function utf16le(text) {
    const out = new Uint8Array(text.length * 2);
    for (let i = 0; i < text.length; i++) {
      const c = text.charCodeAt(i);
      out[i * 2] = c & 0xff;
      out[i * 2 + 1] = (c >> 8) & 0xff;
    }
    return out;
  }

  function concatBytes(parts) {
    let len = 0;
    for (let i = 0; i < parts.length; i++) len += parts[i].length;
    const out = new Uint8Array(len);
    let o = 0;
    for (let i = 0; i < parts.length; i++) { out.set(parts[i], o); o += parts[i].length; }
    return out;
  }

  function u32be(n) {
    return new Uint8Array([(n >>> 24) & 0xff, (n >>> 16) & 0xff, (n >>> 8) & 0xff, n & 0xff]);
  }
  function u32le(n) {
    return new Uint8Array([n & 0xff, (n >>> 8) & 0xff, (n >>> 16) & 0xff, (n >>> 24) & 0xff]);
  }
  function u24be(n) {
    return new Uint8Array([(n >>> 16) & 0xff, (n >>> 8) & 0xff, n & 0xff]);
  }
  function syncsafe(n) {
    return new Uint8Array([(n >>> 21) & 0x7f, (n >>> 14) & 0x7f, (n >>> 7) & 0x7f, n & 0x7f]);
  }

  /** 去掉已有的 ID3v2 标签 */
  function stripId3v2(u8) {
    if (u8.length >= 10 && u8[0] === 0x49 && u8[1] === 0x44 && u8[2] === 0x33 && u8[3] < 0xff) {
      const size = ((u8[6] & 0x7f) << 21) | ((u8[7] & 0x7f) << 14) | ((u8[8] & 0x7f) << 7) | (u8[9] & 0x7f);
      const footer = (u8[5] & 0x10) ? 10 : 0;
      if (10 + size + footer <= u8.length) return u8.subarray(10 + size + footer);
    }
    return u8;
  }

  /** 写 ID3v2.3 标签（UTF-16LE 文本帧，与原站 browser-id3-writer 的格式一致） */
  function writeId3v23(audio, info, cover) {
    const body = stripId3v2(audio);
    const frames = [];

    function textFrame(id, text) {
      if (!text) return;
      const payload = concatBytes([new Uint8Array([1, 0xff, 0xfe]), utf16le(text)]);
      frames.push(concatBytes([asciiBytes(id), u32be(payload.length), new Uint8Array([0, 0]), payload]));
    }
    textFrame('TIT2', info.title);
    textFrame('TPE1', info.artist);
    textFrame('TALB', info.album);

    if (cover && cover.data && cover.data.length) {
      const mime = cover.mime || 'image/jpeg';
      const payload = concatBytes([
        new Uint8Array([0]),            // ISO-8859-1
        asciiBytes(mime), new Uint8Array([0]),
        new Uint8Array([3]),            // 封面（正面）
        new Uint8Array([0]),            // 空描述
        cover.data
      ]);
      frames.push(concatBytes([asciiBytes('APIC'), u32be(payload.length), new Uint8Array([0, 0]), payload]));
    }

    const framesBytes = concatBytes(frames);
    const padding = new Uint8Array(1024);
    const tagSize = framesBytes.length + padding.length;
    const header = concatBytes([
      new Uint8Array([0x49, 0x44, 0x33, 3, 0, 0]),
      syncsafe(tagSize)
    ]);
    return concatBytes([header, framesBytes, padding, body]);
  }

  /* ---------- FLAC：改写 VORBIS_COMMENT / PICTURE 元数据块 ---------- */

  function parseFlacBlocks(flac) {
    const blocks = [];
    let p = 4; // 跳过 "fLaC"
    while (p + 4 <= flac.length) {
      const hdr = flac[p];
      const type = hdr & 0x7f;
      const len = (flac[p + 1] << 16) | (flac[p + 2] << 8) | flac[p + 3];
      if (p + 4 + len > flac.length) return null; // 结构损坏
      blocks.push({ type: type, data: flac.subarray(p + 4, p + 4 + len) });
      p += 4 + len;
      if (hdr & 0x80) break; // last-block
    }
    return { blocks: blocks, audioOffset: p };
  }

  function parseVorbisComment(data) {
    const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
    let o = 0;
    const vlen = view.getUint32(o, true); o += 4;
    const vendor = textDecoder.decode(data.subarray(o, o + vlen)); o += vlen;
    const count = view.getUint32(o, true); o += 4;
    const comments = [];
    for (let i = 0; i < count && o + 4 <= data.length; i++) {
      const l = view.getUint32(o, true); o += 4;
      comments.push(textDecoder.decode(data.subarray(o, o + l)));
      o += l;
    }
    return { vendor: vendor, comments: comments };
  }

  function buildVorbisComment(vendor, comments) {
    const vendorBytes = textEncoder.encode(vendor);
    const parts = [u32le(vendorBytes.length), vendorBytes, u32le(comments.length)];
    for (let i = 0; i < comments.length; i++) {
      const b = textEncoder.encode(comments[i]);
      parts.push(u32le(b.length), b);
    }
    let len = 0;
    for (let i = 0; i < parts.length; i++) len += parts[i].length;
    return concatBytes(parts);
  }

  function buildPictureBlock(cover) {
    const mime = textEncoder.encode(cover.mime || 'image/jpeg');
    const parts = [
      u32be(3),                        // 图片类型：封面（正面）
      u32be(mime.length), mime,
      u32be(0),                        // 描述长度
      u32be(cover.width || 0),
      u32be(cover.height || 0),
      u32be(24),                       // 色深
      u32be(0),                        // 调色板颜色数
      u32be(cover.data.length),
      cover.data
    ];
    let len = 0;
    for (let i = 0; i < parts.length; i++) len += parts[i].length;
    return concatBytes(parts);
  }

  function writeFlacMeta(flac, info, cover) {
    const parsed = parseFlacBlocks(flac);
    if (!parsed) return flac; // 结构异常时原样返回
    const blocks = parsed.blocks.slice();
    const audio = flac.subarray(parsed.audioOffset);

    // 1) VORBIS_COMMENT：保留原注释，替换 TITLE/ARTIST/ALBUM
    let vcIndex = -1, old = null;
    for (let i = 0; i < blocks.length; i++) if (blocks[i].type === 4) { vcIndex = i; break; }
    if (vcIndex >= 0) { old = parseVorbisComment(blocks[vcIndex].data); }
    const vendor = old ? old.vendor : 'ncm-decrypt';
    const rest = (old ? old.comments : []).filter(function (c) {
      const k = c.split('=')[0].toUpperCase();
      return k !== 'TITLE' && k !== 'ARTIST' && k !== 'ALBUM';
    });
    const fresh = [];
    if (info.title) fresh.push('TITLE=' + info.title);
    if (info.artist) fresh.push('ARTIST=' + info.artist);
    if (info.album) fresh.push('ALBUM=' + info.album);
    const comments = fresh.concat(rest);
    const vcData = buildVorbisComment(vendor, comments);
    if (vcIndex >= 0) blocks[vcIndex] = { type: 4, data: vcData };
    else blocks.splice(1, 0, { type: 4, data: vcData }); // 紧跟 STREAMINFO

    // 2) PICTURE：有封面就写入（替换已有）
    if (cover && cover.data && cover.data.length) {
      const picData = buildPictureBlock(cover);
      let picIndex = -1;
      for (let i = 0; i < blocks.length; i++) if (blocks[i].type === 6) { picIndex = i; break; }
      if (picIndex >= 0) blocks[picIndex] = { type: 6, data: picData };
      else blocks.push({ type: 6, data: picData });
    }

    // 3) 重新组装
    const out = [asciiBytes('fLaC')];
    for (let i = 0; i < blocks.length; i++) {
      const last = i === blocks.length - 1;
      out.push(new Uint8Array([(last ? 0x80 : 0) | blocks[i].type]), u24be(blocks[i].data.length), blocks[i].data);
    }
    out.push(audio);
    return concatBytes(out);
  }

  /* ============================================================
   * 5. 封面（可选）：尝试从网易云 CDN 拉取，失败静默跳过
   * ============================================================ */
  async function fetchCover(url) {
    if (!url || typeof fetch !== 'function') return null;
    try {
      const u = url.replace(/^http:\/\//, 'https://');
      const full = u + (u.indexOf('?') >= 0 ? '' : '?param=500y500');
      const ctrl = typeof AbortController !== 'undefined' ? new AbortController() : null;
      const timer = ctrl ? setTimeout(function () { ctrl.abort(); }, 5000) : null;
      const resp = await fetch(full, ctrl ? { signal: ctrl.signal } : undefined);
      if (timer) clearTimeout(timer);
      if (!resp.ok) return null;
      const buf = new Uint8Array(await resp.arrayBuffer());
      if (buf.length < 16) return null;
      const mime = resp.headers.get('Content-Type') || sniffImageMime(buf) || 'image/jpeg';
      let width = 0, height = 0;
      if (typeof createImageBitmap === 'function') {
        try {
          const bmp = await createImageBitmap(new Blob([buf]));
          width = bmp.width; height = bmp.height;
          if (bmp.close) bmp.close();
        } catch (e) { /* 尺寸未知时置 0，FLAC 规范允许 */ }
      }
      return { data: buf, mime: mime, width: width, height: height };
    } catch (e) {
      return null;
    }
  }

  function sniffImageMime(b) {
    if (b[0] === 0x89 && b[1] === 0x50) return 'image/png';
    if (b[0] === 0xff && b[1] === 0xd8) return 'image/jpeg';
    if (b[0] === 0x47 && b[1] === 0x49) return 'image/gif';
    if (b[0] === 0x52 && b[1] === 0x49 && b[8] === 0x57) return 'image/webp';
    return '';
  }

  /* ============================================================
   * 6. 对外主入口
   * ============================================================ */

  /**
   * 解密一个 NCM 文件并写回标签。
   * @param {string} name 原始文件名
   * @param {ArrayBuffer|Uint8Array} data 文件内容
   * @param {{fetchCover?: boolean}} [opts]
   * @returns {Promise<{title,artist,album,ext,mime,fileName,data,cover}>}
   */
  async function decryptFile(name, data, opts) {
    opts = opts || {};
    const buf = data instanceof Uint8Array ? data : new Uint8Array(data);
    const r = decryptNCM(buf, name);
    let cover = null;
    if (opts.fetchCover !== false && r.info.albumPic) {
      cover = await fetchCover(r.info.albumPic);
    }
    let out;
    if (r.ext === 'mp3') out = writeId3v23(r.audio, r.info, cover);
    else if (r.ext === 'flac') out = writeFlacMeta(r.audio, r.info, cover);
    else out = r.audio;

    return {
      title: r.info.title,
      artist: r.info.artist,
      album: r.info.album,
      ext: r.ext,
      mime: MIME[r.ext] || 'application/octet-stream',
      fileName: r.info.baseName + '.' + r.ext,
      data: out,
      cover: cover
    };
  }

  /* ============================================================
   * 7. 纯 JS ZIP 打包（store 存储，不压缩——音频本就压不动）
   * ============================================================ */
  const CRC_TABLE = (function () {
    const t = new Uint32Array(256);
    for (let n = 0; n < 256; n++) {
      let c = n;
      for (let k = 0; k < 8; k++) c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
      t[n] = c >>> 0;
    }
    return t;
  })();

  function crc32(u8) {
    let c = 0xffffffff;
    for (let i = 0; i < u8.length; i++) c = CRC_TABLE[(c ^ u8[i]) & 0xff] ^ (c >>> 8);
    return (c ^ 0xffffffff) >>> 0;
  }

  /** entries: [{name: 'a.mp3', data: Uint8Array}] → Uint8Array(ZIP) */
  function buildZip(entries) {
    const now = new Date();
    const dosTime = ((now.getHours() << 11) | (now.getMinutes() << 5) | (now.getSeconds() >> 1)) & 0xffff;
    const dosDate = (((now.getFullYear() - 1980) << 9) | ((now.getMonth() + 1) << 5) | now.getDate()) & 0xffff;

    const chunks = [];
    const central = [];
    let offset = 0;

    for (let i = 0; i < entries.length; i++) {
      const nameBytes = textEncoder.encode(entries[i].name);
      const data = entries[i].data;
      const crc = crc32(data);
      const size = data.length;

      const local = new Uint8Array(30 + nameBytes.length);
      const lv = new DataView(local.buffer);
      lv.setUint32(0, 0x04034b50, true);   // 签名
      lv.setUint16(4, 20, true);           // 版本
      lv.setUint16(6, 0x0800, true);       // 标志：UTF-8 文件名
      lv.setUint16(8, 0, true);            // 存储方式：store
      lv.setUint16(10, dosTime, true);
      lv.setUint16(12, dosDate, true);
      lv.setUint32(14, crc, true);
      lv.setUint32(18, size, true);
      lv.setUint32(22, size, true);
      lv.setUint16(26, nameBytes.length, true);
      lv.setUint16(28, 0, true);
      local.set(nameBytes, 30);
      chunks.push(local, data);

      const cd = new Uint8Array(46 + nameBytes.length);
      const cv = new DataView(cd.buffer);
      cv.setUint32(0, 0x02014b50, true);
      cv.setUint16(4, 20, true);           // 生成版本
      cv.setUint16(6, 20, true);           // 所需版本
      cv.setUint16(8, 0x0800, true);
      cv.setUint16(10, 0, true);
      cv.setUint16(12, dosTime, true);
      cv.setUint16(14, dosDate, true);
      cv.setUint32(16, crc, true);
      cv.setUint32(20, size, true);
      cv.setUint32(24, size, true);
      cv.setUint16(28, nameBytes.length, true);
      // 30..41: 额外/注释/磁盘/内部属性 全为 0
      cv.setUint32(42, offset, true);      // 本地头偏移
      cd.set(nameBytes, 46);
      central.push(cd);

      offset += local.length + size;
    }

    const centralSize = central.reduce(function (s, c) { return s + c.length; }, 0);
    const eocd = new Uint8Array(22);
    const ev = new DataView(eocd.buffer);
    ev.setUint32(0, 0x06054b50, true);
    ev.setUint16(8, entries.length, true);
    ev.setUint16(10, entries.length, true);
    ev.setUint32(12, centralSize, true);
    ev.setUint32(16, offset, true);

    const all = chunks.concat(central, [eocd]);
    let total = 0;
    for (let i = 0; i < all.length; i++) total += all[i].length;
    const out = new Uint8Array(total);
    let o = 0;
    for (let i = 0; i < all.length; i++) { out.set(all[i], o); o += all[i].length; }
    return out;
  }

  return {
    decryptNCM: decryptNCM,
    decryptFile: decryptFile,
    buildZip: buildZip,
    crc32: crc32,
    _aes128EcbDecrypt: aes128EcbDecrypt,
    _buildKeyBox: buildKeyBox
  };
});
