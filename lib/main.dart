import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';

import 'ui/home_page.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const NcmApp());
}

class NcmApp extends StatelessWidget {
  const NcmApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NCM 解封台',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.light,
      theme: ThemeData(
        brightness: Brightness.light,
        scaffoldBackgroundColor: const Color(0xFFF5F5F7),
        fontFamily: kIsWeb
            ? kWebFamily
            : (defaultTargetPlatform == TargetPlatform.windows
                  ? 'Segoe UI'
                  : kSF),
        splashFactory: NoSplash.splashFactory,
        highlightColor: const Color(0x00000000),
        hoverColor: const Color(0x0A000000),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF007AFF),
          brightness: Brightness.light,
          surface: const Color(0xFFF5F5F7),
        ),
        visualDensity: VisualDensity.standard,
      ),
      // CupertinoPageScaffold 没有 Material 祖先，Text 会退到 DefaultTextStyle.fallback()
      // —— 黑字 + 黄色双下划线（Flutter 的“缺 Material 祖先”标记）。这里显式给
      // 一份默认文字样式，彻底去掉下划线。
      builder: (context, child) => DefaultTextStyle(
        style: sf(
          size: 13,
          color: Palette.label,
        ).copyWith(decoration: TextDecoration.none),
        child: child ?? const SizedBox.shrink(),
      ),
      home: const HomePage(),
    );
  }
}
