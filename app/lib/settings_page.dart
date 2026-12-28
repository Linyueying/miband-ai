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
    return ValueListenableBuilder<AppState?>(
      valueListenable: Bridge.state,
      builder: (context, state, _) {
        return PrismPage(
          title: '设置',
          // glass 预设把构建号挂在标题旁；其余预设置为 null，不画。
          titleBadge: state?.build,
          body: AppBarClearance(
            child: ListView(
              // 底部给底部 dock 让位：insetOf + 24（≥ 任务要求的 +12），
              // 滚到底时最后那段 footer 完整露在 dock 上面。
              padding: EdgeInsets.fromLTRB(16, 8, 16, dockClearanceOf(context)),
              children: [
                _providers(context, state),
                _prompt(context, state),
                _background(context, state),
                _context_(context, state),
                _chatLog(context, state),
                _usage(context, state),
                _chips(context, state),
                _logs(context, state),
                _diagnostics(context, state),
                _config(context),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
                  child: Text(
                    'BandAI 手机端 · 构建 ${state?.build ?? ''}',
                    style: AppTextStyle.caption2.of(context).copyWith(
                      color: context.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _providers(BuildContext context, AppState? state) {
    final providers = state?.providers ?? const <Provider>[];
    return Section(
      title: '供应商',
      footer: '点一行切换或编辑；长按不了就用行末菜单。思考深度只影响支持思考的模型。',
      children: [
        if (providers.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Text(
              '还没有供应商，点下面按钮添加',
              style: AppTextStyle.subheadline.of(context).copyWith(
                color: context.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        for (var i = 0; i < providers.length; i++)
          _providerRow(context, i, providers[i]),
        ActionRow(
          label: '+ 添加供应商',
          onTap: () => showProviderEditor(
            context,
            -1,
            const Provider(baseUrl: 'https://api.deepseek.com/v1/chat/completions'),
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

  Widget _prompt(BuildContext context, AppState? state) {
    final p = state?.prompt ?? '';
    return Section(
      title: '系统提示词',
      children: [
        ValueRow(
          label: p.isEmpty ? '未设置' : '已启用 · ${p.length} 字',
          subtitle: p.isEmpty
              ? '回答尽量简短，不超过两行'
              : p.replaceAll('\n', ' '),
          value: '编辑',
          valueColor: context.colorScheme.primary,
          onTap: () => showPromptEditor(context, p),
        ),
      ],
    );
  }

  Widget _background(BuildContext context, AppState? state) {
    final on = state?.autoListen ?? true;
    final err = state?.lastError ?? '';
    return Section(
      title: '后台常驻',
      footer: '开着时手机端会挂一条常驻通知，手环随时提问都能直接回答；关掉后只有打开 App 时才回复。',
      children: [
        ListRow(
          title: Text(
            '手环代理',
            style: AppTextStyle.body.of(
              context,
            ).copyWith(color: context.colorScheme.onSurface),
          ),
          subtitle: Text(
            on
                ? (state?.listening ?? false)
                      ? '运行中 · 已注册监听'
                      : '已开启 · 正在连手表'
                : '已关闭 · 不自动回复',
            style: AppTextStyle.caption1.of(context).copyWith(
              color: (state?.listening ?? false) && on
                  ? onlineGreen
                  : context.colorScheme.onSurfaceVariant,
            ),
          ),
          trailing: Switch(
            value: on,
            onChanged: (v) => Bridge.call('toggleAutoListen', {'enabled': v}),
          ),
        ),
        if (err.isNotEmpty)
          ValueRow(
            label: '最近错误',
            subtitle: err,
            value: '重试',
            valueColor: context.colorScheme.primary,
            onTap: () => Bridge.call('refresh'),
          ),
      ],
    );
  }

  Widget _context_(BuildContext context, AppState? state) {
    final on = state?.ctxEnabled ?? true;
    return Section(
      title: '多轮上下文',
      footer: '代理层按会话自动补历史，每个会话最多 10 轮；只保留最近 5 个会话。手环上退出快应用重进就是新对话。',
      children: [
        ListRow(
          title: Text(
            '手机端补历史',
            style: AppTextStyle.body.of(
              context,
            ).copyWith(color: context.colorScheme.onSurface),
          ),
          subtitle: Text(
            on
                ? '已开启 · ${state?.ctxSessions ?? 0} 个会话 / ${state?.ctxTurns ?? 0} 轮'
                : '已关闭 · 手环只发单轮',
            style: AppTextStyle.caption1.of(context).copyWith(
              color: context.colorScheme.onSurfaceVariant,
            ),
          ),
          trailing: Switch(
            value: on,
            onChanged: (v) => Bridge.call('toggleContext', {'enabled': v}),
          ),
        ),
        ActionRow(
          label: '清空全部上下文',
          onTap: () => Bridge.call('clearContext'),
        ),
      ],
    );
  }

  Widget _chatLog(BuildContext context, AppState? state) {
    final on = state?.chatLogEnabled ?? true;
    return Section(
      title: '最近对话',
      footer: '只影响手机端这份记录；关掉后手环照常提问，只是不再往这里存。',
      children: [
        ListRow(
          title: Text(
            '记录最近对话',
            style: AppTextStyle.body.of(
              context,
            ).copyWith(color: context.colorScheme.onSurface),
          ),
          subtitle: Text(
            on ? '已开启 · 最多保留 30 条' : '已关闭 · 不再记录新对话，已有记录保留',
            style: AppTextStyle.caption1.of(context).copyWith(
              color: context.colorScheme.onSurfaceVariant,
            ),
          ),
          trailing: Switch(
            value: on,
            onChanged: (v) => Bridge.saveChatLog(v),
          ),
        ),
        ActionRow(
          label: '清空最近对话',
          destructive: true,
          small: true,
          onTap: () => Bridge.call('clearChat'),
        ),
      ],
    );
  }

  /// 用量：4 行 label/value 改成 2×2 的数值块，像 prism 的统计卡。
  Widget _usage(BuildContext context, AppState? state) {
    final s = state;
    return Section(
      title: '用量',
      footer: '明细只保留最近 100 条；今日/累计是独立计数，不会卡在 100。',
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: _StatTile(
                      label: '今日请求',
                      value: '${s?.today ?? 0} 次',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _StatTile(
                      label: '今日成功',
                      value: '${s?.todayOk ?? 0} 次',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _StatTile(
                      label: '累计请求',
                      value: '${s?.total ?? 0} 次',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _StatTile(
                      label: '累计流量',
                      value: humanBytes(s?.bytes ?? 0),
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

  Widget _chips(BuildContext context, AppState? state) {
    final chips = state?.chips ?? const <String>[];
    return Section(
      title: '快捷短语',
      footer: '手环键盘上方的短语条，按这里的顺序显示。',
      children: [
        if (chips.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Text(
              '还没有快捷短语',
              style: AppTextStyle.subheadline.of(context).copyWith(
                color: context.colorScheme.onSurfaceVariant,
              ),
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
              onPressed: () => Bridge.call('saveChip', {'index': i, 'text': ''}),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Text(
                  '删除',
                  style: AppTextStyle.body.of(context).copyWith(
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

  Widget _logs(BuildContext context, AppState? state) {
    final scheme = context.colorScheme;
    final logs = state?.logs ?? const <LogEntry>[];
    return Section(
      title: '最近请求',
      children: [
        if (logs.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Text(
              '还没有请求记录，手表发一次请求就会出现',
              style: AppTextStyle.subheadline.of(context).copyWith(
                color: context.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        for (final l in logs.take(5))
          ListRow(
            title: Text(
              l.url,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.footnote.of(
                context,
              ).copyWith(color: context.colorScheme.onSurface),
            ),
            subtitle: Text(
              [timeOf(l.time, withSeconds: true), '${l.ms} ms']
                  .where((e) => e.isNotEmpty)
                  .join(' · '),
              style: AppTextStyle.caption2.of(context).copyWith(
                color: context.colorScheme.onSurfaceVariant,
              ),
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

  Widget _diagnostics(BuildContext context, AppState? state) {
    final crash = state?.crash ?? '';
    return Section(
      title: '诊断',
      children: [
        ValueRow(
          label: '小米运动健康',
          subtitle: '手环连接由它维持，没装就拉不到设备',
          value: (state?.miHealth ?? false) ? '已安装' : '未安装',
          valueColor: (state?.miHealth ?? false)
              ? null
              : context.colorScheme.error,
        ),
        ValueRow(
          label: '设备绑定',
          subtitle: '小米穿戴 SDK 报告的连接标志',
          value: (state?.bound ?? false) ? '已连接' : '未连接',
        ),
        ValueRow(
          label: '监听状态',
          value: (state?.listening ?? false) ? '运行中' : '未启动',
        ),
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
              style: AppTextStyle.caption2.of(context).copyWith(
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
  String _diagText(AppState? state, String crash) {
    final logs = state?.devLogs ?? const <String>[];
    if (logs.isNotEmpty) return logs.join('\n');
    if (crash.isNotEmpty) return crash;
    return '还没有记录';
  }

  Widget _config(BuildContext context) {
    return Section(
      title: '配置',
      children: [
        ValueRow(
          label: '立即重推配置',
          subtitle: '把手环端的供应商、提示词、短语重新下发一次',
          onTap: () => Bridge.call('pushConfig'),
          value: '同步',
          valueColor: context.colorScheme.primary,
        ),
        ValueRow(
          label: '导入配置',
          onTap: () => Bridge.call('importConfig'),
        ),
        ValueRow(
          label: '导出配置',
          onTap: () => showExportSheet(context),
        ),
      ],
    );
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
                style: AppTextStyle.title2.of(context).copyWith(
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
                style: AppTextStyle.caption2.of(context).copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
