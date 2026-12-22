// 拖放抽象：桌面用 desktop_drop（支持文件 promise / macOS 安全书签），
// web 用 package:web 的原生 drag/drop 事件（desktop_drop 依赖 dbus，web 编译不过）。

export 'drop_io.dart' if (dart.library.js_interop) 'drop_web.dart';
