import 'package:material_ui/material_ui.dart';

import 'bridge.dart';
import 'editors.dart';
import 'kit.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppState?>(
      valueListenable: Bridge.state,
      builder: (context, state, _) =>
          _preferences(context, state ?? const AppState()),
    );
  }

  static void openProviders(BuildContext context) =>
      _open(context, '供应商', _providers);

  Widget _preferences(BuildContext context, AppState state) {
    final provider = state.currentProvider;
    final prompt = state.prompt.trim();
    return ListView(
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        _category(context, '模型与对话'),
        ListTile(
          leading: const Icon(Icons.dns_outlined),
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
          onTap: () => openProviders(context),
        ),
        ListTile(
          leading: const Icon(Icons.notes_outlined),
          title: const Text('系统提示词'),
          subtitle: Text(
            prompt.isEmpty ? '设置回答风格和要求' : prompt,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => showPromptEditor(context, state.prompt),
        ),
        ListTile(
          leading: const Icon(Icons.keyboard_outlined),
          title: const Text('快捷短语'),
          subtitle: Text(
            state.chips.isEmpty ? '添加手环常用语' : '已添加 ${state.chips.length} 条',
          ),
          onTap: () => _open(context, '快捷短语', _chips),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.forum_outlined),
          title: const Text('多轮上下文'),
          subtitle: const Text('追问时带上最近 10 轮对话'),
          value: state.ctxEnabled,
          onChanged: (v) => Bridge.call('toggleContext', {'enabled': v}),
        ),
        _category(context, '手环与连接'),
        SwitchListTile(
          secondary: const Icon(Icons.watch_outlined),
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
        ListTile(
          leading: const Icon(Icons.sync),
          title: const Text('同步配置到手环'),
          subtitle: const Text('重新发送供应商、提示词和快捷短语'),
          onTap: () => Bridge.call('pushHello'),
        ),
        ListTile(
          leading: const Icon(Icons.monitor_heart_outlined),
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
        SwitchListTile(
          secondary: const Icon(Icons.history),
          title: const Text('记录最近对话'),
          subtitle: Text(
            state.chatLogEnabled ? '在手机上保留最近 30 条对话' : '不再记录新对话，已有记录保留',
          ),
          value: state.chatLogEnabled,
          onChanged: Bridge.saveChatLog,
        ),
        ListTile(
          leading: const Icon(Icons.delete_outline),
          title: const Text('清理对话数据'),
          subtitle: const Text('分别清空上下文或最近对话'),
          onTap: () => _open(context, '清理对话数据', _storage),
        ),
        ListTile(
          leading: const Icon(Icons.file_open_outlined),
          title: const Text('导入配置'),
          onTap: () => Bridge.call('importConfig'),
        ),
        ListTile(
          leading: const Icon(Icons.file_upload_outlined),
          title: const Text('导出配置'),
          onTap: () => showExportSheet(context),
        ),
        _category(context, '关于应用'),
        ListTile(
          leading: const Icon(Icons.bar_chart),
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
        ListTile(
          leading: const Icon(Icons.info_outline),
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
        style: Theme.of(context).textTheme.titleSmall
            ?.copyWith(color: Theme.of(context).colorScheme.primary),
      ),
    ),
  );

  // 子页面独立订阅原生状态，编辑后立即更新，返回时保留设置列表位置。
  static void _open(
    BuildContext context,
    String title,
    Widget Function(BuildContext, AppState) content,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: SafeArea(
            top: false,
            child: ValueListenableBuilder<AppState?>(
              valueListenable: Bridge.state,
              builder: (context, state, _) => ListView(
                padding: const EdgeInsets.symmetric(vertical: 12),
                children: [content(context, state ?? const AppState())],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _storage(BuildContext context, AppState state) => Column(
    children: [
      ListTile(
        title: const Text('清空全部上下文'),
        subtitle: Text('${state.ctxSessions} 个会话，共 ${state.ctxTurns} 轮'),
        leading: const Icon(Icons.forum_outlined),
        onTap: () => confirmClear(
          context,
          '清空全部上下文',
          '清空后，追问时将不再引用之前的对话。手机上的最近对话会保留。',
          'clearContext',
        ),
      ),
      ListTile(
        title: const Text('清空最近对话'),
        subtitle: Text('手机上共 ${state.chats.length} 条'),
        leading: const Icon(Icons.history),
        onTap: () => confirmClearChat(context),
      ),
    ],
  );

  static Widget _providers(BuildContext context, AppState state) {
    return Column(
      children: [
        if (state.providers.isEmpty)
          const ListTile(title: Text('还没有供应商'), subtitle: Text('添加供应商后即可配置模型')),
        for (final (index, provider) in state.providers.indexed)
          _providerRow(context, index, provider),
        FilledButton.tonal(
          onPressed: () => showProviderEditor(
            context,
            -1,
            const Provider(
              baseUrl: 'https://api.deepseek.com/v1/chat/completions',
            ),
          ),
          child: const Text('+ 添加供应商'),
        ),
        if (state.providers.isNotEmpty)
          const ListTile(subtitle: Text('点按供应商可切换、测试、编辑或删除。')),
      ],
    );
  }

  static Widget _providerRow(
    BuildContext context,
    int index,
    Provider provider,
  ) {
    final colors = Theme.of(context).colorScheme;
    final meta = [
      if (provider.model.isNotEmpty) provider.model,
      if (provider.thinkLabel.isNotEmpty) provider.thinkLabel,
      if (provider.dead) '已失效',
    ].join(' · ');
    return ListTile(
      title: Text(provider.name.isEmpty ? '未命名' : provider.name),
      subtitle: Text(meta.isEmpty ? provider.baseUrl : meta),
      trailing: provider.active
          ? Text('使用中', style: TextStyle(color: colors.primary))
          : const Icon(Icons.more_vert),
      onTap: () => showProviderMenu(context, index, provider),
    );
  }

  Widget _usage(BuildContext context, AppState state) {
    return Column(
      children: [
        ListTile(title: const Text('今日请求'), trailing: Text('${state.today} 次')),
        ListTile(
          title: const Text('今日成功'),
          trailing: Text('${state.todayOk} 次'),
        ),
        ListTile(title: const Text('累计请求'), trailing: Text('${state.total} 次')),
        ListTile(
          title: const Text('累计流量'),
          trailing: Text(humanBytes(state.bytes)),
        ),
        const Divider(),
      ],
    );
  }

  Widget _chips(BuildContext context, AppState state) {
    return Column(
      children: [
        if (state.chips.isEmpty) const ListTile(title: Text('还没有快捷短语')),
        for (final (index, chip) in state.chips.indexed)
          ListTile(
            title: Text(chip),
            onTap: () => showChipEditor(context, index, chip),
            trailing: TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: () =>
                  Bridge.call('saveChip', {'index': index, 'text': ''}),
              child: const Text('删除'),
            ),
          ),
        FilledButton.tonal(
          onPressed: () => showChipEditor(context, -1, ''),
          child: const Text('+ 添加快捷短语'),
        ),
        const ListTile(subtitle: Text('手环键盘上方的短语条按这里的顺序显示。')),
      ],
    );
  }

  Widget _logs(BuildContext context, AppState state) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        const ListTile(
          title: Text('最近请求'),
          subtitle: Text('显示最近 5 条请求，用量统计包含全部请求。'),
        ),
        if (state.logs.isEmpty) const ListTile(title: Text('在手环上提问后可查看请求记录')),
        for (final log in state.logs.take(5))
          ListTile(
            title: Text(log.url, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              [
                timeOf(log.time, withSeconds: true),
                '${log.ms} ms',
              ].where((e) => e.isNotEmpty).join(' · '),
            ),
            trailing: Text(
              '${log.code}',
              style: TextStyle(
                color: log.code == 200 ? colors.primary : colors.error,
              ),
            ),
          ),
      ],
    );
  }

  Widget _diagnostics(BuildContext context, AppState state) {
    final theme = Theme.of(context);
    final report = state.devLogs.isNotEmpty
        ? state.devLogs.join('\n')
        : state.crash.isEmpty
        ? '还没有记录'
        : state.crash;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state.lastError.isNotEmpty)
          ListTile(
            title: const Text('最近错误'),
            subtitle: Text(state.lastError),
            trailing: TextButton(
              onPressed: () => Bridge.call('refresh'),
              child: const Text('重试'),
            ),
          ),
        ListTile(
          title: const Text('小米运动健康'),
          subtitle: const Text('用于连接和管理手环'),
          trailing: Text(state.miHealth ? '已安装' : '未安装'),
        ),
        ListTile(
          title: const Text('手环连接'),
          subtitle: const Text('小米穿戴 SDK 报告的设备连接状态'),
          trailing: Text(state.connected ? '已连接' : '未连接'),
        ),
        ListTile(
          title: const Text('手环端应用与互联状态'),
          subtitle: Text(state.wearLinkLabel),
        ),
        ListTile(
          title: const Text('互联授权'),
          trailing: Text(state.bound ? '已授权' : '未授权'),
        ),
        const ListTile(title: Text('通信协议'), trailing: Text('FETCH 代理')),
        ListTile(
          title: const Text('监听状态'),
          trailing: Text(state.listening ? '运行中' : '未启动'),
        ),
        Card.filled(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SelectableText(report, style: theme.textTheme.bodySmall),
          ),
        ),
        TextButton(
          onPressed: () => Bridge.call('clearCrash'),
          child: const Text('清空诊断记录'),
        ),
      ],
    );
  }
}
