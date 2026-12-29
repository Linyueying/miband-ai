import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'bridge.dart';
import 'i18n.dart';
import 'kit.dart';
import 'shell.dart';
import 'style.dart';

final navigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Bridge.attach(navigatorKey);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  runApp(const BandAiApp());
}

class BandAiApp extends StatelessWidget {
  const BandAiApp({super.key, this.home});

  /// 评审截图用：只换首屏，主题 / 玻璃 / 外壳参数跟真机走同一份预设。
  final Widget? home;

  @override
  Widget build(BuildContext context) {
    // 三套预设只在这里分叉：配色风格、种子色、玻璃画质。
    final preset = uiStylePreset;
    return PrismApp(
      title: 'BandAI',
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: const [
        ZhUiLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      // tinted = prism 的彩色画布：surfaceContainer 带主色倾向，卡片再亮一档；
      // vivid = 同一条色带但更饱和，配 B 预设的渐变画布。
      // glass 再套一层 schemeOf：把 tinted 算出来的、带种子色相的 surface
      // 整组换写成「白 + 淡蓝」（palette 为 null 时原样返回，A/B 不受影响）。
      theme: ThemeData(
        colorScheme: preset.schemeOf(
          seededColorScheme(
            seedColor: preset.seed,
            brightness: Brightness.light,
            style: preset.colorStyle,
          ),
        ),
      ),
      darkTheme: ThemeData(
        colorScheme: seededColorScheme(
          seedColor: preset.seed,
          brightness: Brightness.dark,
          style: preset.colorStyle,
        ),
      ),
      themeMode: ThemeMode.light,
      liquidGlass: preset.liquidGlass,
      builder: (context, child) {
        final size = MediaQuery.sizeOf(context);
        return ViewScope(
          size: size,
          isMobile: size.width < 600,
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: systemBars,
            child: ToastHost(child: child!),
          ),
        );
      },
      home: home ?? const AppShell(),
    );
  }
}
