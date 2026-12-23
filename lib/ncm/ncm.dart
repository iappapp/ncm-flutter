// NCM 容器解析与解密。
//
// 容器布局（小端序），与 ncm-decrypt.js 的 decryptNCM 逐位一致：
//   0..8    "CTENFDAM" 魔数
//   8..10   2 字节未知
//   +0      u32  key 长度
//   +len    key 密文（每字节 ^0x64）→ AES-128-ECB → 明文 = "neteasecloudmusic" + RC4 密钥
//   +0      u32  元数据长度（可能为 0）
//   +len    元数据（每字节 ^0x63）→ 去掉前 22 字节 → base64 → AES-128-ECB → "dj:{json}" 或 "{json}"
//   +13     4B crc + 1B 版本 + 4B 封面长度 + 4B 保留；再跳过「封面长度」字节
//   剩余    音频数据：第 i 字节 ^ keybox[i & 0xff]

import 'dart:convert';
import 'dart:typed_data';

import 'aes128.dart';
import 'bytes.dart';

/// 原站 decrypt.js 中写死的两把 AES 密钥。
final Uint8List _keyCipher = hexBytes(
  '687a4852416d736f356b496e62617857',
); // "hzHRAmso5kInbaxW"
final Uint8List _metaCipher = hexBytes('2331346C6A6B5F215C5D2630553C2728');

const Map<String, String> kMimeByExt = {
  'mp3': 'audio/mpeg',
  'flac': 'audio/flac',
  'm4a': 'audio/mp4',
  'ogg': 'audio/ogg',
  'wav': 'audio/wav',
};

/// 由 RC4 密钥生成 256 字节 keybox（原站 `_getKeyBox` 的逻辑）。
Uint8List buildKeyBox(Uint8List key) {
  final box = Uint8List(256);
  for (var i = 0; i < 256; i++) {
    box[i] = i;
  }
  var j = 0;
  for (var i = 0; i < 256; i++) {
    j = (box[i] + j + key[i % key.length]) & 0xff;
    final t = box[i];
    box[i] = box[j];
    box[j] = t;
  }
  final map = Uint8List(256);
  for (var t = 0; t < 256; t++) {
    final k = (t + 1) & 0xff;
    final i = box[k];
    final n = box[(k + i) & 0xff];
    map[t] = box[(i + n) & 0xff];
  }
  return map;
}

/// 去掉已有的 ID3v2 标签，返回剩余部分（可能是原视图）。
Uint8List stripId3v2(Uint8List u8) {
  if (u8.length >= 10 &&
      u8[0] == 0x49 &&
      u8[1] == 0x44 &&
      u8[2] == 0x33 &&
      u8[3] < 0xff) {
    final size =
        ((u8[6] & 0x7f) << 21) |
        ((u8[7] & 0x7f) << 14) |
        ((u8[8] & 0x7f) << 7) |
        (u8[9] & 0x7f);
    final footer = (u8[5] & 0x10) != 0 ? 10 : 0;
    if (10 + size + footer <= u8.length) {
      return Uint8List.sublistView(u8, 10 + size + footer);
    }
  }
  return u8;
}

String sniffFormat(Uint8List audio) {
  if (startsWithBytes(audio, 'fLaC')) return 'flac';
  if (startsWithBytes(audio, 'OggS')) return 'ogg';
  if (startsWithBytes(audio, 'RIFF')) return 'wav';
  // ISO BMFF（M4A / MP4）：第 4..8 字节是 ftyp box
  if (audio.length >= 8 &&
      audio[4] == 0x66 &&
      audio[5] == 0x74 &&
      audio[6] == 0x79 &&
      audio[7] == 0x70) {
    return 'm4a';
  }
  if (startsWithBytes(audio, 'ID3')) {
    // 有些 FLAC 前面挂了一个 ID3v2 标签，跳过它再看真实魔数
    final inner = stripId3v2(audio);
    if (!identical(inner, audio) && startsWithBytes(inner, 'fLaC'))
      return 'flac';
    return 'mp3';
  }
  if (audio.length > 1 && audio[0] == 0xff && (audio[1] & 0xe0) == 0xe0) {
    return 'mp3';
  }
  return '';
}

/// 曲目信息（来自 NCM 元数据或文件名兜底）。
class NcmTrackInfo {
  const NcmTrackInfo({
    required this.title,
    required this.artist,
    required this.album,
    required this.albumPic,
    required this.baseName,
  });

  final String title;
  final String artist;
  final String album;
  final String albumPic;

  /// 已去掉 .ncm 与重复目标后缀的输出文件基名。
  final String baseName;
}

/// NCM 解密结果（未写标签的原始音频）。
class NcmDecoded {
  const NcmDecoded({
    required this.audio,
    required this.ext,
    required this.info,
  });

  final Uint8List audio;
  final String ext;
  final NcmTrackInfo info;
}

