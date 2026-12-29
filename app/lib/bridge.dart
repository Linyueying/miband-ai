import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'settings_page.dart';

String thinkLabelOf(String think) => switch (think) {
  'off' => '思考关',
  'low' => '思考低',
  'high' => '思考高',
  'max' => '思考最高',
  _ => '',
};

class Provider {
  const Provider({
    this.name = '',
    this.baseUrl = '',
    this.key = '',
    this.model = '',
    this.think = '',
    this.active = false,
    this.dead = false,
  });

  final String name;
  final String baseUrl;
  final String key;
  final String model;
  final String think;
  final bool active;
  final bool dead;

  factory Provider.fromJson(Map<String, dynamic> j) => Provider(
    name: j['name'] ?? '',
    baseUrl: j['baseUrl'] ?? '',
    key: j['key'] ?? '',
    model: j['model'] ?? '',
    think: j['think'] ?? '',
    active: j['active'] == true,
    dead: j['dead'] == true,
  );

  Map<String, dynamic> toJson() => {
    'name': name,
    'baseUrl': baseUrl,
    'key': key,
    'model': model,
    'think': think,
  };

  String get thinkLabel => thinkLabelOf(think);

  Provider copyWith({
    String? name,
    String? baseUrl,
    String? key,
    String? model,
    String? think,
  }) => Provider(
    name: name ?? this.name,
    baseUrl: baseUrl ?? this.baseUrl,
    key: key ?? this.key,
    model: model ?? this.model,
    think: think ?? this.think,
  );
}

class StatLine {
  const StatLine(this.label, this.value);
  final String label;
  final String value;
}

class LogEntry {
  const LogEntry({
    this.time = 0,
    this.url = '',
    this.code = 0,
    this.ms = 0,
    this.bytes = 0,
  });

  final int time;
  final String url;
  final int code;
  final int ms;
  final int bytes;

  factory LogEntry.fromJson(Map<String, dynamic> j) => LogEntry(
    time: (j['t'] ?? 0) is int ? j['t'] as int : 0,
    url: j['url'] ?? '',
    code: (j['code'] ?? 0) is int ? j['code'] as int : 0,
    ms: (j['ms'] ?? 0) is int ? j['ms'] as int : 0,
    bytes: (j['bytes'] ?? 0) is int ? j['bytes'] as int : 0,
  );
}

class ChatEntry {
  const ChatEntry({
    this.time = 0,
    this.question = '',
    this.answer = '',
    this.model = '',
    this.reason = '',
    this.think = '',
  });

  final int time;
  final String question;
  final String answer;
  final String model;

  /// 模型的思考过程（reasoning_content）。只给手机端展开看，手环拿不到。
  final String reason;

  /// 当时请求所用的思考档位（"k" 字段）；旧记录为空时再按供应商兜底反查。
  final String think;

  bool get hasReason => reason.trim().isNotEmpty;

  String get thinkLabel => thinkLabelOf(think);

  factory ChatEntry.fromJson(Map<String, dynamic> j) => ChatEntry(
    time: (j['t'] ?? 0) is int ? j['t'] as int : 0,
    question: j['u'] ?? '',
    answer: j['a'] ?? '',
    model: j['m'] ?? '',
    reason: j['r'] ?? '',
    think: j['k'] ?? '',
  );
}

/// Presentation only: this describes the SDK result, not an installation probe.
enum WearLinkStatus {
  disconnected,
  watchAppNotDetected,
  awaitingPermission,
  authorized,
  listening,
}

class AppState {
  const AppState({
    this.build = '',
    this.connected = false,
    this.listening = false,
    this.frag = true,
    this.bound = false,
    this.device = '',
    this.providers = const [],
    this.chips = const [],
    this.prompt = '',
    this.ctxEnabled = true,
    this.ctxSessions = 0,
    this.ctxTurns = 0,
    this.today = 0,
    this.todayOk = 0,
    this.total = 0,
    this.ok = 0,
    this.bytes = 0,
    this.logs = const [],
    this.chats = const [],
    this.chatLogEnabled = true,
    this.crash = '',
    this.autoListen = true,
    this.lastError = '',
    this.miHealth = false,
    this.devLogs = const [],
  });

  final String build;
  final bool connected;
  final bool listening;

  /// 是否找到了宿主的 MessageFragment（找不到说明原生首页没起来，桥接读不到状态）。
  final bool frag;

