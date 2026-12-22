// 输入源抽象：文件选择器 / 拖放到同一个 PickedSource 里。

import 'dart:typed_data';

import 'platform.dart';

/// 被选中的输入文件：有 bytes 用 bytes；有 reader 用自定义读取器；
/// 否则用 path 读磁盘（桌面）。
class PickedSource {
  PickedSource({this.path, this.bytes, required this.name, this.reader});

  final String? path;
  final Uint8List? bytes;
  final String name;

  /// 延迟读取器（拖放文件在 macOS 沙盒下需要安全书签等上下文）。
  final Future<Uint8List> Function()? reader;

  Future<Uint8List> read() async {
    final r = reader;
    if (r != null) return r();
    final b = bytes;
    if (b != null) return b;
    final p = path;
    if (p == null) throw StateError('没有可读取的输入');
    return readPathBytes(p);
  }
}
