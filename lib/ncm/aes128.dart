// AES-128-ECB 解密（PKCS#7 填充）——用第三方库 pointycastle，不自带算法实现。
//
// NCM 用两把写死的 AES-128-ECB 密钥加密 RC4 密钥与元数据区。

import 'dart:typed_data';

import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/ecb.dart';
import 'package:pointycastle/padded_block_cipher/padded_block_cipher_impl.dart';
import 'package:pointycastle/paddings/pkcs7.dart';

/// 解密一段 AES-128-ECB 密文并去掉 PKCS#7 填充。
///
/// 与旧实现保持一致的宽容语义：填充非法时不报错、不剥填充，原样返回解密结果。
Uint8List aes128EcbDecrypt(Uint8List cipher, Uint8List key) {
  if (cipher.isEmpty || cipher.length % 16 != 0) {
    throw const FormatException('AES 密文长度非法');
  }
  final padded = PaddedBlockCipherImpl(
    PKCS7Padding(),
    ECBBlockCipher(AESEngine()),
  );
  padded.init(
    false,
    PaddedBlockCipherParameters<KeyParameter, CipherParameters?>(
      KeyParameter(key),
      null,
    ),
  );
  try {
    return padded.process(cipher);
  } on ArgumentError {
    return _decryptRaw(cipher, key);
  }
}

/// 兜底：只做 ECB 分块解密，不校验/剥离填充。
Uint8List _decryptRaw(Uint8List cipher, Uint8List key) {
  final ecb = ECBBlockCipher(AESEngine());
  ecb.init(false, KeyParameter(key));
  final out = Uint8List(cipher.length);
  for (var i = 0; i < cipher.length; i += 16) {
    ecb.processBlock(cipher, i, out, i);
  }
  return out;
}
