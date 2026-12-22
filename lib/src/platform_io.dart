// 桌面/原生平台：文件保存（系统保存面板）、后台解密（Isolate）、文件读取。

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

/// 读取路径对应的文件字节。
Future<Uint8List> readPathBytes(String path) => File(path).readAsBytes();

/// 弹出保存面板并写入字节。用户取消返回 false。
Future<bool> saveBytes({
  required String suggestedName,
  required Uint8List bytes,
  String? typeLabel,
  List<String>? extensions,
  String? mime,
}) async {
  final XTypeGroup? group = (extensions != null && extensions.isNotEmpty)
      ? XTypeGroup(label: typeLabel ?? '文件', extensions: extensions)
      : null;
  final FileSaveLocation? loc = await getSaveLocation(
    suggestedName: suggestedName,
    acceptedTypeGroups: group == null ? const [] : [group],
    confirmButtonText: '保存',
  );
  if (loc == null || loc.path.isEmpty) return false;
  await File(loc.path).writeAsBytes(bytes, flush: true);
  return true;
}

/// 选择目录并把多个文件写进去。返回写入的文件数（取消返回 0）。
Future<int> saveMany(
  Map<String, Uint8List> files, {
  String confirmButtonText = '导出到这里',
}) async {
  final dir = await getDirectoryPath(confirmButtonText: confirmButtonText);
  if (dir == null) return 0;
  var n = 0;
  for (final e in files.entries) {
    await File('$dir/${e.key}').writeAsBytes(e.value, flush: true);
    n++;
  }
  return n;
}

/// 在后台 Isolate 里跑一段计算，避免卡住 UI。
Future<T> runInBackground<T>(FutureOr<T> Function() action) {
  return Isolate.run(action);
}

/// 原生平台没有 blob URL：返回 null 表示用字节源播放。
Future<String?> makePlayableUrl(Uint8List bytes, String mime) async => null;

/// 释放 makePlayableUrl 产生的 URL（原生平台无操作）。
Future<void> releasePlayableUrl(String url) async {}
