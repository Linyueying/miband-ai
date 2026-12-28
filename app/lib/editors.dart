import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'bridge.dart';
import 'kit.dart';

const _thinkValues = ['', 'off', 'low', 'high', 'max'];
const _thinkLabels = ['默认', '关', '低', '高', '最高'];

Future<void> showSimpleNote(
  BuildContext context, {
  required String title,
  required String message,
}) {
  return showFloatingDialog<void>(
    context: context,
    child: AlertDialog(
      title: title,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
        child: Text(
          message,
          style: AppTextStyle.subheadline.of(
            context,
          ).copyWith(color: context.colorScheme.onSurfaceVariant, height: 1.5),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}

/// 供应商行菜单：设为当前 / 测试 / 编辑 / 删除。
Future<void> showProviderMenu(
  BuildContext context,
  int index,
  Provider provider,
) {
  return showFormSheet<void>(
    context: context,
    builder: (sheetContext) => _SheetBox(
      title: provider.name.isEmpty ? '供应商' : provider.name,
      children: [
        ValueRow(
          label: '设为当前',
          value: provider.active ? '使用中' : null,
          onTap: () {
            Bridge.call('setDefault', {'index': index});
            Navigator.of(sheetContext).pop();
          },
        ),
        ValueRow(
          label: '测试连通性',
          onTap: () {
            Navigator.of(sheetContext).pop();
            showConnTest(context, index, provider.name);
          },
        ),
        ValueRow(
          label: '编辑',
          onTap: () {
            Navigator.of(sheetContext).pop();
            showProviderEditor(context, index, provider);
          },
        ),
        ValueRow(
          label: '删除',
          labelColor: context.colorScheme.error,
          onTap: () {
            Navigator.of(sheetContext).pop();
            Bridge.call('deleteProvider', {'index': index});
          },
        ),
      ],
    ),
  );
}

/// 连通性测试：真的发一次最小请求，把状态码/耗时/回包片段摆在对话框里。
///
/// 早先这里是「弹个 toast 就完事」，而 toast 在界面上压根没有被渲染，
/// 所以用户看到的就是点了没反应 —— 现在结果直接回显，失败也给出原因。
Future<void> showConnTest(BuildContext context, int index, String name) {
  return showFloatingDialog<void>(
    context: context,
    dismissible: false,
    child: _TestDialog(index: index, name: name),
  );
}

class _TestDialog extends StatefulWidget {
  const _TestDialog({required this.index, required this.name});

  final int index;
  final String name;

  @override
  State<_TestDialog> createState() => _TestDialogState();
}

class _TestDialogState extends State<_TestDialog> {
  bool _loading = true;
  bool _ok = false;
  String _msg = '';
  String _detail = '';
  int _code = 0;
  int _ms = 0;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    final raw = await Bridge.call('testProvider', {'index': widget.index});
    var m = <String, dynamic>{};
    if (raw is String && raw.isNotEmpty) {
      try {
        final d = jsonDecode(raw);
        if (d is Map) m = Map<String, dynamic>.from(d);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _ok = m['ok'] == true;
      _msg = (m['msg'] ?? '').toString();
      _detail = (m['detail'] ?? '').toString();
      _code = (m['code'] is int) ? m['code'] as int : 0;
      _ms = (m['ms'] is int) ? m['ms'] as int : 0;
      if (_msg.isEmpty) _msg = '没有收到测试结果（后端没响应）';
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final name = widget.name.isEmpty ? '这个供应商' : widget.name;
    return AlertDialog(
      title: '测试连通性',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (_loading)
                  Text(
                    '正在发一次最小请求…',
                    style: AppTextStyle.subheadline.of(context).copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  )
                else ...[
                  StatusDot(on: _ok, size: 8),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.subheadline.of(
                        context,
                        emphasized: true,
                      ).copyWith(color: scheme.onSurface),
                    ),
                  ),
                ],
              ],
            ),
            if (!_loading) ...[
              const SizedBox(height: 8),
              Text(
                _msg,
                style: AppTextStyle.subheadline.of(context).copyWith(
                  color: _ok ? scheme.onSurface : scheme.error,
                  height: 1.45,
                ),
              ),
              if (_detail.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
                  decoration: BoxDecoration(
                    color: scheme.onSurface.withValues(alpha: 0.035),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _detail,
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption1.of(context).copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.55,
                    ),
                  ),
                ),
              ],
              if (_code > 0 || _ms > 0) ...[
                const SizedBox(height: 8),
                Text(
                  [
                    if (_code > 0) 'HTTP $_code',
                    if (_ms > 0) '$_ms ms',
                  ].join(' · '),
                  style: AppTextStyle.caption2.of(context).copyWith(
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _loading ? null : () => Navigator.of(context).pop(),
          child: Text(_loading ? '请稍候' : '关闭'),
        ),
      ],
    );
  }
}

