// 元数据写回：MP3 的 ID3v2.3、FLAC 的 VORBIS_COMMENT / PICTURE 块。
// 与 ncm-decrypt.js 的同名逻辑逐位等价。

import 'dart:convert';
import 'dart:typed_data';

import 'bytes.dart';
import 'ncm.dart';

/// 封面数据（来自 CDN 或任何来源）。
class CoverImage {
  const CoverImage({
    required this.data,
    this.mime = 'image/jpeg',
    this.width = 0,
    this.height = 0,
  });

  final Uint8List data;
  final String mime;
  final int width;
  final int height;
}

/// 写 ID3v2.3 标签（UTF-16LE 文本帧，与原站 browser-id3-writer 的格式一致）。
Uint8List writeId3v23(Uint8List audio, NcmTrackInfo info, CoverImage? cover) {
  final body = stripId3v2(audio);
  final frames = <List<int>>[];

  void textFrame(String id, String text) {
    if (text.isEmpty) return;
    final payload = concatBytes([
      Uint8List.fromList([1, 0xff, 0xfe]),
      utf16le(text),
    ]);
    frames.add(
      concatBytes([
        asciiBytes(id),
        u32be(payload.length),
        Uint8List.fromList([0, 0]),
        payload,
      ]),
    );
  }

  textFrame('TIT2', info.title);
  textFrame('TPE1', info.artist);
  textFrame('TALB', info.album);

  if (cover != null && cover.data.isNotEmpty) {
    final mime = cover.mime.isEmpty ? 'image/jpeg' : cover.mime;
    final payload = concatBytes([
      Uint8List.fromList([0]), // ISO-8859-1
      asciiBytes(mime),
      Uint8List.fromList([0]),
      Uint8List.fromList([3]), // 封面（正面）
      Uint8List.fromList([0]), // 空描述
      cover.data,
    ]);
    frames.add(
      concatBytes([
        asciiBytes('APIC'),
        u32be(payload.length),
        Uint8List.fromList([0, 0]),
        payload,
      ]),
    );
  }

  final framesBytes = concatBytes(frames);
  final padding = Uint8List(1024);
  final tagSize = framesBytes.length + padding.length;
  final header = concatBytes([
    Uint8List.fromList([0x49, 0x44, 0x33, 3, 0, 0]),
    syncsafe(tagSize),
  ]);
  return concatBytes([header, framesBytes, padding, body]);
}

/* ---------- FLAC：改写 VORBIS_COMMENT / PICTURE 元数据块 ---------- */

class _FlacBlock {
  _FlacBlock(this.type, this.data);
  final int type;
  Uint8List data;
}

class _FlacLayout {
  _FlacLayout(this.blocks, this.audioOffset);
  final List<_FlacBlock> blocks;
  final int audioOffset;
}

_FlacLayout? _parseFlacBlocks(Uint8List flac) {
  final blocks = <_FlacBlock>[];
  var p = 4; // 跳过 "fLaC"
  while (p + 4 <= flac.length) {
    final hdr = flac[p];
    final type = hdr & 0x7f;
    final len = readU24be(flac, p + 1);
    if (p + 4 + len > flac.length) return null; // 结构损坏
    blocks.add(
      _FlacBlock(type, Uint8List.sublistView(flac, p + 4, p + 4 + len)),
    );
    p += 4 + len;
    if ((hdr & 0x80) != 0) break; // last-block
  }
  return _FlacLayout(blocks, p);
}

class _VorbisComment {
  _VorbisComment(this.vendor, this.comments);
  final String vendor;
  final List<String> comments;
}

_VorbisComment _parseVorbisComment(Uint8List data) {
  var o = 0;
  final vlen = readU32le(data, o);
  o += 4;
  final vendor = utf8.decode(
    Uint8List.sublistView(data, o, o + vlen),
    allowMalformed: true,
  );
  o += vlen;
  final count = readU32le(data, o);
  o += 4;
  final comments = <String>[];
  for (var i = 0; i < count && o + 4 <= data.length; i++) {
    final l = readU32le(data, o);
    o += 4;
    if (o + l > data.length) break;
    comments.add(
      utf8.decode(Uint8List.sublistView(data, o, o + l), allowMalformed: true),
    );
    o += l;
  }
  return _VorbisComment(vendor, comments);
}