  /// 小米 SDK 已返回互联授权（与蓝牙设备已连接不同）。
  final bool bound;
  final String device;
  final List<Provider> providers;
  final List<String> chips;
  final String prompt;
  final bool ctxEnabled;
  final int ctxSessions;
  final int ctxTurns;
  final int today;

  /// 今日成功数（code == 200），来自手机端的独立日计数。
  final int todayOk;
  final int total;

  /// 明细口径：最近 100 条里的成功数。
  final int ok;
  final int bytes;
  final List<LogEntry> logs;
  final List<ChatEntry> chats;

  /// 「记录最近对话」开关：关掉后不再写新记录，已有记录保留。
  final bool chatLogEnabled;
  final String crash;

  /// 「后台常驻」开关：关掉后手环消息不再自动回复。
  final bool autoListen;

  /// 最近一次 SDK 错误，界面上直接显示，省得用户翻日志。
  final String lastError;
  final bool miHealth;
  final List<String> devLogs;

  /// 仅在实际授权调用返回对应异常时提示未检测到手环端应用。
  /// 尚未授权并不能证明未安装；不改变 SDK 的授权或监听状态。
  bool get hasWatchAppNotDetectedError => RegExp(
    r'^(?:requestPermission 失败|申请权限异常): AppNotInstalledException(?::|$)',
  ).hasMatch(lastError);

  bool get watchAppNotDetected =>
      connected && !listening && !bound && hasWatchAppNotDetectedError;

  WearLinkStatus get wearLinkStatus {
    if (!connected) return WearLinkStatus.disconnected;
    if (listening) return WearLinkStatus.listening;
    if (watchAppNotDetected) return WearLinkStatus.watchAppNotDetected;
    if (bound) return WearLinkStatus.authorized;
    return WearLinkStatus.awaitingPermission;
  }

  String get wearLinkLabel => switch (wearLinkStatus) {
    WearLinkStatus.disconnected => miHealth
        ? '请在小米运动健康中连接手环'
        : '请先安装小米运动健康并配对手环',
    WearLinkStatus.watchAppNotDetected => '手环已连接，未检测到 BandAI',
    WearLinkStatus.awaitingPermission => '手环已连接，待互联授权',
    WearLinkStatus.authorized => '互联已授权，尚未监听',
    WearLinkStatus.listening => '正在为手环代联网',
  };

  Provider? get currentProvider {
    for (final p in providers) {
      if (p.active) return p;
    }
    return providers.isEmpty ? null : providers.first;
  }

  static List<T> _list<T>(dynamic raw, T Function(Map<String, dynamic>) f) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => f(Map<String, dynamic>.from(e)))
        .toList(growable: false);
  }

  /// 缺字段/类型不对时给默认值。注意别写成 `(j[k] ?? 0) is int ? j[k] as int : 0`——
  /// key 不存在时前半句是 `0 is int`（true），后半句却对 null 强转，直接 crash。
  static int _intOr(dynamic raw, int fallback) => raw is int ? raw : fallback;

  factory AppState.fromJson(Map<String, dynamic> j) => AppState(
    build: j['build'] ?? '',
    connected: j['connected'] == true,
    listening: j['listening'] == true,
    frag: j['frag'] != false,
    bound: j['bound'] == true,
    device: j['device'] ?? '',
    providers: _list(j['providers'], Provider.fromJson),
    chips: (j['chips'] is List)
        ? (j['chips'] as List).map((e) => e.toString()).toList()
        : const [],
    prompt: j['prompt'] ?? '',
    ctxEnabled: j['ctxEnabled'] != false,
    ctxSessions: _intOr(j['ctxSessions'], 0),
    ctxTurns: _intOr(j['ctxTurns'], 0),
    today: _intOr(j['today'], 0),
    todayOk: _intOr(j['todayOk'], 0),
    total: _intOr(j['total'], 0),
    ok: _intOr(j['ok'], 0),
    bytes: _intOr(j['bytes'], 0),
    logs: _list(j['logs'], LogEntry.fromJson),
    chats: _list(j['chats'], ChatEntry.fromJson),
    chatLogEnabled: j['chatLogEnabled'] != false,
    crash: j['crash'] ?? '',
    autoListen: j['autoListen'] != false,
    lastError: j['lastError'] ?? '',
    miHealth: j['miHealth'] == true,
    devLogs: (j['devLogs'] is List)
        ? (j['devLogs'] as List).map((e) => e.toString()).toList()
        : const [],
  );
}

/// 与 Java 侧的 MethodChannel 桥：所有数据都来自手机端现有的后端类。
class Bridge {
  Bridge._();

