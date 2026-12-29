import 'package:flutter/material.dart' as m;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'bridge.dart';
import 'glyphs.dart';
import 'kit.dart';
import 'main_tab_body.dart';
import 'settings_page.dart';
import 'style.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return PrismPage(
      title: 'BandAI',
      actions: [
        ValueListenableBuilder<AppState?>(
          valueListenable: Bridge.state,
          builder: (context, state, _) => Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Text(
              state == null ? '' : '今日请求 ${state.today} 次',
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: context.colorScheme.onSurfaceVariant),
            ),
          ),
        ),
        if (!uiStylePreset.dock)
          IconButton(
            tooltip: '设置',
            onPressed: () => Navigator.of(
              context,
            ).push(CardPageRoute<void>(builder: (_) => const SettingsPage())),
            icon: const GlyphIcon(AppGlyphs.settings),
          ),
      ],
      body: MainTabBody(
        child: ValueListenableBuilder<AppState?>(
          valueListenable: Bridge.state,
          builder: (context, state, _) {
            if (state == null) {
              return const Center(child: m.CircularProgressIndicator());
            }
            final theme = m.Theme.of(context);
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              children: [
                _ConnectionCard(state: state),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text('最近对话', style: theme.textTheme.titleMedium),
                      ),
                    ),
                    if (state.chats.isNotEmpty)
                      m.TextButton(
                        onPressed: () => confirmClearChat(context),
                        child: const Text('清空'),
                      ),
                  ],
                ),
                if (!state.chatLogEnabled || state.chats.isEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: state.chats.isEmpty ? 40 : 8,
                    ),
                    child: Text(
                      !state.chatLogEnabled
                          ? '记录已关闭，可在设置中开启「记录最近对话」'
                          : '在手环上提问后，对话会显示在这里',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                for (final chat in state.chats)
                  _ChatCard(
                    key: ValueKey((chat.time, chat.question)),
                    entry: chat,
                    thinkLabel: _thinkLabelOf(state, chat),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  // 优先使用提问时的档位，只有旧记录才按供应商或模型反查。
  String _thinkLabelOf(AppState state, ChatEntry chat) {
    if (chat.think.isNotEmpty) return chat.thinkLabel;
    for (final provider in state.providers) {
      if (chat.model.isNotEmpty &&
          (provider.model == chat.model || provider.name == chat.model)) {
        return provider.thinkLabel;
      }
    }
    return '';
  }
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final theme = m.Theme.of(context);
    final scheme = theme.colorScheme;
    final provider = state.currentProvider;
    final listening = state.listening;
    final connected = state.connected;
    final name = state.device.isEmpty ? '小米手环' : state.device;
    final status = connected
        ? (listening ? '正在为手环代联网' : '手环已连接，尚未监听')
        : (state.miHealth ? '请在小米运动健康中连接手环' : '请先安装小米运动健康并配对手环');

    return m.Material(
      color: context.colorScheme.surfaceContainerLow,
      shape: cardShapeOf(20),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          m.ListTile(
            contentPadding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            leading: m.CircleAvatar(
              backgroundColor: connected
                  ? const Color(0xFFE0F6EE)
                  : scheme.surfaceContainerHighest,
              foregroundColor: connected
                  ? const Color(0xFF137753)
                  : scheme.onSurfaceVariant,
              child: const Icon(m.Icons.watch_outlined),
            ),
            title: Text(
              connected ? name : '手环未连接',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium,
            ),
            subtitle: Text(status),
          ),
          if (state.lastError.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                state.lastError,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
              ),
            ),
          m.ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            leading: SizedBox(
              width: 40,
              child: Icon(m.Icons.dns_outlined, color: scheme.primary),
            ),
            title: Text(
              provider == null
                  ? '添加供应商'
                  : provider.name.isEmpty
                  ? '未命名供应商'
                  : provider.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              provider == null
                  ? '配置模型后即可提问'
                  : provider.dead
                  ? '供应商已失效，请切换'
                  : provider.model.isEmpty
                  ? '未设置模型'
                  : provider.model,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(m.Icons.chevron_right),
            onTap: () => SettingsPage.openProviders(context),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: m.FilledButton(
                    onPressed: () =>
                        Bridge.call(listening ? 'stopListen' : 'startListen'),
                    style: m.FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: Text(listening ? '停止监听' : '开始监听'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: m.FilledButton.tonal(
                    onPressed: () => Bridge.call('pushHello'),
                    style: m.FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: const Text('同步配置'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ChatCard extends StatefulWidget {
  const _ChatCard({super.key, required this.entry, required this.thinkLabel});

  final ChatEntry entry;
  final String thinkLabel;

  @override
  State<_ChatCard> createState() => _ChatCardState();
}

class _ChatCardState extends State<_ChatCard>
    with AutomaticKeepAliveClientMixin {
  bool _open = false;

  @override
  bool get wantKeepAlive => _open;

  void _toggleReason() {
    setState(() => _open = !_open);
    updateKeepAlive();
  }

  Future<void> _copy(String text, String toast) async {
    await Clipboard.setData(ClipboardData(text: text.trim()));
    Bridge.showToast(toast);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = m.Theme.of(context);
    final scheme = theme.colorScheme;
    final c = widget.entry;
    final caption = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final hasAnswer = c.answer.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: m.Material(
        color: context.colorScheme.surfaceContainerLow,
        shape: cardShapeOf(18),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      c.question,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (c.time > 0) ...[
                    const SizedBox(width: 12),
                    Text(timeOf(c.time), style: caption),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Text(
                hasAnswer ? c.answer : '等待模型回复…',
                style: theme.textTheme.bodyLarge?.copyWith(
                  height: 1.55,
                  color: hasAnswer ? scheme.onSurface : scheme.onSurfaceVariant,
                ),
              ),
              if (c.model.isNotEmpty || widget.thinkLabel.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Wrap(
                    spacing: 12,
                    children: [
                      if (c.model.isNotEmpty)
                        Text(
                          c.model,
                          style: caption,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      if (widget.thinkLabel.isNotEmpty)
                        Text(widget.thinkLabel, style: caption),
                    ],
                  ),
                ),
              Wrap(
                alignment: c.hasReason
                    ? WrapAlignment.spaceBetween
                    : WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (c.hasReason)
                    m.TextButton(
                      onPressed: _toggleReason,
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 4,
                        children: [
                          const Text('思考过程'),
                          Text(_open ? '收起' : '展开'),
                          Icon(
                            _open ? m.Icons.expand_less : m.Icons.expand_more,
                            size: 18,
                          ),
                        ],
                      ),
                    ),
                  if (hasAnswer)
                    m.TextButton.icon(
                      onPressed: () => _copy(c.answer, '已复制回答'),
                      icon: const Icon(m.Icons.copy_outlined, size: 16),
                      label: const Text('复制'),
                    ),
                ],
              ),
              if (_open && c.hasReason)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        c.reason.trim(),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          height: 1.6,
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: m.TextButton(
                          onPressed: () => _copy(c.reason, '已复制思考过程'),
                          child: const Text('复制思考'),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
