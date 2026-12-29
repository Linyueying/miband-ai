import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'bridge.dart';

Future<void> _sheet(BuildContext context, String title, WidgetBuilder builder) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              builder(context),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<void> showProviderMenu(
  BuildContext context,
  int index,
  Provider provider,
) {
  return _sheet(
    context,
    provider.name.isEmpty ? '供应商' : provider.name,
    (sheet) => Column(
      children: [
        ListTile(
          title: const Text('设为当前'),
          trailing: provider.active ? const Text('使用中') : null,
          onTap: () {
            Navigator.pop(sheet);
            Bridge.call('setDefault', {'index': index});
          },
        ),
        ListTile(
          title: const Text('测试连通性'),
          onTap: () {
            Navigator.pop(sheet);
            showConnTest(context, index, provider.name);
          },
        ),
        ListTile(
          title: const Text('编辑'),
          onTap: () {
            Navigator.pop(sheet);
            showProviderEditor(context, index, provider);
          },
        ),
        ListTile(
          title: const Text('删除'),
          textColor: Theme.of(context).colorScheme.error,
          onTap: () {
            Navigator.pop(sheet);
            Bridge.call('deleteProvider', {'index': index});
          },
        ),
      ],
    ),
  );
}

Future<void> showConnTest(BuildContext context, int index, String name) {
  final result = Bridge.call('testProvider', {'index': index});
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => FutureBuilder<Object?>(
      future: result,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        return AlertDialog(
          title: const Text('测试连通性'),
          scrollable: true,
          content: loading
              ? const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LinearProgressIndicator(),
                    SizedBox(height: 16),
                    Text('正在发送测试请求…'),
                  ],
                )
              : _testResult(context, name, snapshot.data),
          actions: [
            TextButton(
              onPressed: loading ? null : () => Navigator.pop(context),
              child: Text(loading ? '请稍候' : '关闭'),
            ),
          ],
        );
      },
    ),
  );
}

Widget _testResult(BuildContext context, String name, Object? raw) {
  Map<String, dynamic> data = {};
  if (raw is String) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) data = decoded;
    } on FormatException {
      // 旧版后端可能返回非 JSON 文本，按未收到有效结果处理。
    }
  }
  final theme = Theme.of(context);
  final ok = data['ok'] == true;
  final msg = (data['msg'] ?? '').toString();
  final detail = (data['detail'] ?? '').toString();
  final code = data['code'];
  final ms = data['ms'];
  final stats = [
    if (code is int && code > 0) 'HTTP $code',
    if (ms is int && ms > 0) '$ms ms',
  ];
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Icon(
            ok ? Icons.check_circle_outline : Icons.error_outline,
            color: ok ? theme.colorScheme.primary : theme.colorScheme.error,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              name.isEmpty ? '当前供应商' : name,
              style: theme.textTheme.titleMedium,
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Text(msg.isEmpty ? '没有收到测试结果' : msg),
      if (detail.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(detail, maxLines: 6, overflow: TextOverflow.ellipsis),
      ],
      if (stats.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(stats.join(' · '), style: theme.textTheme.bodySmall),
      ],
    ],
  );
}

const _thinkLevels = {
  '': '默认',
  'off': '关',
  'low': '低',
  'high': '高',
  'max': '最高',
};

Future<void> showProviderEditor(
  BuildContext context,
  int index,
  Provider provider,
) {
  final form = GlobalKey<FormState>();
  final values = provider.toJson();
  return _sheet(context, index >= 0 ? '编辑供应商' : '添加供应商', (sheet) {
    Widget field(
      String key,
      String label,
      String hint, {
      bool required = false,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextFormField(
        initialValue: values[key],
        decoration: InputDecoration(labelText: label, hintText: hint),
        obscureText: key == 'key',
        keyboardType: key == 'baseUrl' ? TextInputType.url : TextInputType.text,
        autocorrect: false,
        enableSuggestions: false,
        validator: (v) =>
            required && (v ?? '').trim().isEmpty ? '$label 不能为空' : null,
        onSaved: (v) => values[key] = (v ?? '').trim(),
      ),
    );

    return Form(
      key: form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          field('name', '名称', '例如 DeepSeek', required: true),
          field(
            'baseUrl',
            'Base URL',
            'https://…/v1/chat/completions',
            required: true,
          ),
          field('key', 'API Key', '粘贴 API Key'),
          field('model', '模型', '例如 deepseek-flash'),
          const Text('思考深度'),
          StatefulBuilder(
            builder: (context, update) => Wrap(
              spacing: 8,
              children: [
                for (final level in _thinkLevels.entries)
                  ChoiceChip(
                    label: Text(level.value),
                    selected: values['think'] == level.key,
                    onSelected: (_) =>
                        update(() => values['think'] = level.key),
                  ),
              ],
            ),
          ),
          Text(
            '默认跟随供应商。手环只显示回答正文，思考过程可在手机上查看。',
            style: Theme.of(sheet).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              form.currentState!.save();
              Bridge.call('saveProvider', {'index': index, 'provider': values});
              Navigator.pop(sheet);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  });
}

Future<void> showPromptEditor(BuildContext context, String text) {
  return _sheet(
    context,
    '系统提示词',
    (sheet) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('手环发出的每次对话都会自动带上这段内容。'),
        const SizedBox(height: 12),
        TextFormField(
          initialValue: text,
          onChanged: (value) => text = value,
          maxLines: 8,
          minLines: 5,
          decoration: const InputDecoration(hintText: '例如，回答简短口语化，不超过 60 字。'),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () {
            Bridge.call('setPrompt', {'text': text.trim()});
            Navigator.pop(sheet);
          },
          child: const Text('保存'),
        ),
      ],
    ),
  );
}

Future<void> showChipEditor(BuildContext context, int index, String text) {
  return _sheet(context, index >= 0 ? '编辑短语' : '添加快捷短语', (sheet) {
    void save(String value) {
      if (value.isNotEmpty || index >= 0) {
        Bridge.call('saveChip', {'index': index, 'text': value});
      }
      Navigator.pop(sheet);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          initialValue: text,
          onChanged: (value) => text = value,
          decoration: const InputDecoration(
            labelText: '内容',
            hintText: '例如 今天天气怎么样',
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () => save(text.trim()),
          child: const Text('保存'),
        ),
        if (index >= 0)
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(sheet).colorScheme.error,
            ),
            onPressed: () => save(''),
            child: const Text('删除这条短语'),
          ),
      ],
    );
  });
}

Future<void> showExportSheet(BuildContext context) {
  return _sheet(context, '导出配置', (sheet) {
    void export(bool includeKeys) {
      Navigator.pop(sheet);
      Bridge.call('exportConfig', {'includeKeys': includeKeys});
    }

    return Column(
      children: [
        ListTile(
          title: const Text('隐藏 API Key 导出'),
          subtitle: const Text('导出文件不含密钥，适合分享或排查问题'),
          onTap: () => export(false),
        ),
        ListTile(
          title: const Text('完整导出（含 API Key）'),
          subtitle: const Text('保留全部密钥，仅用于个人换机备份'),
          onTap: () => export(true),
        ),
      ],
    );
  });
}
