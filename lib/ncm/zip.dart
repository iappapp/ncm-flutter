// 纯 Dart ZIP 打包（store 存储，不压缩——音频本就压不动）。
// 与 ncm-decrypt.js 的 buildZip 输出一致（本地头 + 中央目录 + EOCD，UTF-8 文件名标志）。

import 'dart:convert';
import 'dart:typed_data';

final Uint32List _crcTable = () {
  final t = Uint32List(256);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
    }
    t[n] = c;
  }
  return t;
}();

int crc32(Uint8List u8) {
  var c = 0xffffffff;
  for (var i = 0; i < u8.length; i++) {
    c = _crcTable[(c ^ u8[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) & 0xffffffff;
}

class ZipEntry {
  const ZipEntry(this.name, this.data);
  final String name;
  final Uint8List data;
}

/// 把若干条目打成一个 ZIP 文件。
Uint8List buildZip(List<ZipEntry> entries) {
  final now = DateTime.now();
  final dosTime = ((now.hour << 11) | (now.minute << 5) | (now.second >> 1)) & 0xffff;
  final dosDate =
      (((now.year - 1980) << 9) | (now.month << 5) | now.day) & 0xffff;

  final chunks = <List<int>>[];
  final central = <Uint8List>[];
  var offset = 0;

  for (final e in entries) {
    final nameBytes = Uint8List.fromList(utf8.encode(e.name));
    final data = e.data;
    final crc = crc32(data);
    final size = data.length;

    final local = Uint8List(30 + nameBytes.length);
    final lv = ByteData.sublistView(local);
    lv.setUint32(0, 0x04034b50, Endian.little); // 签名
    lv.setUint16(4, 20, Endian.little); // 版本
    lv.setUint16(6, 0x0800, Endian.little); // 标志：UTF-8 文件名
    lv.setUint16(8, 0, Endian.little); // 存储方式：store
    lv.setUint16(10, dosTime, Endian.little);
    lv.setUint16(12, dosDate, Endian.little);
    lv.setUint32(14, crc, Endian.little);
    lv.setUint32(18, size, Endian.little);
    lv.setUint32(22, size, Endian.little);
    lv.setUint16(26, nameBytes.length, Endian.little);
    lv.setUint16(28, 0, Endian.little);
    local.setRange(30, 30 + nameBytes.length, nameBytes);
    chunks.add(local);
    chunks.add(data);

    final cd = Uint8List(46 + nameBytes.length);
    final cv = ByteData.sublistView(cd);
    cv.setUint32(0, 0x02014b50, Endian.little);
    cv.setUint16(4, 20, Endian.little); // 生成版本
    cv.setUint16(6, 20, Endian.little); // 所需版本
    cv.setUint16(8, 0x0800, Endian.little);
    cv.setUint16(10, 0, Endian.little);
    cv.setUint16(12, dosTime, Endian.little);
    cv.setUint16(14, dosDate, Endian.little);
    cv.setUint32(16, crc, Endian.little);
    cv.setUint32(20, size, Endian.little);
    cv.setUint32(24, size, Endian.little);
    cv.setUint16(28, nameBytes.length, Endian.little);
    cv.setUint32(42, offset, Endian.little); // 本地头偏移
    cd.setRange(46, 46 + nameBytes.length, nameBytes);
    central.add(cd);

    offset += local.length + size;
  }

  var centralSize = 0;
  for (final c in central) {
    centralSize += c.length;
  }
  final eocd = Uint8List(22);
  final ev = ByteData.sublistView(eocd);
  ev.setUint32(0, 0x06054b50, Endian.little);
  ev.setUint16(8, entries.length, Endian.little);
  ev.setUint16(10, entries.length, Endian.little);
  ev.setUint32(12, centralSize, Endian.little);
  ev.setUint32(16, offset, Endian.little);

  final all = <List<int>>[...chunks, ...central, eocd];
  var total = 0;
  for (final a in all) {
    total += a.length;
  }
  final out = Uint8List(total);
  var o = 0;
  for (final a in all) {
    out.setRange(o, o + a.length, a);
    o += a.length;
  }
  return out;
}
