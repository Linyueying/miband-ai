import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'bridge.dart';

const systemBars = SystemUiOverlayStyle(
  statusBarColor: Color(0x00000000),
  statusBarIconBrightness: Brightness.dark,
  statusBarBrightness: Brightness.light,
  systemStatusBarContrastEnforced: false,
  systemNavigationBarColor: Color(0x00000000),
  systemNavigationBarDividerColor: Color(0x00000000),
  systemNavigationBarIconBrightness: Brightness.dark,
  systemNavigationBarContrastEnforced: false,
);

String humanBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / 1048576).toStringAsFixed(1)} MB';
}

String timeOf(int ms, {bool withSeconds = false}) {
  if (ms <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  final hm = '${two(d.hour)}:${two(d.minute)}';
  return withSeconds ? '$hm:${two(d.second)}' : hm;
}

Future<void> confirmClearChat(BuildContext context) => confirmClear(
  context,
  '清空最近对话',
  '只删手机端这份记录（最多 30 条），手环和上下文不受影响。',
  'clearChat',
);

Future<void> confirmClear(
  BuildContext context,
  String title,
  String message,
  String method,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      scrollable: true,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('清空'),
        ),
      ],
    ),
  );
  if (ok == true) await Bridge.call(method);
}