  static const _channel = MethodChannel('bandai/ui');

  /// 桌面/模拟器预览用：没有 Java 后端时灌一份示例数据。
  static const bool demo = bool.fromEnvironment('DEMO');

  static final ValueNotifier<AppState?> state = ValueNotifier<AppState?>(null);
  static final messengerKey = GlobalKey<ScaffoldMessengerState>();

  static void showToast(String text) {
    final message = text.trim();
    if (message.isEmpty) return;
    messengerKey.currentState
      ?..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(milliseconds: 2600),
        ),
      );
  }

  static GlobalKey<NavigatorState>? _nav;

  static void attach(GlobalKey<NavigatorState> nav) {
    _nav = nav;
    if (demo) {
      Future<void>.delayed(const Duration(milliseconds: 200), () {
        state.value = AppState.fromJson(
          jsonDecode(_demoJson) as Map<String, dynamic>,
        );
      });
      return;
    }
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'state':
          final raw = call.arguments;
          if (raw is String && raw.isNotEmpty) {
            final decoded = jsonDecode(raw);
            if (decoded is Map) {
              state.value = AppState.fromJson(
                Map<String, dynamic>.from(decoded),
              );
            }
          }
          break;
        case 'toast':
          final text = call.arguments;
          if (text is String) Bridge.showToast(text);
          break;
        case 'openSettings':
          final nav = _nav?.currentState;
          if (nav != null) {
            nav.push(
              MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  appBar: AppBar(title: const Text('设置')),
                  body: const SafeArea(top: false, child: SettingsPage()),
                ),
              ),
            );
          }
          break;
        case 'back':
          final nav = _nav?.currentState;
          if (nav != null && nav.canPop()) {
            nav.pop();
          } else {
            await _channel.invokeMethod('finish');
          }
          break;
      }
      return null;
    });
  }

  /// 「记录最近对话」开关，与 setDefault / toggleContext 同一套通道。
  static void saveChatLog(bool v) =>
      Bridge.call('toggleChatLog', {'enabled': v});

  /// 调后端。返回值原样透传（连通性测试用它拿 HTTP 结果）；失败返回 null。
  static Future<Object?> call(String method, [Object? args]) async {
    if (demo) {
      showToast('预览模式：$method');
      return null;
    }
    try {
      return await _channel.invokeMethod<Object?>(method, args);
    } catch (_) {
      // 后端不可用时（例如桌面预览）静默忽略。
      return null;
    }
  }
}

const _demoJson = r'''
{
  "build": "c2",
  "connected": true,
  "listening": true,
  "device": "小米手环 9",
  "providers": [
    {"name": "DeepSeek", "baseUrl": "https://api.deepseek.com/v1/chat/completions", "key": "sk-demo", "model": "deepseek-flash", "think": "high", "active": true, "dead": false},
    {"name": "Kimi", "baseUrl": "https://api.moonshot.cn/v1/chat/completions", "key": "sk-demo2", "model": "kimi-k2", "think": "", "active": false, "dead": false}
  ],
  "chips": ["你好，介绍一下你自己", "讲个冷笑话", "今天天气怎么样"],
  "prompt": "你是手腕上的 AI 助手，回答简短口语化，不超过 60 字。",
  "ctxEnabled": true,
  "ctxSessions": 2,
  "ctxTurns": 7,
  "today": 23,
  "total": 418,
  "ok": 402,
  "bytes": 1834211,
  "logs": [
    {"t": 1762812345000, "url": "api.deepseek.com", "code": 200, "ms": 1180, "bytes": 2048},
    {"t": 1762812100000, "url": "api.deepseek.com", "code": 200, "ms": 960, "bytes": 1890},
    {"t": 1762810800000, "url": "api.deepseek.com", "code": 429, "ms": 240, "bytes": 320},
    {"t": 1762809000000, "url": "api.deepseek.com", "code": 200, "ms": 1420, "bytes": 2310}
  ],
  "chats": [
    {"t": 1762812345000, "u": "帮我写一句生日祝福", "a": "愿你新的一岁里，想要的都拥有，喜欢的都如愿。生日快乐！", "m": "deepseek-flash", "r": "用户要的是生日祝福，一句话，口语化。不要堆成语。参考：愿你想要的都拥有，喜欢的都如愿。"},
    {"t": 1762812100000, "u": "今天天气怎么样", "a": "我这边拿不到实时天气，你把城市名告诉我就能查。", "m": "deepseek-flash", "r": ""}
  ],
  "crash": ""
}
''';
