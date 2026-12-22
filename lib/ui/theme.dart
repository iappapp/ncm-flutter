// 视觉设计 token —— macOS 原生审美：
// 浅灰底 + 系统蓝强调 + 细分割线（hairline）+ 小圆角。
// 对应 macOS Sonoma/Sequoia 的设置类应用观感。

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;

class Palette {
  Palette._();

  // 背景层次（macOS 窗口 / 侧栏底色）
  static const windowBg = Color(0xFFF5F5F7);
  static const cardBg = Color(0xFFFFFFFF);
  static const sunkenBg = Color(0xFFEDEDEF);

  // 文字
  static const label = Color(0xFF1D1D1F);
  static const secondaryLabel = Color(0xFF6E6E73);
  static const tertiaryLabel = Color(0xFF86868B);
  static const placeholder = Color(0xFFAEAEB2);

  // 强调色 / 状态
  static const accent = Color(0xFF007AFF);
  static const accentPressed = Color(0xFF0062CC);
  static const green = Color(0xFF30C759);
  static const red = Color(0xFFFF3B30);
  static const orange = Color(0xFFFF9500);

  static const hairline = Color(0x14000000); // 8% 黑
  static const hairlineStrong = Color(0x1F000000); // 12% 黑
  static const fill = Color(0x0D000000); // 5% 黑
  static const fillStrong = Color(0x14000000); // 8% 黑

  static const radii = 8.0;
  static const radiusSm = 6.0;
}

/// SF 字体栈：macOS 上优先真实 SF Pro，其他平台退到系统默认。
const String kSF = '.SF Pro Text';
const String kSFDisplay = '.SF Pro Display';
const String kSFMono = 'SF Mono';

/// Web 上 Canvaskit 没有系统字体，中文字形要等按需下载，首帧会闪 tofu（方框里带 X）。
/// 因此 web 直接内置一份子集化 Noto Sans SC（GBK 范围），文字立刻可用。
const String kWebFamily = 'NotoSansSC';

/// web 用内置 Noto Sans SC；macOS 用 SF Pro；Windows 用 Segoe UI。
String? get _systemFamily {
  if (kIsWeb) return kWebFamily;
  switch (defaultTargetPlatform) {
    case TargetPlatform.macOS:
    case TargetPlatform.iOS:
      return kSF;
    case TargetPlatform.windows:
      return 'Segoe UI';
    default:
      return null;
  }
}

/// 回退字体栈：web 用内置 NotoSansSC 兜底；macOS 保持 PingFang（系统中文观感）。
List<String> get _fallbackFamilies {
  if (kIsWeb) {
    return const [kWebFamily, 'sans-serif'];
  }
  return const [
    'PingFang SC',
    'Hiragino Sans GB',
    'Microsoft YaHei',
    'Segoe UI',
    'Noto Sans CJK SC',
    'sans-serif',
  ];
}

TextStyle sf({
  double size = 13,
  FontWeight weight = FontWeight.w400,
  Color color = Palette.label,
  double? height,
  double? letterSpacing,
  bool mono = false,
  FontStyle? fontStyle,
}) {
  return TextStyle(
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: height,
    letterSpacing: letterSpacing,
    fontFamily: mono ? kSFMono : _systemFamily,
    fontFamilyFallback: _fallbackFamilies,
    fontStyle: fontStyle,
  );
}
