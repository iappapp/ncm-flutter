// 对外主入口：解密一个 NCM 文件并写回标签（含可选封面拉取）。
// 对应 ncm-decrypt.js 的 decryptFile。

import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'ncm.dart';
import 'tags.dart';

export 'aes128.dart';
export 'bytes.dart';
export 'ncm.dart';
export 'tags.dart';
export 'zip.dart';

/// 一个完成转换的曲目。
class NcmResult {
  const NcmResult({
    required this.title,
    required this.artist,
    required this.album,
    required this.ext,
    required this.mime,
    required this.fileName,
    required this.data,
    required this.cover,
  });

  final String title;
  final String artist;
  final String album;

  /// 'mp3' / 'flac' / 'm4a' / 'ogg' / 'wav'
  final String ext;
  final String mime;

  /// 建议的输出文件名（如 "晴天.mp3"）。
  final String fileName;

  /// 写回标签后的完整音频字节。
  final Uint8List data;

  /// 嵌入的封面（可能为 null）。
  final CoverImage? cover;
}

/// 从字节魔数猜图片 MIME。
String sniffImageMime(Uint8List b) {
  if (b.length >= 2 && b[0] == 0x89 && b[1] == 0x50) return 'image/png';
  if (b.length >= 2 && b[0] == 0xff && b[1] == 0xd8) return 'image/jpeg';
  if (b.length >= 2 && b[0] == 0x47 && b[1] == 0x49) return 'image/gif';
  if (b.length >= 9 && b[0] == 0x52 && b[1] == 0x49 && b[8] == 0x57) {
    return 'image/webp';
  }
  return '';
}

/// 尝试从网易云 CDN 拉取封面，失败静默返回 null（与原站行为一致）。
Future<CoverImage?> fetchCoverUrl(String url, {http.Client? client}) async {
  if (url.isEmpty) return null;
  final own = client == null;
  final c = client ?? http.Client();
  try {
    final u = url.replaceFirst(RegExp(r'^http://'), 'https://');
    final full = u.contains('?') ? u : '$u?param=500y500';
    final resp = await c
        .get(Uri.parse(full))
        .timeout(const Duration(seconds: 5));
    if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
    final bytes = resp.bodyBytes;
    if (bytes.length < 16) return null;
    final headerMime = resp.headers['content-type'] ?? '';
    final mime = headerMime.isNotEmpty
        ? headerMime.split(';').first.trim()
        : (sniffImageMime(bytes).isNotEmpty
              ? sniffImageMime(bytes)
              : 'image/jpeg');
    return CoverImage(data: bytes, mime: mime);
  } catch (_) {
    return null;
  } finally {
    if (own) c.close();
  }
}

/// 解密一个 NCM 文件并写回标签。
///
/// [name] 原始文件名；[data] 文件内容。
/// 设置 [fetchCover] 为 false 可跳过网络封面拉取（默认开启，失败不影响结果）。
Future<NcmResult> decryptFile(
  String name,
  Uint8List data, {
  bool fetchCover = true,
  http.Client? client,
}) async {
  final r = decryptNcm(data, name);
  CoverImage? cover;
  if (fetchCover && r.info.albumPic.isNotEmpty) {
    cover = await fetchCoverUrl(r.info.albumPic, client: client);
  }
  final Uint8List out;
  if (r.ext == 'mp3') {
    out = writeId3v23(r.audio, r.info, cover);
  } else if (r.ext == 'flac') {
    out = writeFlacMeta(r.audio, r.info, cover);
  } else {
    out = r.audio;
  }

  return NcmResult(
    title: r.info.title,
    artist: r.info.artist,
    album: r.info.album,
    ext: r.ext,
    mime: kMimeByExt[r.ext] ?? 'application/octet-stream',
    fileName: '${r.info.baseName}.${r.ext}',
    data: out,
    cover: cover,
  );
}
