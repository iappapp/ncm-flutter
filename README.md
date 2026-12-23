# NCM 解封台

网易云音乐 `.ncm` 加密文件的**纯本地**解密工具，Flutter 应用，支持 **macOS / Windows / Chrome Web**。
解密核心用纯 Dart 重写（AES 用 pointycastle，其余 keybox / ID3 / FLAC / ZIP 自带），
文件不会离开这台电脑。

> 项目最初的纯 HTML/JS 版本（`index.html` + `ncm-decrypt.js`）保留在仓库根目录作为参考实现，
> Flutter 版的核心逻辑与它逐位一致（见 `test/` 的对拍测试）。

## 运行

需要 Flutter 3.44.8（Dart 3.12.2）。项目用 FVM 管理 SDK 版本（`.fvmrc`）。

```bash
fvm flutter pub get

# macOS
fvm flutter run -d macos
fvm flutter build macos

# Windows
fvm flutter run -d windows
fvm flutter build windows

# Chrome / Web
fvm flutter run -d chrome
fvm flutter build web --release
```

跑测试（核心解密与 JS 参考实现对拍）：

```bash
fvm flutter test
```

## 功能

- 选择或拖入 `.ncm` 文件（支持多选），自动识别解出的是 **MP3** 还是 **FLAC**
- 写回歌名 / 歌手 / 专辑（MP3 → ID3v2.3，FLAC → VORBIS_COMMENT），并从网易云 CDN 拉取封面写入
  （MP3 → APIC，FLAC → PICTURE；拉取失败静默跳过）
- 行内试听（macOS / Windows 走字节源，Web 走 blob URL）
- 单个下载（原生 = 系统保存面板，Web = 浏览器下载）
- 下载全部 / 打包成 ZIP（deflate 压缩，基于 archive，三端一致）
- 坏文件 / 非 `.ncm` 文件有明确的错误提示

界面是 macOS 风格的浅色设计：系统蓝强调色、hairline 分割线、圆角卡片，无多余装饰。

## 结构

```
lib/
  main.dart                 应用入口（MaterialApp + 主题）
  ncm/                      纯 Dart 核心（无 Flutter 依赖，可单独测试）
    aes128.dart             AES-128-ECB 解密（基于 pointycastle）
    bytes.dart              字节工具（concat / u32 / base64 / UTF-16LE）
    ncm.dart                NCM 容器解析（keybox / 元数据 / 音频 XOR）
    tags.dart               ID3v2.3 与 FLAC 元数据块写回
    zip.dart                deflate ZIP + CRC32（基于 archive）
    ncm_decrypt.dart        主入口 decryptFile() + 封面拉取
  src/                      平台适配（条件导入）
    platform.dart           io ↔ web：保存、读取、后台 Isolate、试听 URL
    drop.dart               io ↔ web：原生拖放（desktop_drop）与 Web drag & drop
    source.dart             输入源抽象
  ui/
    home_page.dart          主页面（单页：标题 / 投放卡片 / 结果列表 / 底部工具条）
    controller.dart         转换队列（ChangeNotifier）
    player.dart             试听播放器（audioplayers 封装）
    theme.dart              设计 token（颜色 / 字体 / 圆角）
test/
  ncm_decrypt_test.dart     对拍测试：AES / FLAC / MP3 / ZIP / 兜底逻辑
  fixtures.dart             内嵌的合成 NCM 样本 + 期望 MD5
macos/  windows/  web/      平台脚手架（来自 Flutter 3.44.8 官方模板，做了少量定制）
```

## NCM 格式速查

```
0..8    "CTENFDAM" 魔数
8..10   2 字节 unknown
+0      u32  key 长度 → key 密文(^0x64) → AES-128-ECB(密钥 "hzHRAmso5kInbaxW")
        → 去掉前 17 字节 "neteasecloudmusic" 得 RC4 密钥 → KSA 洗牌 + 重排 得 256 字节 keybox
+0      u32  元数据长度 → (^0x63 → 去掉 22 字节 → base64 → AES-128-ECB(hex 2331346C6A6B5F215C5D2630553C2728)
        → "dj:{json}" 或 "{json}"；可带 mainMusic 包装
+13     4B crc + 1B 版本 + 4B 封面长度 + 4B 保留，再跳过「封面长度」字节
剩余    音频：第 i 字节 ^ keybox[i & 0xff]
```

## 平台细节

- **macOS**：沙盒（App Sandbox）+ `network.client`（拉封面）+ `files.user-selected.read-write`（保存/导出）；
  透明标题栏（`titlebarAppearsTransparent`），窗口最小 720×520；部署目标 12.0。
  拖入的文件通过 desktop_drop 的安全书签在沙盒内读取。
- **Windows**：窗口标题「NCM 解封台」，默认 960×720。
- **Web**：`web/index.html` 与 `manifest.json` 已改成应用名；拖放用 `package:web` 原生 drag/drop
  事件（不经 desktop_drop，避开其 dbus/dart:io 传递依赖）。

## 图标

由用户提供的 1254×1254 红色圆角方图标（白底）生成，去掉白色背景后按各平台规范重建：

- **macOS** `macos/Runner/Assets.xcassets/AppIcon.appiconset/`：16/32/64/128/256/512/1024 七张 PNG，
  按 Apple 图标网格（824px 图形 + 100px 留白 + 柔和投影）缩放
- **Windows** `windows/runner/resources/app_icon.ico`：16/24/32/48/64/128/256 多分辨率 ICO（满画布）
- **Web** `web/favicon.png`（32）、`web/icons/Icon-192/512.png`、maskable 变体（留 10% 安全区）
