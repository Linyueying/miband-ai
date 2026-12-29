import 'package:flutter/material.dart' as m;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'bridge.dart';
import 'editors.dart';
import 'kit.dart';
import 'style.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return PrismPage(
      title: '设置',
      body: AppBarClearance(
        child: m.Theme(
          data: m.ThemeData(
            colorScheme: m.ColorScheme.fromSeed(seedColor: scheme.primary)
                .copyWith(
                  onSurface: scheme.onSurface,
                  onSurfaceVariant: scheme.onSurfaceVariant,
                ),
            listTileTheme: const m.ListTileThemeData(
              visualDensity: m.VisualDensity(vertical: -1),
              contentPadding: EdgeInsets.symmetric(horizontal: 20),
              minLeadingWidth: 32,
            ),
          ),
          child: Padding(
            padding: EdgeInsets.only(
              bottom: dockClearanceOf(context, spacing: 8),
            ),
            child: m.Material(
              type: m.MaterialType.transparency,
              child: ValueListenableBuilder<AppState?>(
                valueListenable: Bridge.state,
                builder: (context, state, _) =>
                    _preferences(context, state ?? const AppState()),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _preferences(BuildContext context, AppState state) {
    final provider = state.currentProvider;
    final prompt = state.prompt.trim();
    return ListView(
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        _category(context, '模型与对话'),
        m.ListTile(
          leading: const Icon(m.Icons.dns_outlined),
          title: const Text('供应商'),
          subtitle: Text(
            provider == null
                ? '添加模型服务'
                : [
                    if (provider.name.isNotEmpty) provider.name,
                    if (provider.model.isNotEmpty) provider.model,
                    if (provider.dead) '已失效',
                    if (provider.name.isEmpty && provider.model.isEmpty) '未命名',
                  ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => _open(context, '供应商', _providers),
        ),
        m.ListTile(
          leading: const Icon(m.Icons.notes_outlined),
          title: const Text('系统提示词'),
          subtitle: Text(
            prompt.isEmpty ? '设置回答风格和要求' : prompt,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => showPromptEditor(context, state.prompt),
        ),
        m.ListTile(
          leading: const Icon(m.Icons.keyboard_outlined),
          title: const Text('快捷短语'),
          subtitle: Text(
            state.chips.isEmpty ? '添加手环常用语' : '已添加 ${state.chips.length} 条',
          ),
          onTap: () => _open(context, '快捷短语', _chips),
        ),
        m.SwitchListTile(
          secondary: const Icon(m.Icons.forum_outlined),
          title: const Text('多轮上下文'),
          subtitle: const Text('追问时带上最近 10 轮对话'),
          value: state.ctxEnabled,
          onChanged: (v) => Bridge.call('toggleContext', {'enabled': v}),
        ),
        _category(context, '手环与连接'),
        m.SwitchListTile(
          secondary: const Icon(m.Icons.watch_outlined),
          title: const Text('后台常驻'),
          subtitle: Text(
            !state.autoListen
                ? '关闭后不自动回复'
                : state.listening
                ? '后台监听手环并显示常驻通知'
                : '正在连接手环',
          ),
          value: state.autoListen,
          onChanged: (v) => Bridge.call('toggleAutoListen', {'enabled': v}),
        ),
        m.ListTile(
          leading: const Icon(m.Icons.sync),
          title: const Text('同步配置到手环'),
          subtitle: const Text('重新发送供应商、提示词和快捷短语'),
          onTap: () => Bridge.call('pushHello'),
        ),
        m.ListTile(
          leading: const Icon(m.Icons.monitor_heart_outlined),
          title: const Text('连接诊断'),
          subtitle: Text(
            state.lastError.isNotEmpty
                ? state.lastError
                : state.bound
                ? '手环已连接'
                : '手环未连接',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => _open(context, '连接诊断', _diagnostics),
        ),
        _category(context, '数据与隐私'),
        m.SwitchListTile(
          secondary: const Icon(m.Icons.history),
          title: const Text('记录最近对话'),
          subtitle: Text(
            state.chatLogEnabled ? '在手机上保留最近 30 条对话' : '不再记录新对话，已有记录保留',
          ),
          value: state.chatLogEnabled,
          onChanged: Bridge.saveChatLog,
        ),
        m.ListTile(
          leading: const Icon(m.Icons.delete_outline),
          title: const Text('清理对话数据'),
          subtitle: const Text('分别清空上下文或最近对话'),
          onTap: () => _open(context, '清理对话数据', _storage),
        ),
        m.ListTile(
          leading: const Icon(m.Icons.file_open_outlined),
          title: const Text('导入配置'),
          onTap: () => Bridge.call('importConfig'),
        ),
        m.ListTile(
          leading: const Icon(m.Icons.file_upload_outlined),
          title: const Text('导出配置'),
          onTap: () => showExportSheet(context),
        ),
        _category(context, '关于应用'),
        m.ListTile(
          leading: const Icon(m.Icons.bar_chart),
          title: const Text('用量与最近请求'),
          subtitle: Text('今日请求 ${state.today} 次，成功 ${state.todayOk} 次'),
          onTap: () => _open(
            context,
            '用量与最近请求',
            (context, state) => Column(
              children: [_usage(context, state), _logs(context, state)],
            ),
          ),
        ),
        m.ListTile(
          leading: const Icon(m.Icons.info_outline),
          title: const Text('BandAI 手机端'),
          subtitle: Text('构建版本 ${state.build}'),
        ),
      ],
    );
  }

  Widget _category(BuildContext context, String name) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(68, 16, 20, 4),
      child: Text(
        name,
        style: m.Theme.of(context).textTheme.titleSmall
            ?.copyWith(color: m.Theme.of(context).colorScheme.primary),
      ),
    ),
  );

  // 子页面独立订阅原生状态，编辑后立即更新，返回时保留设置列表位置。
  void _open(
    BuildContext context,
    String title,
    Widget Function(BuildContext, AppState) content,
  ) {
    Navigator.of(context).push(
      CardPageRoute<void>(
        builder: (context) => PrismPage(
          title: title,
          body: AppBarClearance(
            child: ValueListenableBuilder<AppState?>(
              valueListenable: Bridge.state,
              builder: (context, state, _) => ListView(
                padding: EdgeInsets.only(
                  top: 12,
                  bottom: MediaQuery.paddingOf(context).bottom + 24,
                ),
                children: [content(context, state ?? const AppState())],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _storage(BuildContext context, AppState state) => Section(
    children: [
      ValueRow(
        label: '清空全部上下文',
        subtitle: '${state.ctxSessions} 个会话，共 ${state.ctxTurns} 轮',
        labelColor: context.colorScheme.error,
        onTap: () => confirmClear(
          context,
          '清空全部上下文',
          '清空后，追问时将不再引用之前的对话。手机上的最近对话会保留。',
          'clearContext',
        ),
      ),
      ValueRow(
        label: '清空最近对话',
        subtitle: '手机上共 ${state.chats.length} 条',
        labelColor: context.colorScheme.error,
        onTap: () => confirmClearChat(context),
      ),
    ],
  );

  Widget _providers(BuildContext context, AppState state) {
    final providers = state.providers;
    return Section(
      footer: '点按供应商可切换、测试、编辑或删除。',
      children: [
        if (providers.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Text(
              '还没有供应商，点下面按钮添加',
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(color: context.colorScheme.onSurfaceVariant),
            ),
          ),
        for (var i = 0; i < providers.length; i++)
          _providerRow(context, i, providers[i]),
        ActionRow(
          label: '+ 添加供应商',
          onTap: () => showProviderEditor(
            context,
            -1,
            const Provider(
              baseUrl: 'https://api.deepseek.com/v1/chat/completions',
            ),
          ),
        ),
      ],
    );
  }

  Widget _providerRow(BuildContext context, int index, Provider p) {
    final scheme = context.colorScheme;
    final meta = [
      if (p.model.isNotEmpty) p.model,
      if (p.thinkLabel.isNotEmpty) p.thinkLabel,
      if (p.dead) '已失效',
    ].join(' · ');
    return ValueRow(
      label: p.name.isEmpty ? '未命名' : p.name,
      subtitle: meta.isEmpty ? p.baseUrl : meta,
      value: p.active ? '使用中' : '切换',
      valueColor: p.active ? scheme.primary : (p.dead ? scheme.error : null),
      onTap: () => showProviderMenu(context, index, p),
    );
  }

  /// 用量：4 行 label/value 改成 2×2 的数值块，像 prism 的统计卡。
  Widget _usage(BuildContext context, AppState state) {
    return Section(
      title: '用量',
      footer: '此页显示最近 5 条请求，用量统计包含全部请求。',
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: _StatTile(label: '今日请求', value: '${state.today} 次'),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _StatTile(
                      label: '今日成功',
                      value: '${state.todayOk} 次',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _StatTile(label: '累计请求', value: '${state.total} 次'),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _StatTile(
                      label: '累计流量',
                      value: humanBytes(state.bytes),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _chips(BuildContext context, AppState state) {
    final chips = state.chips;
    return Section(
      footer: '手环键盘上方的短语条，按这里的顺序显示。',
      children: [
        if (chips.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Text(
              '还没有快捷短语',
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(color: context.colorScheme.onSurfaceVariant),
            ),
          ),
        for (var i = 0; i < chips.length; i++)
          ValueRow(
            label: chips[i],
            onTap: () => showChipEditor(context, i, chips[i]),
            trailing: PressSurface(
              fill: const Color(0x00000000),
              shape: AppShape.none,
              ringStandsOff: true,
              onPressed: () =>
                  Bridge.call('saveChip', {'index': i, 'text': ''}),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Text(
                  '删除',
                  style: AppTextStyle.body
                      .of(context)
                      .copyWith(
                        color: context.colorScheme.error,
                        fontWeight: FontWeight.w500,
                      ),
                ),
              ),
            ),
            showChevron: false,
          ),
        ActionRow(
          label: '+ 添加快捷短语',
          onTap: () => showChipEditor(context, -1, ''),
        ),
      ],
    );
  }

  Widget _logs(BuildContext context, AppState state) {
    final scheme = context.colorScheme;
    final logs = state.logs;
    return Section(
      title: '最近请求',
      children: [
        if (logs.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Text(
              '还没有请求记录，在手环上提问后可查看',
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(color: context.colorScheme.onSurfaceVariant),
            ),
          ),
        for (final l in logs.take(5))
          ListRow(
            title: Text(
              l.url,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: context.colorScheme.onSurface),
            ),
            subtitle: Text(
              [
                timeOf(l.time, withSeconds: true),
                '${l.ms} ms',
              ].where((e) => e.isNotEmpty).join(' · '),
              style: AppTextStyle.caption2
                  .of(context)
                  .copyWith(color: context.colorScheme.onSurfaceVariant),
            ),
            // 状态码做成 chip：200 走 success 容器，其余走 error 容器。
            trailing: TonalChip(
              label: '${l.code}',
              color: l.code == 200
                  ? scheme.successContainer
                  : scheme.errorContainer,
              foregroundColor: l.code == 200
                  ? scheme.onSuccessContainer
                  : scheme.onErrorContainer,
            ),
          ),
      ],
    );
  }

  Widget _diagnostics(BuildContext context, AppState state) {
    final crash = state.crash;
    return Section(
      children: [
        if (state.lastError.isNotEmpty)
          ValueRow(
            label: '最近错误',
            subtitle: state.lastError,
            value: '重试',
            onTap: () => Bridge.call('refresh'),
          ),
        ValueRow(
          label: '小米运动健康',
          subtitle: '用于连接和管理手环',
          value: state.miHealth ? '已安装' : '未安装',
          valueColor: state.miHealth ? null : context.colorScheme.error,
        ),
        ValueRow(
          label: '设备绑定',
          subtitle: '小米穿戴 SDK 报告的连接标志',
          value: state.bound ? '已连接' : '未连接',
        ),
        ValueRow(label: '监听状态', value: state.listening ? '运行中' : '未启动'),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
            decoration: ShapeDecoration(
              color: context.colorScheme.surfaceContainerHighest.withValues(
                alpha: 0.55,
              ),
              shape: AppShape.all(14),
            ),
            child: Text(
              _diagText(state, crash),
              style: AppTextStyle.caption2
                  .of(context)
                  .copyWith(
                    color: context.colorScheme.onSurfaceVariant,
                    height: 1.5,
                  ),
            ),
          ),
        ),
        ActionRow(label: '清空诊断记录', onTap: () => Bridge.call('clearCrash')),
      ],
    );
  }

  /// 诊断区显示 SDK 最近几步的结果，出问题时用户截一张图就能定位。
  String _diagText(AppState state, String crash) {
    final logs = state.devLogs;
    if (logs.isNotEmpty) return logs.join('\n');
    if (crash.isNotEmpty) return crash;
    return '还没有记录';
  }
}

/// 「用量」里的一块数值卡：tinted 底、圆角 18、数字 title2/w600、标签 caption2。
class _StatTile extends StatelessWidget {
  const _StatTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final preset = uiStylePreset;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: ShapeDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.55),
        shape: AppShape.all(18),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // C（glass）在每块左上角点一颗 8% 主色的圆点。
          if (preset.statCornerDot)
            Positioned(
              left: -6,
              top: -6,
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.primary.withValues(alpha: 0.08),
                ),
              ),
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.title2
                    .of(context)
                    .copyWith(
                      // B/C 的数字用主色，A 保持 onSurface。
                      color: preset.statAccentNumber
                          ? scheme.primary
                          : scheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
