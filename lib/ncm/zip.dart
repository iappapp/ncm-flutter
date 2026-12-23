// ZIP 打包：deflate 压缩（基于 archive；桌面端用系统 zlib，Web 端用纯 Dart deflate）。
// 三端共用同一实现：本地头 + 中央目录 + EOCD，UTF-8 文件名标志。

import 'dart:typed_data';

import 'package:archive/archive.dart';

/// 标准 CRC32（与 JS 参考实现一致）。
int crc32(Uint8List u8) => getCrc32(u8);

class ZipEntry {
  const ZipEntry(this.name, this.data);
  final String name;
  final Uint8List data;
}

/// 把若干条目打成一个 deflate 压缩的 ZIP 文件。
Uint8List buildZip(
  List<ZipEntry> entries, {
  int level = DeflateLevel.defaultCompression,
}) {
  final archive = Archive();
  for (final e in entries) {
    archive.addFile(ArchiveFile.bytes(e.name, e.data));
  }
  return ZipEncoder().encodeBytes(archive, level: level);
}
