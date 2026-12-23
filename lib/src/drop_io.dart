// 桌面拖放：desktop_drop 的 DropTarget 封装。
//
// 统一成简单的回调：onEnter / onExit / onFiles(List<DroppedFile>)。
// 本文件只会在 io 平台（macos / windows / linux）被编译。

import 'dart:io';
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/widgets.dart';

/// 拖入/选择的文件。
class DroppedFile {
  const DroppedFile({required this.name, this.path, this.item});

  final String name;
  final String? path;
  final DropItem? item;

  /// 读出内容（macOS 沙盒下会在安全作用域内读取）。
  Future<Uint8List> read() async {
    final it = item;
    if (it != null) {
      return _withBookmark(it, () => it.readAsBytes());
    }
    final p = path;
    if (p != null) return File(p).readAsBytes();
    throw StateError('没有可读取的输入');
  }
}

Future<T> _withBookmark<T>(DropItem item, Future<T> Function() action) async {
  final bookmark = item.extraAppleBookmark;
  if (Platform.isMacOS && bookmark != null && bookmark.isNotEmpty) {
    var started = false;
    try {
      started = await DesktopDrop.instance.startAccessingSecurityScopedResource(
        bookmark: bookmark,
      );
    } catch (_) {}
    try {
      return await action();
    } finally {
      if (started) {
        try {
          await DesktopDrop.instance.stopAccessingSecurityScopedResource(
            bookmark: bookmark,
          );
        } catch (_) {}
      }
    }
  }
  return action();
}

/// 桌面用 desktop_drop 的 DropTarget。
class AppDropTarget extends StatelessWidget {
  const AppDropTarget({
    super.key,
    required this.child,
    required this.onEnter,
    required this.onExit,
    required this.onFiles,
    this.enabled = true,
  });

  final Widget child;
  final VoidCallback onEnter;
  final VoidCallback onExit;
  final void Function(List<DroppedFile> files) onFiles;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return DropTarget(
      enable: enabled,
      onDragEntered: (_) => onEnter(),
      onDragExited: (_) => onExit(),
      onDragDone: (details) {
        final files = <DroppedFile>[];
        for (final f in details.files) {
          if (f is DropItemFile) {
            files.add(DroppedFile(name: f.name, path: f.path, item: f));
          }
        }
        onFiles(files);
      },
      child: child,
    );
  }
}
