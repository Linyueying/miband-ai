import 'dart:convert';

import 'package:bandai_clean/bridge.dart';
import 'package:bandai_clean/home_page.dart';
import 'package:bandai_clean/main.dart' show BandAiApp;
import 'package:bandai_clean/settings_page.dart';
import 'package:bandai_clean/shell.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(Widget home) => BandAiApp(home: Scaffold(body: home));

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
  test('手环互联状态只在指定 SDK 错误时提示未检测到应用', () {
    const missing = 'requestPermission 失败: AppNotInstalledException: app not installed';
    expect(const AppState(lastError: missing).wearLinkStatus,
        WearLinkStatus.disconnected);
    expect(const AppState(connected: true).wearLinkStatus,
        WearLinkStatus.awaitingPermission);
    expect(const AppState(connected: true, lastError: missing).wearLinkStatus,
        WearLinkStatus.watchAppNotDetected);
    expect(
      const AppState(
        connected: true,
        lastError: 'requestPermission 失败: SecurityException: denied',
      ).wearLinkStatus,
      WearLinkStatus.awaitingPermission,
    );
    expect(
      const AppState(
        connected: true,
        lastError: 'getConnectedNodes 失败: AppNotInstalledException: app not installed',
      ).wearLinkStatus,
      WearLinkStatus.awaitingPermission,
    );
    expect(const AppState(connected: true, bound: true, lastError: missing).wearLinkStatus,
        WearLinkStatus.authorized);
    expect(const AppState(connected: true, bound: true, listening: true).wearLinkStatus,
        WearLinkStatus.listening);
  });

  testWidgets('未检测到手环端应用时显示安装引导，重试使用原监听流程', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    addTearDown(tester.view.reset);
    const channel = MethodChannel('bandai/ui');
    final calls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const missing = 'requestPermission 失败: AppNotInstalledException: app not installed';
    Bridge.state.value = const AppState(
      connected: true,
      device: '小米手环 9',
      lastError: missing,
    );
    await tester.pumpWidget(const BandAiApp());
    await tester.pumpAndSettle();
    expect(find.text('手环已连接，未检测到 BandAI'), findsOneWidget);
    expect(find.textContaining('请确认手环已安装并打开'), findsOneWidget);
    expect(find.text(missing), findsNothing);
    await tester.tap(find.text('重新检测'));
    await tester.pumpAndSettle();
    expect(calls.map((call) => call.method), ['startListen']);

    // Same callback on a newer disconnected/authorized UI snapshot must not
    // display a misleading old app-not-detected state.
    Bridge.state.value = const AppState(connected: false, lastError: missing);
    await tester.pumpAndSettle();
    expect(find.text('手环未连接'), findsOneWidget);
    expect(find.text('重新检测'), findsNothing);
    expect(find.text(missing), findsNothing);
    Bridge.state.value = const AppState(connected: true);
    await tester.pumpAndSettle();
    expect(find.text('手环已连接，待互联授权'), findsOneWidget);
    expect(find.text('重新检测'), findsNothing);
    Bridge.state.value = const AppState(connected: true, bound: true, lastError: missing);
    await tester.pumpAndSettle();
    expect(find.text('互联已授权，尚未监听'), findsOneWidget);
    expect(find.text('重新检测'), findsNothing);
    expect(find.text(missing), findsNothing);
    Bridge.state.value = const AppState(connected: true, bound: true, listening: true);
    await tester.pumpAndSettle();
    expect(find.text('正在为手环代联网'), findsOneWidget);
    expect(find.text('停止监听'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页避开挖孔和手势区，底部导航不遮挡最后一项', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    tester.view.viewPadding = const FakeViewPadding(top: 48, bottom: 32);
    tester.view.padding = tester.view.viewPadding;
    addTearDown(tester.view.reset);
    Bridge.state.value = const AppState(build: 'test');

    await tester.pumpWidget(const BandAiApp(home: AppShell(initialIndex: 1)));
    await tester.pumpAndSettle();
    final bar = find.byType(AppBar);
    final title = find.descendant(of: bar, matching: find.text('设置'));
    expect(tester.getTopLeft(title).dy, greaterThanOrEqualTo(48));
    expect(
      tester.getTopLeft(find.text('模型与对话')).dy,
      greaterThan(tester.getBottomLeft(title).dy),
    );
    final style = Theme.of(tester.element(bar)).appBarTheme.systemOverlayStyle!;
    expect(style.statusBarColor, const Color(0x00000000));
    expect(style.statusBarIconBrightness, Brightness.dark);
    expect(style.systemStatusBarContrastEnforced, false);

    await tester.drag(find.byType(ListView), const Offset(0, -1500));
    await tester.pumpAndSettle();
    final navigation = find.byType(NavigationBar);
    expect(
      tester.getBottomLeft(find.text('构建版本 test')).dy,
      lessThan(tester.getTopLeft(navigation).dy),
    );
    expect(tester.getBottomLeft(find.text('对话')).dy, lessThanOrEqualTo(748));
  });

  testWidgets('设置整行切换，清理数据需要确认，取消不清空', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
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

    Bridge.state.value = const AppState(ctxSessions: 2, ctxTurns: 4);
    await tester.pumpWidget(_app(const SettingsPage()));
    await tester.pumpAndSettle();
    expect(find.text('清空全部上下文'), findsNothing);
    for (final entry in const {
      '多轮上下文': 'toggleContext',
      '后台常驻': 'toggleAutoListen',
      '记录最近对话': 'toggleChatLog',
    }.entries) {
      await tester.ensureVisible(find.text(entry.key));
      await tester.tap(find.text(entry.key));
      await tester.pumpAndSettle();
      expect(calls.single.method, entry.value);
      expect(calls.single.arguments, {'enabled': false});
      calls.clear();
    }
    await tester.scrollUntilVisible(find.text('清理对话数据'), 300);
    await tester.pumpAndSettle();
    await tester.tap(find.text('清理对话数据'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清空最近对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.tap(find.text('清空全部上下文'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    expect(calls.single.method, 'clearContext');
  });

  testWidgets('供应商详情与设置摘要同步更新', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    Bridge.state.value = const AppState();
    await tester.pumpWidget(_app(const SettingsPage()));
    await tester.pumpAndSettle();
    expect(find.text('+ 添加供应商'), findsNothing);
    await tester.tap(find.text('供应商'));
    await tester.pumpAndSettle();
    expect(find.text('+ 添加供应商'), findsOneWidget);
    Bridge.state.value = AppState.fromJson(jsonDecode(_baseState));
    await tester.pumpAndSettle();
    expect(find.text('使用中'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('DeepSeek · deepseek-chat'), findsOneWidget);
  });

  testWidgets('供应商表单在小屏键盘上方校验并保存完整配置', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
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
    Bridge.state.value = const AppState();
    await tester.pumpWidget(const BandAiApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加供应商'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('+ 添加供应商'));
    await tester.pumpAndSettle();

    Future<void> tapVisible(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    final save = find.text('保存');
    await tapVisible(save);
    expect(calls, isEmpty);
    expect(find.text('名称 不能为空'), findsOneWidget);
    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(4));
    await tester.enterText(fields.first, ' Demo ');
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await tester.pumpAndSettle();
    await tester.enterText(fields.at(2), 'example');
    await tester.enterText(fields.last, 'demo-model');
    await tapVisible(find.text('高'));
    await tapVisible(save);
    expect(calls.single.method, 'saveProvider');
    expect(calls.single.arguments, {
      'index': -1,
      'provider': {
        'name': 'Demo',
        'baseUrl': 'https://api.deepseek.com/v1/chat/completions',
        'key': 'example',
        'model': 'demo-model',
        'think': 'high',
      },
    });
  });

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

    await tester.tap(find.text('快捷短语'));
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

  testWidgets('对话首页可控制监听、同步配置并直接管理供应商', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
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
    Bridge.state.value = const AppState(chatLogEnabled: false);
    await tester.pumpWidget(const BandAiApp());
    await tester.pumpAndSettle();
    expect(find.text('手环未连接'), findsOneWidget);
    expect(find.textContaining('记录已关闭'), findsOneWidget);
    expect(find.text('清空'), findsNothing);
    await tester.tap(find.text('开始监听'));
    await tester.pumpAndSettle();

    Bridge.state.value = AppState.fromJson(jsonDecode(_baseState));
    await tester.pumpAndSettle();
    expect(find.text('小米手环 9'), findsOneWidget);
    expect(find.text('今日请求 3 次'), findsOneWidget);
    expect(find.text('帮我写一句祝福').hitTestable(), findsOneWidget);
    await tester.tap(find.text('停止监听'));
    await tester.tap(find.text('同步配置'));
    await tester.pumpAndSettle();
    expect(calls.map((call) => call.method), [
      'startListen',
      'stopListen',
      'pushHello',
    ]);

    await tester.tap(find.text('deepseek-chat'));
    await tester.pumpAndSettle();
    expect(find.text('+ 添加供应商'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    expect(find.text('清空最近对话'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(calls, hasLength(3));
  });

  testWidgets('小屏大字体下长问答可滚动，展开思考后复制按钮位于导航上方', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 28);
    tester.view.padding = tester.view.viewPadding;
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final model = 'long-model-name-' * 5;
    Bridge.state.value = AppState(
      connected: true,
      listening: true,
      device: '小米手环' * 10,
      providers: [Provider(name: '供应商' * 8, model: model)],
      chats: [
        ChatEntry(
          time: 1762812345000,
          question: '在手环上提问' * 3,
          answer: '一段较长的回答。' * 14,
          model: model,
          reason: '这是一段思考过程。' * 10,
          think: 'max',
        ),
      ],
    );
    await tester.pumpWidget(const BandAiApp());
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('BandAI')).dy, greaterThanOrEqualTo(44));
    final list = find.byType(ListView);
    await tester.drag(list, const Offset(0, -2500));
    await tester.pumpAndSettle();
    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();
    await tester.drag(list, const Offset(0, -1500));
    await tester.pumpAndSettle();
    expect(find.text('复制思考').hitTestable(), findsOneWidget);
    expect(
      tester.getBottomLeft(find.text('复制思考')).dy,
      lessThan(tester.getTopLeft(find.byType(NavigationBar)).dy),
    );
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