Uint8List _buildVorbisComment(String vendor, List<String> comments) {
  final vendorBytes = Uint8List.fromList(utf8.encode(vendor));
  final parts = <List<int>>[
    u32le(vendorBytes.length),
    vendorBytes,
    u32le(comments.length),
  ];
  for (final c in comments) {
    final b = Uint8List.fromList(utf8.encode(c));
    parts.add(u32le(b.length));
    parts.add(b);
  }
  return concatBytes(parts);
}

Uint8List _buildPictureBlock(CoverImage cover) {
  final mime = Uint8List.fromList(
    utf8.encode(cover.mime.isEmpty ? 'image/jpeg' : cover.mime),
  );
  return concatBytes([
    u32be(3), // 图片类型：封面（正面）
    u32be(mime.length),
    mime,
    u32be(0), // 描述长度
    u32be(cover.width),
    u32be(cover.height),
    u32be(24), // 色深
    u32be(0), // 调色板颜色数
    u32be(cover.data.length),
    cover.data,
  ]);
}

/// 改写 FLAC 元数据块（VORBIS_COMMENT 写 TITLE/ARTIST/ALBUM，PICTURE 写封面）。
Uint8List writeFlacMeta(Uint8List flac, NcmTrackInfo info, CoverImage? cover) {
  final parsed = _parseFlacBlocks(flac);
  if (parsed == null) return flac; // 结构异常时原样返回
  final blocks = List<_FlacBlock>.from(parsed.blocks);
  final audio = Uint8List.sublistView(flac, parsed.audioOffset);

  // 1) VORBIS_COMMENT：保留原注释，替换 TITLE/ARTIST/ALBUM
  var vcIndex = -1;
  _VorbisComment? old;
  for (var i = 0; i < blocks.length; i++) {
    if (blocks[i].type == 4) {
      vcIndex = i;
      break;
    }
  }
  if (vcIndex >= 0) {
    try {
      old = _parseVorbisComment(blocks[vcIndex].data);
    } catch (_) {
      old = null;
    }
  }
  final vendor = old?.vendor ?? 'ncm-decrypt';
  final rest = (old?.comments ?? const <String>[]).where((c) {
    final k = c.split('=').first.toUpperCase();
    return k != 'TITLE' && k != 'ARTIST' && k != 'ALBUM';
  }).toList();
  final fresh = <String>[];
  if (info.title.isNotEmpty) fresh.add('TITLE=${info.title}');
  if (info.artist.isNotEmpty) fresh.add('ARTIST=${info.artist}');
  if (info.album.isNotEmpty) fresh.add('ALBUM=${info.album}');
  final vcData = _buildVorbisComment(vendor, fresh + rest);
  if (vcIndex >= 0) {
    blocks[vcIndex] = _FlacBlock(4, vcData);
  } else {
    blocks.insert(1, _FlacBlock(4, vcData)); // 紧跟 STREAMINFO
  }

  // 2) PICTURE：有封面就写入（替换已有）
  if (cover != null && cover.data.isNotEmpty) {
    final picData = _buildPictureBlock(cover);
    var picIndex = -1;
    for (var i = 0; i < blocks.length; i++) {
      if (blocks[i].type == 6) {
        picIndex = i;
        break;
      }
    }
    if (picIndex >= 0) {
      blocks[picIndex] = _FlacBlock(6, picData);
    } else {
      blocks.add(_FlacBlock(6, picData));
    }
  }

  // 3) 重新组装
  final out = <List<int>>[asciiBytes('fLaC')];
  for (var i = 0; i < blocks.length; i++) {
    final last = i == blocks.length - 1;
    out.add(Uint8List.fromList([(last ? 0x80 : 0) | blocks[i].type]));
    out.add(u24be(blocks[i].data.length));
    out.add(blocks[i].data);
  }
  out.add(audio);
  return concatBytes(out);
}
