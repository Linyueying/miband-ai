import 'dart:convert';

import 'package:bandai_clean/bridge.dart';
import 'package:bandai_clean/home_page.dart';
import 'package:bandai_clean/i18n.dart';
import 'package:bandai_clean/kit.dart';
import 'package:bandai_clean/settings_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

Widget _app(Widget home) => PrismApp(
  title: 'BandAI',
  debugShowCheckedModeBanner: false,
  locale: const Locale('zh', 'CN'),
  supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
  localizationsDelegates: const [
    ZhUiLocalizations.delegate,
    DefaultWidgetsLocalizations.delegate,
  ],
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
    child: ToastHost(child: child!),
  ),
  home: home,
);

const _baseState = '''
{
  "build": "clean-15",
  "connected": true,
  "listening": true,
  "device": "小米手环 9",
  "providers": [
    {"name": "DeepSeek", "baseUrl": "https://api.deepseek.com/v1/chat/completions", "key": "sk-demo", "model": "deepseek-chat", "think": "off", "active": true}
  ],
  "chips": ["讲个笑话", "今天天气怎么样"],
  "prompt": "简短回答",
  "ctxEnabled": true,
  "ctxSessions": 1,
  "ctxTurns": 2,
  "today": 3,
  "todayOk": 3,
  "total": 9,
  "ok": 9,
  "bytes": 2048,
  "logs": [],
  "chats": [
    {"t": 1762812345000, "u": "帮我写一句祝福", "a": "愿你岁岁常欢愉。", "m": "DeepSeek", "r": "保持简短口语化。", "k": "high"},
    {"t": 1762812100000, "u": "旧记录问题", "a": "旧记录回答", "m": "DeepSeek", "r": ""}
  ],
  "autoListen": true,
  "lastError": "",
  "miHealth": true,
  "devLogs": []
}
''';

void main() {
  testWidgets('快捷短语：行末删除按钮与编辑器内删除都调用 saveChip 清空', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    const channel = MethodChannel('bandai/ui');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Bridge.state.value = AppState.fromJson(
      jsonDecode(_baseState) as Map<String, dynamic>,
    );

    await tester.pumpWidget(_app(const SettingsPage()));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('讲个笑话'), 300);
    await tester.pumpAndSettle();

    // 1. 直接点第一条右侧的「删除」
    await tester.tap(find.text('删除').first);
    await tester.pumpAndSettle();

    expect(calls, hasLength(1));
    expect(calls.last.method, 'saveChip');
    expect(calls.last.arguments, {'index': 0, 'text': ''});

    // 2. 点第二条主体进入编辑弹窗，再点「删除这条短语」
    await tester.tap(find.text('今天天气怎么样'));
    await tester.pumpAndSettle();
    expect(find.text('编辑短语'), findsOneWidget);
    expect(find.text('删除这条短语'), findsOneWidget);

    await tester.tap(find.text('删除这条短语'));
    await tester.pumpAndSettle();

    expect(calls, hasLength(2));
    expect(calls.last.method, 'saveChip');
    expect(calls.last.arguments, {'index': 1, 'text': ''});
  });

  testWidgets('最近对话：保留历史思考档位，并支持复制回答与思考过程', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    String? copied;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<dynamic, dynamic>;
        copied = args['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    Bridge.state.value = AppState.fromJson(
      jsonDecode(_baseState) as Map<String, dynamic>,
    );

    await tester.pumpWidget(_app(const HomePage()));
    await tester.pumpAndSettle();

    // 第一条自带 k="high"，虽然当前供应商已改为 think="off"，仍应显示「思考高」；
    // 第二条旧记录无 k 字段，按供应商名兜底显示「思考关」。
    expect(find.text('思考高'), findsOneWidget);
    expect(find.text('思考关'), findsOneWidget);

    // 复制第一条回答
    await tester.tap(find.text('复制').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(copied, '愿你岁岁常欢愉。');
    expect(find.text('已复制回答'), findsOneWidget);

    // 展开思考并复制思考过程
    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();
    expect(find.text('复制思考'), findsOneWidget);

    await tester.tap(find.text('复制思考'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(copied, '保持简短口语化。');
    expect(find.text('已复制思考过程'), findsOneWidget);

    // 等待 toast 定时器结束，避免测试退出时残留 pending timer
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('导出配置：可选择隐藏 API Key 或完整导出', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    const channel = MethodChannel('bandai/ui');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Bridge.state.value = AppState.fromJson(
      jsonDecode(_baseState) as Map<String, dynamic>,
    );

    await tester.pumpWidget(_app(const SettingsPage()));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('导出配置'), 400);
    await tester.pumpAndSettle();

    await tester.tap(find.text('导出配置'));
    await tester.pumpAndSettle();
    expect(find.text('隐藏 API Key 导出'), findsOneWidget);

    await tester.tap(find.text('隐藏 API Key 导出'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'exportConfig');
    expect(calls.last.arguments, {'includeKeys': false});

    await tester.tap(find.text('导出配置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完整导出（含 API Key）'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'exportConfig');
    expect(calls.last.arguments, {'includeKeys': true});
  });
}
