// 平台抽象：文件保存（系统保存面板 / 浏览器下载）、后台解密、拖放文件的安全作用域访问、文件读取。
//
// 用条件导入把 dart:io / dart:js_interop 的差异封住，其余代码不碰平台 API。

export 'platform_io.dart' if (dart.library.js_interop) 'platform_web.dart';