/// 供应商编辑：名称 / 地址 / Key / 模型 / 思考深度。
Future<void> showProviderEditor(
  BuildContext context,
  int index,
  Provider provider,
) {
  final name = TextEditingController(text: provider.name);
  final url = TextEditingController(text: provider.baseUrl);
  final key = TextEditingController(text: provider.key);
  final model = TextEditingController(text: provider.model);
  var think = provider.think;

  return showFormSheet<void>(
    context: context,
    builder: (sheetContext) => StatefulBuilder(
      builder: (sheetContext, setSheetState) => _SheetBox(
        title: index >= 0 ? '编辑供应商' : '添加供应商',
        scrollable: true,
        children: [
          _Field(label: '名称', hint: '例如 DeepSeek', controller: name),
          _Field(
            label: 'Base URL',
            hint: 'https://…/v1/chat/completions',
            controller: url,
            keyboardType: TextInputType.url,
          ),
          _Field(
            label: 'API Key',
            hint: '粘贴你的 key',
            controller: key,
            obscure: true,
          ),
          _Field(
            label: '模型',
            hint: '例如 deepseek-flash',
            controller: model,
          ),
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 6),
            child: Text(
              '思考深度',
              style: AppTextStyle.caption1.of(sheetContext).copyWith(
                color: sheetContext.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          SegmentedControl<String>(
            segments: [
              for (var i = 0; i < _thinkValues.length; i++)
                (_thinkValues[i], _thinkLabels[i]),
            ],
            value: think,
            onChanged: (v) => setSheetState(() => think = v),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '关=none；低/高/最高=low/high/max；默认=跟供应商一致（DeepSeek 官方默认思考开、强度 high）。'
              '只在手机端可见思考过程，手环只显示正文。',
              style: AppTextStyle.caption2.of(sheetContext).copyWith(
                color: sheetContext.colorScheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: TonalButton(
              size: TonalButtonSize.bar,
              label: '保存',
              onPressed: () {
                final n = name.text.trim();
                final u = url.text.trim();
                if (n.isEmpty || u.isEmpty) {
                  showSimpleNote(
                    sheetContext,
                    title: '还没填完',
                    message: '名称和 Base URL 不能为空。',
                  );
                  return;
                }
                Bridge.call('saveProvider', {
                  'index': index,
                  'provider': {
                    'name': n,
                    'baseUrl': u,
                    'key': key.text.trim(),
                    'model': model.text.trim(),
                    'think': think,
                  },
                });
                Navigator.of(sheetContext).pop();
              },
            ),
          ),
        ],
      ),
    ),
  );
}

/// 系统提示词。
Future<void> showPromptEditor(BuildContext context, String text) {
  final controller = TextEditingController(text: text);
  return showFormSheet<void>(
    context: context,
    builder: (sheetContext) => _SheetBox(
      title: '系统提示词',
      scrollable: true,
      children: [
        Text(
          '手环发出的每次对话都会自动带上这段内容。',
          style: AppTextStyle.caption1.of(sheetContext).copyWith(
            color: sheetContext.colorScheme.onSurfaceVariant,
            height: 1.5,
          ),
        ),
        const SizedBox(height: 10),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 132),
          child: TextField(
            controller: controller,
            maxLines: 8,
            minLines: 5,
            decoration: _inputDecoration(
              sheetContext,
              '例如：你是手腕上的 AI 助手，回答简短口语化，不超过 60 字。',
            ),
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: TonalButton(
            size: TonalButtonSize.bar,
            label: '保存',
            onPressed: () {
              Bridge.call('setPrompt', {'text': controller.text.trim()});
              Navigator.of(sheetContext).pop();
            },
          ),
        ),
      ],
    ),
  );
}

/// 快捷短语。
Future<void> showChipEditor(BuildContext context, int index, String text) {
  final controller = TextEditingController(text: text);
  return showFormSheet<void>(
    context: context,
    builder: (sheetContext) => _SheetBox(
      title: index >= 0 ? '编辑短语' : '添加快捷短语',
      children: [
        _Field(label: '内容', hint: '例如 今天天气怎么样', controller: controller),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: TonalButton(
            size: TonalButtonSize.bar,
            label: '保存',
            onPressed: () {
              final v = controller.text.trim();
              if (v.isEmpty) {
                if (index >= 0) {
                  Bridge.call('saveChip', {'index': index, 'text': ''});
                }
                Navigator.of(sheetContext).pop();
                return;
              }
              Bridge.call('saveChip', {'index': index, 'text': v});
              Navigator.of(sheetContext).pop();
            },
          ),
        ),
        if (index >= 0) ...[
          const SizedBox(height: 6),
          ActionRow(
            label: '删除这条短语',
            destructive: true,
            small: true,
            onTap: () {
              Bridge.call('saveChip', {'index': index, 'text': ''});
              Navigator.of(sheetContext).pop();
            },
          ),
        ],
      ],
    ),
  );
}

