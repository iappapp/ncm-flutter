// AES-128-ECB 解密（仅需要的部分），与 ncm-decrypt.js 中的实现逐位等价。
//
// NCM 用两把写死的 AES-128-ECB 密钥加密 RC4 密钥与元数据。Dart 没有内置 AES，
// 这里自带一个教科书式实现：S-box + 密钥扩展 + InvShiftRows/InvSubBytes/InvMixColumns，
// 只够解密，不做加密。

import 'dart:typed_data';

const List<int> _sbox = [
  99, 124, 119, 123, 242, 107, 111, 197, 48, 1, 103, 43, 254, 215, 171, 118,
  202, 130, 201, 125, 250, 89, 71, 240, 173, 212, 162, 175, 156, 164, 114, 192,
  183, 253, 147, 38, 54, 63, 247, 204, 52, 165, 229, 241, 113, 216, 49, 21,
  4, 199, 35, 195, 24, 150, 5, 154, 7, 18, 128, 226, 235, 39, 178, 117,
  9, 131, 44, 26, 27, 110, 90, 160, 82, 59, 214, 179, 41, 227, 47, 132,
  83, 209, 0, 237, 32, 252, 177, 91, 106, 203, 190, 57, 74, 76, 88, 207,
  208, 239, 170, 251, 67, 77, 51, 133, 69, 249, 2, 127, 80, 60, 159, 168,
  81, 163, 64, 143, 146, 157, 56, 245, 188, 182, 218, 33, 16, 255, 243, 210,
  205, 12, 19, 236, 95, 151, 68, 23, 196, 167, 126, 61, 100, 93, 25, 115,
  96, 129, 79, 220, 34, 42, 144, 136, 70, 238, 184, 20, 222, 94, 11, 219,
  224, 50, 58, 10, 73, 6, 36, 92, 194, 211, 172, 98, 145, 149, 228, 121,
  231, 200, 55, 109, 141, 213, 78, 169, 108, 86, 244, 234, 101, 122, 174, 8,
  186, 120, 37, 46, 28, 166, 180, 198, 232, 221, 116, 31, 75, 189, 139, 138,
  112, 62, 181, 102, 72, 3, 246, 14, 97, 53, 87, 185, 134, 193, 29, 158,
  225, 248, 152, 17, 105, 217, 142, 148, 155, 30, 135, 233, 206, 85, 40, 223,
  140, 161, 137, 13, 191, 230, 66, 104, 65, 153, 45, 15, 176, 84, 187, 22,
];

final Uint8List _invSbox = () {
  final t = Uint8List(256);
  for (var i = 0; i < 256; i++) {
    t[_sbox[i]] = i;
  }
  return t;
}();

int _xtime(int a) => (((a << 1) ^ ((a & 0x80) != 0 ? 0x1b : 0)) & 0xff);

int _gmul(int a, int b) {
  var r = 0;
  for (var i = 0; i < 8; i++) {
    if ((b & 1) != 0) r ^= a;
    a = _xtime(a);
    b >>= 1;
  }
  return r;
}

Uint8List _expandKey(Uint8List key) {
  final rk = Uint8List(176);
  rk.setRange(0, 16, key);
  var rcon = 1;
  for (var i = 16; i < 176; i += 4) {
    var t0 = rk[i - 4];
    var t1 = rk[i - 3];
    var t2 = rk[i - 2];
    var t3 = rk[i - 1];
    if (i % 16 == 0) {
      final tmp = t0;
      t0 = _sbox[t1] ^ rcon;
      t1 = _sbox[t2];
      t2 = _sbox[t3];
      t3 = _sbox[tmp];
      rcon = _xtime(rcon);
    }
    rk[i] = rk[i - 16] ^ t0;
    rk[i + 1] = rk[i - 15] ^ t1;
    rk[i + 2] = rk[i - 14] ^ t2;
    rk[i + 3] = rk[i - 13] ^ t3;
  }
  return rk;
}

void _addRoundKey(Uint8List s, Uint8List rk, int round) {
  final o = round * 16;
  for (var i = 0; i < 16; i++) {
    s[i] ^= rk[o + i];
  }
}

void _invShiftRows(Uint8List s) {
  // 行 r 循环右移 r 格（列主序：index = c*4 + r）
  final t = Uint8List.fromList(s);
  for (var r = 1; r < 4; r++) {
    for (var c = 0; c < 4; c++) {
      s[c * 4 + r] = t[((c - r + 4) & 3) * 4 + r];
    }
  }
}

void _invSubBytes(Uint8List s) {
  for (var i = 0; i < 16; i++) {
    s[i] = _invSbox[s[i]];
  }
}

void _invMixColumns(Uint8List s) {
  for (var c = 0; c < 4; c++) {
    final o = c * 4;
    final a0 = s[o], a1 = s[o + 1], a2 = s[o + 2], a3 = s[o + 3];
    s[o] = _gmul(a0, 14) ^ _gmul(a1, 11) ^ _gmul(a2, 13) ^ _gmul(a3, 9);
    s[o + 1] = _gmul(a0, 9) ^ _gmul(a1, 14) ^ _gmul(a2, 11) ^ _gmul(a3, 13);
    s[o + 2] = _gmul(a0, 13) ^ _gmul(a1, 9) ^ _gmul(a2, 14) ^ _gmul(a3, 11);
    s[o + 3] = _gmul(a0, 11) ^ _gmul(a1, 13) ^ _gmul(a2, 9) ^ _gmul(a3, 14);
  }
}

Uint8List _decryptBlock(Uint8List ks, Uint8List block) {
  final s = Uint8List.fromList(block);
  _addRoundKey(s, ks, 10);
  for (var round = 9; round >= 1; round--) {
    _invShiftRows(s);
    _invSubBytes(s);
    _addRoundKey(s, ks, round);
    _invMixColumns(s);
  }
  _invShiftRows(s);
  _invSubBytes(s);
  _addRoundKey(s, ks, 0);
  return s;
}

/// 解密一段 AES-128-ECB 密文并去掉 PKCS#7 填充。
Uint8List aes128EcbDecrypt(Uint8List cipher, Uint8List key) {
  if (cipher.isEmpty || cipher.length % 16 != 0) {
    throw const FormatException('AES 密文长度非法');
  }
  final ks = _expandKey(key);
  final out = Uint8List(cipher.length);
  for (var i = 0; i < cipher.length; i += 16) {
    out.setRange(i, i + 16, _decryptBlock(ks, Uint8List.sublistView(cipher, i, i + 16)));
  }
  final pad = out[out.length - 1];
  if (pad < 1 || pad > 16) return out; // 填充异常时宽容处理
  return Uint8List.sublistView(out, 0, out.length - pad);
}
