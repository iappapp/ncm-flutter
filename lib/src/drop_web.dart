// Web 拖放：用 package:web 原生 drag/drop 事件（desktop_drop 依赖 dbus，web 编译不过）。
//
// 与 drop_io.dart 相同的接口：AppDropTarget(onEnter/onExit/onFiles)。

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

class DroppedFile {
  const DroppedFile({required this.name, this.path, this._webFile});

  final String name;
  final String? path;
  final web.File? _webFile;

  Future<Uint8List> read() async {
    final f = _webFile;
    if (f == null) throw StateError('没有可读取的输入');
    final buf = await f.arrayBuffer().toDart;
    return buf.toDart.asUint8List();
  }
}

class AppDropTarget extends StatefulWidget {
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
  State<AppDropTarget> createState() => _AppDropTargetState();
}

class _AppDropTargetState extends State<AppDropTarget> {
  bool _inside = false;
  bool _attached = false;

  JSFunction? _onDragEnter;
  JSFunction? _onDragOver;
  JSFunction? _onDragLeave;
  JSFunction? _onDrop;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() {
    if (_attached) return;
    final t = web.window;
    _onDragEnter = ((web.DragEvent e) {
      e.preventDefault();
      if (!_inside) {
        _inside = true;
        widget.onEnter();
      }
    }).toJS;
    _onDragOver = ((web.DragEvent e) {
      e.preventDefault(); // 不 preventDefault 收不到 drop
    }).toJS;
    _onDragLeave = ((web.DragEvent e) {
      e.preventDefault();
      // 指针离开窗口（坐标出界）才算真正离开；子元素间移动不算
      final x = e.clientX;
      final y = e.clientY;
      final out = x <= 0 ||
          y <= 0 ||
          x >= web.window.innerWidth ||
          y >= web.window.innerHeight;
      if (out && _inside) {
        _inside = false;
        widget.onExit();
      }
    }).toJS;
    _onDrop = ((web.DragEvent e) {
      e.preventDefault();
      _inside = false;
      widget.onExit();
      final dt = e.dataTransfer;
      if (dt == null) return;
      final list = dt.files;
      final files = <DroppedFile>[];
      for (var i = 0; i < list.length; i++) {
        final f = list.item(i);
        if (f != null) files.add(DroppedFile(name: f.name, _webFile: f));
      }
      if (files.isNotEmpty) {
        widget.onFiles(files);
      } else {
        debugPrint('drop: 没有文件');
      }
    }).toJS;
    t.addEventListener('dragenter', _onDragEnter);
    t.addEventListener('dragover', _onDragOver);
    t.addEventListener('dragleave', _onDragLeave);
    t.addEventListener('drop', _onDrop);
    _attached = true;
  }

  @override
  void dispose() {
    if (_attached) {
      final t = web.window;
      if (_onDragEnter != null) t.removeEventListener('dragenter', _onDragEnter);
      if (_onDragOver != null) t.removeEventListener('dragover', _onDragOver);
      if (_onDragLeave != null) t.removeEventListener('dragleave', _onDragLeave);
      if (_onDrop != null) t.removeEventListener('drop', _onDrop);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