/// 导出配置：支持脱敏（隐藏 API Key）或完整备份。
Future<void> showExportSheet(BuildContext context) {
  return showFormSheet<void>(
    context: context,
    builder: (sheetContext) => _SheetBox(
      title: '导出配置',
      children: [
        ValueRow(
          label: '隐藏 API Key 导出',
          subtitle: '清空所有供应商的 Key，适合分享或排查问题',
          showChevron: false,
          onTap: () {
            Navigator.of(sheetContext).pop();
            Bridge.call('exportConfig', {'includeKeys': false});
          },
        ),
        ValueRow(
          label: '完整导出（含 API Key）',
          subtitle: '保留全部 Key，仅用于个人换机备份',
          showChevron: false,
          onTap: () {
            Navigator.of(sheetContext).pop();
            Bridge.call('exportConfig', {'includeKeys': true});
          },
        ),
      ],
    ),
  );
}

class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.hint,
    required this.controller,
    this.obscure = false,
    this.keyboardType,
  });

  final String label;
  final String hint;
  final TextEditingController controller;
  final bool obscure;
  final TextInputType? keyboardType;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: AppTextStyle.caption1.of(context).copyWith(
              color: context.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: controller,
            obscureText: obscure,
            keyboardType: keyboardType,
            autocorrect: false,
            enableSuggestions: false,
            decoration: _inputDecoration(context, hint),
          ),
        ],
      ),
    );
  }
}

/// 大圆角输入：prism 的 AppInputBorder 圆角 14 + surfaceContainerHighest 填充。
InputDecoration _inputDecoration(BuildContext context, String hint) {
  return InputDecoration(
    hintText: hint,
    filled: true,
    border: AppShape.input.copyWith(borderRadius: AppRadius.all(14)),
  );
}

class _SheetBox extends StatelessWidget {
  const _SheetBox({
    required this.title,
    required this.children,
    this.scrollable = false,
  });

  final String title;
  final List<Widget> children;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.title3.of(
                    context,
                    emphasized: true,
                  ).copyWith(color: scheme.onSurface),
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).maybePop(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  child: Text(
                    '关闭',
                    style: AppTextStyle.subheadline.of(
                      context,
                    ).copyWith(color: scheme.primary),
                  ),
                ),
              ),
            ],
          ),
        ),
        ...children,
      ],
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: scrollable
          ? SingleChildScrollView(child: content)
          : SafeArea(top: false, child: content),
    );
  }
}
