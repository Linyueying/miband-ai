import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'bridge.dart';
import 'kit.dart';
import 'shell.dart';

final navigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Bridge.attach(navigatorKey);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  runApp(const BandAiApp());
}

class BandAiApp extends StatelessWidget {
  const BandAiApp({super.key, this.home});

  final Widget? home;

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.fromSeed(seedColor: const Color(0xFF4C8DF6))
        .copyWith(
          surface: const Color(0xFFF6FAFF),
          surfaceContainerLowest: Colors.white,
          onSurface: const Color(0xFF1E3A5F),
          onSurfaceVariant: const Color(0xFF53667F),
          outlineVariant: const Color(0xFFDDE7F4),
        );
    return MaterialApp(
      title: 'BandAI',
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      scaffoldMessengerKey: Bridge.messengerKey,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: colors,
        appBarTheme: const AppBarThemeData(
          systemOverlayStyle: systemBars,
          centerTitle: false,
        ),
        listTileTheme: const ListTileThemeData(
          visualDensity: VisualDensity(vertical: -1),
          contentPadding: EdgeInsets.symmetric(horizontal: 20),
          minLeadingWidth: 32,
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: const Color(0xFFEDF3FC),
          indicatorColor: colors.primaryContainer,
        ),
        inputDecorationTheme: const InputDecorationThemeData(
          border: OutlineInputBorder(),
        ),
        snackBarTheme: const SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
        ),
      ),
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: systemBars,
        child: child!,
      ),
      home: home ?? const AppShell(),
    );
  }
}
