// Web 平台：浏览器下载、无后台 isolate（直接用微任务）。

import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

JSAny _blobPart(Uint8List bytes) => bytes.toJS;

Future<bool> saveBytes({
  required String suggestedName,
  required Uint8List bytes,
  String? typeLabel,
  List<String>? extensions,
  String? mime,
}) async {
  final blob = web.Blob(
    [_blobPart(bytes)].toJS,
    web.BlobPropertyBag(type: mime ?? 'application/octet-stream'),
  );
  final url = web.URL.createObjectURL(blob);
  final a = web.HTMLAnchorElement()
    ..href = url
    ..download = suggestedName
    ..style.display = 'none';
  web.document.body?.append(a);
  a.click();
  a.remove();
  Future<void>.delayed(const Duration(seconds: 30), () {
    web.URL.revokeObjectURL(url);
  });
  return true;
}

/// Web 不能选目录写文件：触发浏览器逐个下载（浏览器会询问是否允许多个下载）。
Future<int> saveMany(
  Map<String, Uint8List> files, {
  String confirmButtonText = '导出到这里',
}) async {
  var n = 0;
  for (final e in files.entries) {
    await saveBytes(
      suggestedName: e.key,
      bytes: e.value,
      mime: e.key.toLowerCase().endsWith('.zip')
          ? 'application/zip'
          : 'application/octet-stream',
    );
    n++;
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }
  return n;
}

Future<T> runInBackground<T>(FutureOr<T> Function() action) async {
  return await action();
}

/// Web 上没有文件路径可读（拖放的字节已经在 DropItem 的 bytes 里）。
Future<Uint8List> readPathBytes(String path) async {
  throw UnsupportedError('web 不走路径读取');
}

/// Web 上试听用 blob URL（BytesSource 在 web 上会转成 data URI，大文件很慢）。
Future<String?> makePlayableUrl(Uint8List bytes, String mime) async {
  final blob = web.Blob(
    [_blobPart(bytes)].toJS,
    web.BlobPropertyBag(type: mime),
  );
  return web.URL.createObjectURL(blob);
}

Future<void> releasePlayableUrl(String url) async {
  web.URL.revokeObjectURL(url);
}
