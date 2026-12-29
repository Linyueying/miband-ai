import 'dart:convert';
import 'dart:io';

import 'package:bandai_clean/bridge.dart';
import 'package:bandai_clean/editors.dart';
import 'package:bandai_clean/home_page.dart';
import 'package:bandai_clean/kit.dart';
import 'package:bandai_clean/main.dart' show BandAiApp;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

/// 测试环境默认 Ahem 字体，中文会画成方块；把系统里抽出来的思源黑体映射上去。
/// 返回是否真的加载到了 CJK 字体：CI 上没有这个字体文件，golden 像素对比
/// 必然全红（方块字），所以 golden 只在有字体的本机跑；控件行为断言照常跑。
Future<bool> _loadCjkFont() async {
  final file = File(
    Platform.environment['BANDAI_TEST_FONT'] ??
        '/opt/bandai-flutter/fonts/NotoSansSC-Regular.ttf',
  );
  if (!file.existsSync()) return false;
  final bytes = file.readAsBytesSync();
  final data = ByteData.view(bytes.buffer, bytes.offsetInBytes, bytes.length);
  for (final family in ['Roboto', 'sans-serif']) {
    await (FontLoader(family)..addFont(Future.value(data))).load();
  }
  return true;
}

const _fixture = '''
{
  "build": "clean-5",
  "connected": true,
  "listening": true,
  "device": "小米手环 9",
  "providers": [
    {"name": "DeepSeek", "baseUrl": "https://api.deepseek.com/v1/chat/completions", "key": "sk-demo", "model": "deepseek-chat", "think": "low", "active": true}
  ],
  "chips": ["你好"],
  "prompt": "简短回答",
  "ctxEnabled": true,
  "ctxSessions": 1,
  "ctxTurns": 2,
  "today": 3,
  "total": 9,
  "ok": 9,
  "bytes": 1024,
  "logs": [],
  "chats": [
    {"t": 1762812345000, "u": "帮我写一句生日祝福", "a": "愿你新的一岁里，想要的都拥有，喜欢的都如愿。生日快乐！", "m": "deepseek-chat", "r": "用户要的是一句祝福，口语化一点，不要堆成语。参考句式：愿你想要的都拥有，喜欢的都如愿。"},
    {"t": 1762812100000, "u": "今天天气怎么样", "a": "我拿不到实时天气，把城市名告诉我就能查。", "m": "deepseek-chat", "r": ""}
  ],
  "autoListen": true,
  "lastError": "",
  "miHealth": true,
  "devLogs": []
}
''';

Widget _root() => PrismApp(
  title: 'BandAI',
  debugShowCheckedModeBanner: false,
  locale: const Locale('zh', 'CN'),
  supportedLocales: const [Locale('zh', 'CN')],
  theme: ThemeData(
    colorScheme: seededColorScheme(
      seedColor: const Color(0xFF2F7BEF),
      brightness: Brightness.light,
      style: ColorStyle.soft,
    ),
  ),
  builder: (context, child) => ViewScope(
    size: MediaQuery.sizeOf(context),
    isMobile: MediaQuery.sizeOf(context).width < 600,
    child: ToastHost(child: child!),
  ),
  home: const HomePage(),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late bool hasCjk;
  setUpAll(() async {
    hasCjk = await _loadCjkFont();
    if (hasCjk) {
      final icons = FontLoader('MaterialIcons');
      icons.addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    }
  });

  testWidgets('最近对话：思考过程默认收起，点击展开', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final data = jsonDecode(_fixture) as Map<String, dynamic>;
    // 固定截图显示的本地时间，避免跨时区运行时发生像素差异。
    data['chats'][0]['t'] = DateTime(2025, 11, 11, 6, 5).millisecondsSinceEpoch;
    data['chats'][1]['t'] = DateTime(2025, 11, 11, 6, 1).millisecondsSinceEpoch;
    Bridge.state.value = AppState.fromJson(data);

    tester.view.viewPadding = const FakeViewPadding(top: 132, bottom: 84);
    tester.view.padding = tester.view.viewPadding;
    await tester.pumpWidget(const BandAiApp());
    await tester.pumpAndSettle();

    // 默认收起：只有「思考过程」入口，正文不在屏幕上
    expect(find.text('思考过程'), findsOneWidget);
    expect(find.text('展开'), findsOneWidget);
    expect(find.textContaining('不要堆成语'), findsNothing);

    if (hasCjk) {
      await expectLater(
        find.byType(HomePage),
        matchesGoldenFile('goldens/chat_collapsed.png'),
      );
    }

    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();

    expect(find.text('收起'), findsOneWidget);
    expect(find.textContaining('不要堆成语'), findsOneWidget);
    expect(find.textContaining('字数'), findsNothing);

    if (hasCjk) {
      await expectLater(
        find.byType(HomePage),
        matchesGoldenFile('goldens/chat_expanded.png'),
      );
    }
  });

  testWidgets('toast 真的会被画出来（测试连通性就是靠它/对话框回显）', (tester) async {
    Bridge.state.value = AppState.fromJson(
      jsonDecode(_fixture) as Map<String, dynamic>,
    );
    await tester.pumpWidget(_root());
    await tester.pumpAndSettle();

    Bridge.showToast('已推送配置');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(find.text('已推送配置'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(find.text('已推送配置'), findsNothing);
  });

  testWidgets('测试连通性：后端返回的结果真的显示在对话框里', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    const channel = MethodChannel('bandai/ui');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'testProvider') {
        return jsonEncode({
          'ok': true,
          'name': 'DeepSeek',
          'msg': '可用 · 812ms · 回 4 字',
          'code': 200,
          'ms': 812,
          'detail': '回复：pong',
        });
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Bridge.state.value = AppState.fromJson(
      jsonDecode(_fixture) as Map<String, dynamic>,
    );

    await tester.pumpWidget(
      PrismApp(
        title: 'BandAI',
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        theme: ThemeData(
          colorScheme: seededColorScheme(
            seedColor: const Color(0xFF2F7BEF),
            brightness: Brightness.light,
            style: ColorStyle.soft,
          ),
        ),
        builder: (context, child) => ViewScope(
          size: MediaQuery.sizeOf(context),
          isMobile: true,
          child: child!,
        ),
        home: Builder(
          builder: (context) => GestureDetector(
            onTap: () => showConnTest(context, 0, 'DeepSeek'),
            child: const Text('去测试'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('去测试'));
    await tester.pumpAndSettle();

    expect(find.text('测试连通性'), findsOneWidget);
    expect(find.text('可用 · 812ms · 回 4 字'), findsOneWidget);
    expect(find.text('回复：pong'), findsOneWidget);
    expect(find.text('HTTP 200 · 812 ms'), findsOneWidget);

    if (hasCjk) {
      await expectLater(
        find.byType(AlertDialog),
        matchesGoldenFile('goldens/conn_test_ok.png'),
      );
    }
  });
}
