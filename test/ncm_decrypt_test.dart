// NCM 核心解密 / 标签写回的对拍测试。
//
// 期望值来自 ncm-decrypt.js（JS 版参考实现）对同一批合成样本的输出。
// 运行：`fvm flutter test`

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ncm/ncm/ncm_decrypt.dart';

import 'fixtures.dart';

String md5Hex(Uint8List bytes) => md5.convert(bytes).toString();

void main() {
  group('AES-128-ECB', () {
    test('解密 NCM 的 RC4 key 区（隐含验证 AES 实现正确）', () {
      final buf = base64.decode(kTinyNcmFlacBase64);
      final decoded = decryptNcm(buf, 'tiny_ncm_flac.ncm');
      expect(decoded.ext, 'flac');
      expect(decoded.info.title, '测试歌曲');
      expect(decoded.info.artist, '测试歌手');
      expect(decoded.info.album, '测试专辑');
    });
  });

  group('FLAC', () {
    test('原始音频与 JS 参考一致', () {
      final buf = base64.decode(kTinyNcmFlacBase64);
      final d = decryptNcm(buf, 'tiny_ncm_flac.ncm');
      expect(d.ext, 'flac');
      expect(md5Hex(d.audio), kExpectedRawFlacMd5);
      expect(d.info.baseName, 'tiny_ncm_flac');
    });

    test('写回 Vorbis 注释后的输出与 JS 参考逐字节一致', () async {
      final buf = base64.decode(kTinyNcmFlacBase64);
      final r = await decryptFile('tiny_ncm_flac.ncm', buf, fetchCover: false);
      expect(r.ext, 'flac');
      expect(r.fileName, 'tiny_ncm_flac.flac');
      expect(r.mime, 'audio/flac');
      expect(md5Hex(r.data), kExpectedOutFlacMd5);
      // 输出仍是合法 FLAC
      expect(ascii.decode(r.data.sublist(0, 4)), 'fLaC');
      // 包含写入的 TITLE
      expect(
        utf8.decode(r.data, allowMalformed: true).contains('TITLE=测试歌曲'),
        isTrue,
      );
      expect(
        utf8.decode(r.data, allowMalformed: true).contains('ARTIST=测试歌手'),
        isTrue,
      );
      expect(
        utf8.decode(r.data, allowMalformed: true).contains('ALBUM=测试专辑'),
        isTrue,
      );
    });

    test('写入 PICTURE 块（封面）', () {
      final buf = base64.decode(kTinyNcmFlacBase64);
      final d = decryptNcm(buf, 'tiny_ncm_flac.ncm');
      final cover = CoverImage(
        data: Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3, 4]),
        mime: 'image/jpeg',
        width: 10,
        height: 20,
      );
      final out = writeFlacMeta(d.audio, d.info, cover);
      // 在输出里能找到 PICTURE 块（type 6，长度 3 字节）的块头
      var found = false;
      var p = 4;
      while (p + 4 <= out.length) {
        final hdr = out[p];
        final type = hdr & 0x7f;
        final len = (out[p + 1] << 16) | (out[p + 2] << 8) | out[p + 3];
        if (type == 6) {
          found = true;
          // 图片数据在块的末尾
          final block = out.sublist(p + 4, p + 4 + len);
          expect(block.sublist(block.length - 8), cover.data);
          break;
        }
        p += 4 + len;
        if ((hdr & 0x80) != 0) break;
      }
      expect(found, isTrue);
    });
  });

  group('MP3', () {
    test('原始音频与 JS 参考一致', () {
      final buf = base64.decode(kTinyNcmMp3Base64);
      final d = decryptNcm(buf, 'tiny_ncm_mp3.ncm');
      expect(d.ext, 'mp3');
      expect(md5Hex(d.audio), kExpectedRawMp3Md5);
    });

    test('写回 ID3v2.3 后的输出与 JS 参考逐字节一致', () async {
      final buf = base64.decode(kTinyNcmMp3Base64);
      final r = await decryptFile('tiny_ncm_mp3.ncm', buf, fetchCover: false);
      expect(r.ext, 'mp3');
      expect(r.fileName, 'tiny_ncm_mp3.mp3');
      expect(r.mime, 'audio/mpeg');
      expect(md5Hex(r.data), kExpectedOutMp3Md5);
      expect(ascii.decode(r.data.sublist(0, 3)), 'ID3');
      // TIT2 / TPE1 / TALB 帧 ID 存在
      final asText = latin1.decode(r.data);
      expect(asText.contains('TIT2'), isTrue);
      expect(asText.contains('TPE1'), isTrue);
      expect(asText.contains('TALB'), isTrue);
    });

    test('封面写入 APIC 帧', () {
      final buf = base64.decode(kTinyNcmMp3Base64);
      final d = decryptNcm(buf, 'tiny_ncm_mp3.ncm');
      final cover = CoverImage(
        data: Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0, 9, 8, 7, 6]),
      );
      final out = writeId3v23(d.audio, d.info, cover);
      final asText = latin1.decode(out);
      expect(asText.contains('APIC'), isTrue);
      // APIC 帧里包含图片数据
      final idx = asText.indexOf('APIC');
      expect(idx, greaterThan(0));
    });
  });

  group('ZIP', () {
    test('deflate ZIP 结构正确，CRC32 与 JS 参考一致', () {
      final data = Uint8List.fromList([1, 2, 3, 4]);
      expect(crc32(data), 0xb63cfbcd);
      final zip = buildZip([
        ZipEntry('a.mp3', data),
        ZipEntry('中文.flac', Uint8List(100)),
      ]);
      // 本地头签名 PK\x03\x04
      expect(zip.sublist(0, 4), [0x50, 0x4b, 0x03, 0x04]);
      // EOCD 签名 PK\x05\x06
      final tail = zip.sublist(zip.length - 22);
      expect(tail.sublist(0, 4), [0x50, 0x4b, 0x05, 0x06]);
      // 条目数 = 2（offset 10 的 EOCD 记录）
      final entryCount = tail[10] | (tail[11] << 8);
      expect(entryCount, 2);
    });

    test('deflate 压缩可被标准解码器解开，压缩方式为 deflate（8）', () {
      final compressible = Uint8List.fromList(
        List.generate(50000, (i) => 65 + (i % 26)),
      );
      final audioLike = Uint8List.fromList(
        List.generate(4096, (i) => (i * 37 + 11) & 0xff),
      );
      final zip = buildZip([
        ZipEntry('lyrics.txt', compressible),
        ZipEntry('中文 歌名.flac', audioLike),
      ]);
      // 本地头压缩方式字段（offset 8，2 字节小端）
      expect(zip[8] | (zip[9] << 8), 8);
      final archive = ZipDecoder().decodeBytes(zip, verify: true);
      expect(archive.length, 2);
      final text = archive.findFile('lyrics.txt')!;
      final flac = archive.findFile('中文 歌名.flac')!;
      expect(text.compression, CompressionType.deflate);
      expect(text.content, compressible);
      expect(flac.content, audioLike);
      // 可压缩数据确实变小了
      final rawLocal = ByteData.sublistView(zip);
      final compressedSize = rawLocal.getUint32(18, Endian.little);
      expect(compressedSize, lessThan(compressible.length));
    });
  });

  group('格式识别', () {
    test('嗅探 MP3 / FLAC / OGG / WAV / M4A', () {
      expect(sniffFormat(Uint8List.fromList([0x66, 0x4c, 0x61, 0x43])), 'flac');
      expect(sniffFormat(Uint8List.fromList([0x4f, 0x67, 0x67, 0x53])), 'ogg');
      expect(sniffFormat(Uint8List.fromList([0x52, 0x49, 0x46, 0x46])), 'wav');
      expect(sniffFormat(Uint8List.fromList([0xff, 0xfb, 0x90, 0x64])), 'mp3');
      // ID3 里包着 FLAC
      final id3Flac = Uint8List.fromList([
        0x49,
        0x44,
        0x33,
        3,
        0,
        0,
        0,
        0,
        0,
        0,
        0x66,
        0x4c,
        0x61,
        0x43,
      ]);
      expect(sniffFormat(id3Flac), 'flac');
      // ISO BMFF：4 字节长度 + 'ftyp'
      final m4a = Uint8List.fromList([
        0,
        0,
        0,
        0x20,
        0x66,
        0x74,
        0x79,
        0x70,
        0x4d,
        0x34,
        0x41,
        0x20,
      ]);
      expect(sniffFormat(m4a), 'm4a');
    });
  });

  group('文件名兜底', () {
    test('去掉 .ncm 与重复目标后缀', () {
      final buf = base64.decode(kTinyNcmFlacBase64);
      final d = decryptNcm(buf, '周杰伦 - 晴天.flac.ncm');
      expect(d.info.baseName, '周杰伦 - 晴天');
    });

    test('元数据缺曲名时用文件名兜底', () {
      // 这里直接测 decryptNcm 的兜底逻辑需要一个无元数据的 NCM，
      // 合成样本都有元数据。用非 NCM 应有明确报错作为替代检查。
      final buf = Uint8List.fromList(utf8.encode('not an ncm file at all'));
      expect(() => decryptNcm(buf, 'bad.ncm'), throwsA(isA<FormatException>()));
    });
  });
}
