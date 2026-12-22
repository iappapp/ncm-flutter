// 字节工具：拼接、整数编解码、base64、UTF-16LE。
// 与 ncm-decrypt.js 的同名辅助函数行为一致。

import 'dart:typed_data';

/// 把所有数组合并成一个新 [Uint8List]。
Uint8List concatBytes(List<List<int>> parts) {
  var len = 0;
  for (final p in parts) {
    len += p.length;
  }
  final out = Uint8List(len);
  var o = 0;
  for (final p in parts) {
    out.setRange(o, o + p.length, p);
    o += p.length;
  }
  return out;
}

/// 把 ASCII 字符串按字节展开（高位丢弃，与 JS 的 `charCodeAt & 0xff` 一致）。
Uint8List asciiBytes(String s) {
  final a = Uint8List(s.length);
  for (var i = 0; i < s.length; i++) {
    a[i] = s.codeUnitAt(i) & 0xff;
  }
  return a;
}

/// 十六进制字符串 → 字节。
Uint8List hexBytes(String hex) {
  final a = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < a.length; i++) {
    a[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return a;
}

/// 是否以指定 ASCII 前缀开头。
bool startsWithBytes(Uint8List u8, String prefix) {
  if (u8.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (u8[i] != prefix.codeUnitAt(i)) return false;
  }
  return true;
}

Uint8List u32be(int n) => Uint8List.fromList([
      (n >> 24) & 0xff,
      (n >> 16) & 0xff,
      (n >> 8) & 0xff,
      n & 0xff,
    ]);

Uint8List u32le(int n) => Uint8List.fromList([
      n & 0xff,
      (n >> 8) & 0xff,
      (n >> 16) & 0xff,
      (n >> 24) & 0xff,
    ]);

Uint8List u24be(int n) => Uint8List.fromList([
      (n >> 16) & 0xff,
      (n >> 8) & 0xff,
      n & 0xff,
    ]);

/// ID3v2 的 syncsafe 32 位整数（7 位一组）。
Uint8List syncsafe(int n) => Uint8List.fromList([
      (n >> 21) & 0x7f,
      (n >> 14) & 0x7f,
      (n >> 7) & 0x7f,
      n & 0x7f,
    ]);

int readU32le(Uint8List b, int offset) =>
    b[offset] |
    (b[offset + 1] << 8) |
    (b[offset + 2] << 16) |
    (b[offset + 3] << 24);

int readU32be(Uint8List b, int offset) =>
    (b[offset] << 24) |
    (b[offset + 1] << 16) |
    (b[offset + 2] << 8) |
    b[offset + 3];

int readU24be(Uint8List b, int offset) =>
    (b[offset] << 16) | (b[offset + 1] << 8) | b[offset + 2];

/// UTF-16LE 编码（不写 BOM；JS 版 `utf16le` 也是纯 UTF-16LE）。
Uint8List utf16le(String text) {
  final out = Uint8List(text.length * 2);
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    out[i * 2] = c & 0xff;
    out[i * 2 + 1] = (c >> 8) & 0xff;
  }
  return out;
}

/// 宽容的 base64 解码：忽略除 A-Za-z0-9+/ 以外的所有字符（包括 '=' 与空白）。
/// 与 JS 版 `str.replace(/[^A-Za-z0-9+/]/g, '')` 后按 6→8 位拆分的逻辑一致。
Uint8List base64DecodeLoose(String str) {
  const chars =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  final map = <int, int>{};
  for (var i = 0; i < chars.length; i++) {
    map[chars.codeUnitAt(i)] = i;
  }
  final clean = <int>[];
  for (var i = 0; i < str.length; i++) {
    final c = str.codeUnitAt(i);
    if (map.containsKey(c)) clean.add(map[c]!);
  }
  final out = Uint8List((clean.length * 3) >> 2);
  var o = 0, buffer = 0, bits = 0;
  for (final v in clean) {
    buffer = (buffer << 6) | v;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out[o++] = (buffer >> bits) & 0xff;
    }
  }
  return Uint8List.sublistView(out, 0, o);
}