/// 解密 NCM 文件。
///
/// [buf] 文件内容；[filename] 原始文件名（用于兜底曲名）。
/// 抛出带中文说明的 [FormatException]。
NcmDecoded decryptNcm(Uint8List buf, String filename) {
  if (buf.length < 12) {
    throw const FormatException('文件过小，不是有效的 NCM 文件');
  }
  if (!startsWithBytes(buf, 'CTENFDAM')) {
    throw const FormatException('文件头不是 CTENFDAM，不是有效的 NCM 文件');
  }

  var off = 10; // 跳过魔数 + 2 字节未知

  // --- 3.1 RC4 密钥 ---
  if (off + 4 > buf.length) {
    throw const FormatException('NCM 文件已损坏（密钥区越界）');
  }
  final keyLen = readU32le(buf, off);
  off += 4;
  if (off + keyLen > buf.length) {
    throw const FormatException('NCM 文件已损坏（密钥区越界）');
  }
  final keyEnc = Uint8List(keyLen);
  for (var i = 0; i < keyLen; i++) {
    keyEnc[i] = buf[off + i] ^ 0x64;
  }
  off += keyLen;
  final keyPlain = aes128EcbDecrypt(keyEnc, _keyCipher);
  // 明文前 17 字节是 "neteasecloudmusic"
  if (keyPlain.length <= 17) {
    throw const FormatException('NCM 密钥解析失败');
  }
  final rc4Key = Uint8List.sublistView(keyPlain, 17);
  final keybox = buildKeyBox(rc4Key);

  // --- 3.2 元数据 ---
  Map<String, dynamic> meta = const {};
  if (off + 4 > buf.length) {
    throw const FormatException('NCM 文件已损坏（元数据区越界）');
  }
  final metaLen = readU32le(buf, off);
  off += 4;
  if (metaLen > 0) {
    if (off + metaLen > buf.length) {
      throw const FormatException('NCM 文件已损坏（元数据区越界）');
    }
    final metaEnc = Uint8List(metaLen);
    for (var i = 0; i < metaLen; i++) {
      metaEnc[i] = buf[off + i] ^ 0x63;
    }
    off += metaLen;
    try {
      // 形如 "163 key(Don't modify):<base64>"
      if (metaEnc.length <= 22) throw const FormatException('元数据过短');
      final b64 = utf8.decode(
        Uint8List.sublistView(metaEnc, 22),
        allowMalformed: true,
      );
      final plain = utf8.decode(
        aes128EcbDecrypt(base64DecodeLoose(b64), _metaCipher),
        allowMalformed: true,
      );
      final colon = plain.indexOf(':');
      final payload = jsonDecode(plain.substring(colon + 1));
      if (payload is Map<String, dynamic>) {
        if (plain.substring(0, colon) == 'dj') {
          final main = payload['mainMusic'];
          meta = main is Map<String, dynamic> ? main : payload;
        } else {
          meta = payload;
        }
      }
    } catch (_) {
      meta = const {}; // 元数据损坏不影响音频解密
    }
  }

  // --- 3.3 跳过封面区（4B crc + 1B 版本 + 4B 封面长度 + 4B 保留） ---
  if (off + 13 > buf.length) {
    throw const FormatException('NCM 文件已损坏（封面区越界）');
  }
  final picLen = readU32le(buf, off + 5);
  off += 13 + picLen;
  if (off >= buf.length) {
    throw const FormatException('NCM 文件不含音频数据');
  }

  // --- 3.4 音频逐字节 XOR ---
  final n = buf.length - off;
  final audio = Uint8List(n);
  for (var i = 0; i < n; i++) {
    audio[i] = buf[off + i] ^ keybox[i & 0xff];
  }

  // --- 3.5 判定真实格式 ---
  var ext = sniffFormat(audio);
  if (ext.isEmpty) {
    final fmt = meta['format'];
    if (fmt is String && kMimeByExt.containsKey(fmt.toLowerCase())) {
      ext = fmt.toLowerCase();
    }
  }
  if (ext.isEmpty) {
    throw const FormatException('解出的音频格式无法识别');
  }

  // --- 3.6 组织曲目信息（与站点的兜底规则一致）---
  final baseName = filename.replaceAll(RegExp(r'\.[^.]*$'), '');
  final lowerBase = baseName.toLowerCase();
  // 文件名本身已带目标后缀（如 "song.mp3.ncm"）时不再重复追加
  final outBase = lowerBase.endsWith('.$ext')
      ? baseName.substring(0, baseName.length - ext.length - 1)
      : baseName;

  final dash = outBase.indexOf('-');
  var title = meta['musicName'] is String ? meta['musicName'] as String : '';
  var artist = _joinArtists(meta['artist']);
  if (title.isEmpty && dash > 0) title = outBase.substring(dash + 1).trim();
  if (title.isEmpty) title = outBase;
  if (artist.isEmpty &&
      dash > 0 &&
      outBase.substring(0, dash).trim().isNotEmpty) {
    artist = outBase.substring(0, dash).trim();
  }

  return NcmDecoded(
    audio: audio,
    ext: ext,
    info: NcmTrackInfo(
      title: title,
      artist: artist,
      album: meta['album'] is String ? meta['album'] as String : '',
      albumPic: meta['albumPic'] is String ? meta['albumPic'] as String : '',
      baseName: outBase,
    ),
  );
}

String _joinArtists(dynamic artist) {
  if (artist is List) {
    final parts = <String>[];
    for (final a in artist) {
      if (a is List) {
        if (a.isNotEmpty && a.first != null) parts.add('${a.first}');
      } else if (a != null) {
        final s = '$a';
        if (s.isNotEmpty) parts.add(s);
      }
    }
    return parts.where((s) => s.isNotEmpty).join(' / ');
  }
  if (artist is String) return artist;
  return '';
}
