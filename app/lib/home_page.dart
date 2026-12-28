import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'bridge.dart';
import 'glyphs.dart';
import 'kit.dart';
import 'settings_page.dart';
import 'style.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppState?>(
      valueListenable: Bridge.state,
      builder: (context, state, _) {
        final preset = uiStylePreset;
        return PrismPage(
          title: 'BandAI',
          // glass 预设把构建号挂在标题旁；其余预设置为 null，不画。
          titleBadge: state?.build,
          // 挂了 dock 的预设从 dock 进设置，右上角这颗就不再重复。
          actions: preset.dock ? const [] : [_settingsButton(context)],
          body: AppBarClearance(
            child: ListView(
              // 底部给底部 dock 让位：insetOf + 24（≥ 任务要求的 +12）。
              padding: EdgeInsets.fromLTRB(16, 8, 16, dockClearanceOf(context)),
              children: [
                _StatusCard(state: state),
                const SizedBox(height: 22),
                _facts(context, state),
                _chatHeader(context, state),
                const SizedBox(height: 8),
                _chatList(context, state),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    '手环连上后会自己拉起 BandAI；小米运动健康只需装着并配对手环，不用一直开在后台。',
                    style: AppTextStyle.caption1.of(context).copyWith(
                      color: context.colorScheme.onSurfaceVariant,
                      height: 1.5,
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

  /// 右上角的玻璃圆钮：prism 的 IconButton（AppShape.full + 主色 tint）。
  /// 图标用跟 dock 同一颗调节滑杆（lib/glyphs.dart），读到的是「设置」。
  Widget _settingsButton(BuildContext context) {
    final scheme = context.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: IconButton(
        tooltip: '设置',
        onPressed: () => _openSettings(context),
        icon: const GlyphIcon(AppGlyphs.settings),
        style: ButtonStyle.from(
          foregroundColor: scheme.primary,
          backgroundColor: context.raisedSurfaceLevel.colorOf(scheme),
        ),
      ),
    );
  }

  Widget _facts(BuildContext context, AppState? state) {
    final scheme = context.colorScheme;
    final p = state?.currentProvider;
    return Section(
      title: '当前连接',
      children: [
        ValueRow(label: '协议', value: 'FETCH 代理'),
        ValueRow(
          label: '供应商',
          value: p == null ? '未配置' : p.name,
          valueColor: p == null ? scheme.error : null,
          onTap: () => _openSettings(context),
        ),
        ValueRow(
          label: '模型',
          value: p == null || p.model.isEmpty ? '—' : p.model,
        ),
        // 「本次请求」不再是「左标签右数字」，给一颗 TonalChip 数值胶囊。
        ValueRow(
          label: '本次请求',
          trailing: TonalChip(
            label: '${state?.today ?? 0} 次',
            color: scheme.primaryContainer,
            foregroundColor: scheme.onPrimaryContainer,
          ),
        ),
      ],
    );
  }

  Widget _chatHeader(BuildContext context, AppState? state) {
    final scheme = context.colorScheme;
    final empty = state == null || state.chats.isEmpty;
    final off = state?.chatLogEnabled == false;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionTitle(
            title: '最近对话',
            count: state?.chats.length ?? 0,
            // 「清空」是可选的附属动作：onSurfaceVariant 的 caption1，不再是蓝字。
            action: empty
                ? null
                : PressSurface(
                    fill: const Color(0x00000000),
                    shape: AppShape.none,
                    ringStandsOff: true,
                    onPressed: () => _confirmClearChat(context),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 6,
                      ),
                      child: Text(
                        '清空',
                        style: AppTextStyle.caption1.of(context).copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
          ),
          if (off)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                decoration: ShapeDecoration(
                  color: scheme.secondaryContainer.withValues(alpha: 0.55),
                  shape: AppShape.all(14),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: scheme.primary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '记录已关闭（设置里可打开）',
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(
                              color: scheme.onSecondaryContainer,
                              height: 1.4,
                            ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _chatList(BuildContext context, AppState? state) {
    final scheme = context.colorScheme;
    final chats = state?.chats ?? const <ChatEntry>[];
    if (chats.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 34),
        child: Center(
          child: Text(
            state?.chatLogEnabled == false
                ? '最近对话记录已关闭'
                : '手环上的对话会实时出现在这里',
            style: AppTextStyle.subheadline.of(context).copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    return Column(
      children: [
        for (final c in chats)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _ChatCard(
              key: ValueKey<String>('${c.time}-${c.question}'),
              entry: c,
              thinkLabel: _thinkLabelOf(state, c),
            ),
          ),
      ],
    );
  }

  /// 这条对话的思考深度：优先读落盘的思考档位（不随供应商改动漂移），
  /// 旧记录没有该字段时再按模型名或供应商名兜底反查。
  String _thinkLabelOf(AppState? state, ChatEntry c) {
    if (c.think.isNotEmpty) return c.thinkLabel;
    for (final p in state?.providers ?? const <Provider>[]) {
      if ((p.model.isNotEmpty && p.model == c.model) ||
          (p.name.isNotEmpty && p.name == c.model)) {
        return p.thinkLabel;
      }
    }
    return '';
  }

  Future<void> _confirmClearChat(BuildContext context) async {
    final scheme = context.colorScheme;
    final ok = await showFloatingDialog<bool>(
      context: context,
      child: AlertDialog(
        title: '清空最近对话',
        destructive: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
          child: Text(
            '只删手机端这份记录（最多 30 条），手环和上下文不受影响。',
            style: AppTextStyle.subheadline.of(
              context,
            ).copyWith(color: scheme.onSurfaceVariant, height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok == true) await Bridge.call('clearChat');
  }
}

/// 一条对话：问题 + 回答；有思考过程时在回答下方给一个可以展开的抽屉。
///
/// 思考内容用更小的字号、灰字、左侧色条、浅底 —— 跟正文一眼就能分开，
/// 默认收起，不占屏。
class _ChatCard extends StatefulWidget {
  const _ChatCard({
    super.key,
    required this.entry,
    this.thinkLabel = '',
  });

  final ChatEntry entry;

  /// 「思考高/低/最高」，拿不到就 ''，此时不画 chip。
  final String thinkLabel;

  @override
  State<_ChatCard> createState() => _ChatCardState();
}

class _ChatCardState extends State<_ChatCard> {
  bool _open = false;

  Future<void> _copy(String text, String toast) async {
    final v = text.trim();
    if (v.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: v));
    Bridge.showToast(toast);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final c = widget.entry;
    final (chipColor, chipForeground) = uiStylePreset.chipColorsOf(scheme);
    return Card(
      radius: 20,
      shape: cardShapeOf(20),
      padding: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    c.question,
                    style: AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ).copyWith(color: scheme.onSurface),
                  ),
                ),
                if (c.model.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  // B/C 用主色 12% 底的模型 chip，A 保持中性的 surface 底。
                  TonalChip(
                    label: c.model,
                    color: chipColor,
                    foregroundColor: chipForeground,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Text(
              c.answer.isEmpty ? '等待模型回复…' : c.answer,
              style: AppTextStyle.subheadline.of(context).copyWith(
                color: c.answer.isEmpty
                    ? scheme.onSurfaceVariant
                    : scheme.onSurface,
                height: 1.5,
              ),
            ),
            if (c.hasReason) _thinkSection(context, c),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  timeOf(c.time),
                  style: AppTextStyle.caption2.of(context).copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (widget.thinkLabel.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  TonalChip(
                    label: widget.thinkLabel,
                    color: scheme.primaryContainer,
                    foregroundColor: scheme.onPrimaryContainer,
                  ),
                ],
                const Spacer(),
                if (c.answer.trim().isNotEmpty)
                  PressSurface(
                    fill: const Color(0x00000000),
                    shape: AppShape.none,
                    ringStandsOff: true,
                    onPressed: () => _copy(c.answer, '已复制回答'),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        6,
                        4,
                        c.hasReason ? 6 : 0,
                        4,
                      ),
                      child: Text(
                        '复制',
                        style: AppTextStyle.caption1.of(context).copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                if (c.hasReason)
                  PressSurface(
                    fill: const Color(0x00000000),
                    shape: AppShape.none,
                    ringStandsOff: true,
                    onPressed: () => setState(() => _open = !_open),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(6, 4, 0, 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _open ? '收起' : '展开',
                            style: AppTextStyle.caption1.of(context).copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(width: 2),
                          Transform.rotate(
                            angle: _open ? 3.1415926 : 0,
                            child: GlyphIcon(
                              Glyphs.chevronDown,
                              size: 12,
                              color: scheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _thinkSection(BuildContext context, ChatEntry c) {
    final scheme = context.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 10),
        Row(
          children: [
            Container(
              width: 2,
              height: 11,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(1),
              ),
            ),
            const SizedBox(width: 7),
            Text(
              '思考过程',
              style: AppTextStyle.caption1.of(context).copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '${c.reason.trim().length} 字',
              style: AppTextStyle.caption2.of(context).copyWith(
                color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
              ),
            ),
            if (_open) ...[
              const Spacer(),
              PressSurface(
                fill: const Color(0x00000000),
                shape: AppShape.none,
                ringStandsOff: true,
                onPressed: () => _copy(c.reason, '已复制思考过程'),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 2, 0, 2),
                  child: Text(
                    '复制思考',
                    style: AppTextStyle.caption2.of(context).copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          alignment: Alignment.topCenter,
          curve: Curves.easeOut,
          child: !_open
              ? const SizedBox(width: double.infinity)
              : Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 4),
                  padding: const EdgeInsets.fromLTRB(10, 9, 12, 10),
                  decoration: BoxDecoration(
                    color: scheme.onSurface.withValues(alpha: 0.035),
                    borderRadius: const BorderRadius.only(
                      topRight: Radius.circular(10),
                      bottomRight: Radius.circular(10),
                    ),
                    border: Border(
                      left: BorderSide(
                        color: scheme.primary.withValues(alpha: 0.35),
                        width: 2,
                      ),
                    ),
                  ),
                  child: Text(
                    c.reason.trim(),
                    style: AppTextStyle.caption1.of(context).copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.65,
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({this.state});

  final AppState? state;

  void _toggleListen() {
    final on = state?.listening ?? false;
    Bridge.call(on ? 'stopListen' : 'startListen');
  }

  /// Hero 卡的圆角：三套都 28（= prism 的 xxl），比内容卡的 24/26/28 再圆一档。
  static const _heroRadius = 28.0;

  /// 三种 Hero 填充：
  /// - tinted：primaryContainer 55% 的实底（上一轮的样子）；
  /// - gradient：primary 10% → 2% 的 135° 渐变 + 2px 主色 8% 描边；
  /// - ring：glass 是白底 + 1px #E4EEFB + 左上 2% 淡蓝 wash，
  ///   没有写死色板时退回 tinted 底 + 1px 主色 30% 描边。
  ShapeDecoration _heroDecoration(ColorScheme scheme) {
    final shape = AppShape.all(_heroRadius);
    return switch (uiStylePreset.hero) {
      HeroFillStyle.tinted => ShapeDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.55),
        shape: shape,
      ),
      HeroFillStyle.gradient => ShapeDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            scheme.primary.withValues(alpha: 0.10),
            scheme.primary.withValues(alpha: 0.02),
          ],
        ),
        shape: RoundedSuperellipseBorder(
          borderRadius: AppRadius.all(_heroRadius),
          side: BorderSide(
            color: scheme.primary.withValues(alpha: 0.08),
            width: 2,
          ),
        ),
      ),
      HeroFillStyle.ring => _ringHero(scheme),
    };
  }

  /// glass 的 Hero：白底 + 1px 浅蓝描边 + 左上 2% 淡蓝 wash。
  ///
  /// 渐变两端都是不透明色（白，以及 2% 主色混白），读起来是「白」而不是灰蓝；
  /// 只有 2% 的淡蓝倾向，不是扫光。
  ShapeDecoration _ringHero(ColorScheme scheme) {
    final fixed = uiStylePreset.palette;
    final side = BorderSide(
      color: fixed?.heroStroke ?? scheme.primary.withValues(alpha: 0.30),
    );
    final shape = RoundedSuperellipseBorder(
      borderRadius: AppRadius.all(_heroRadius),
      side: side,
    );
    if (fixed == null) {
      return ShapeDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.55),
        shape: shape,
      );
    }
    return ShapeDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color.alphaBlend(
            fixed.heroWash.withValues(alpha: 0.02),
            fixed.cardFill,
          ),
          fixed.cardFill,
        ],
      ),
      shape: shape,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final connected = state?.connected ?? false;
    final listening = state?.listening ?? false;
    final device = state?.device ?? '';
    final miHealth = state?.miHealth ?? true;
    final error = (state?.lastError ?? '').isNotEmpty;
    final title = connected
        ? (listening ? '正在为手环代联网' : '手环已连接 · 未开始监听')
        : (miHealth ? '手环未连接' : '没装小米运动健康');
    final subtitle = connected
        ? (device.isNotEmpty ? device : '小米手环')
        : (miHealth
              ? '在小米运动健康里确认手环已连接，或点下面按钮重试'
              : '先装「小米运动健康」并连上手环，再回到这里');

    // Hero 卡：prism 的 xxl 圆角 + 预设的填充（tinted / 渐变 / 内描边）。
    return Card(
      radius: _heroRadius,
      padding: EdgeInsets.zero,
      child: DecoratedBox(
        decoration: _heroDecoration(scheme),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  StatusDot(
                    on: connected,
                    size: 11,
                    color: error ? scheme.error : null,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: AppTextStyle.title3.of(
                            context,
                            emphasized: true,
                          ).copyWith(color: scheme.onSurface),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          subtitle,
                          style: AppTextStyle.caption1.of(context).copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: _primaryButton(context, listening, _toggleListen),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(height: 44, child: _secondaryButton(context)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 主按钮：实心 primary，44 高。
///
/// B（vivid）按下去换 tonal 底：prism 的 FilledButton 让自己的 style 优先于默认色
/// （common_button.dart 的 _resolve 顺序是 style → themeStyle → defaults），
/// 所以这里只覆写 backgroundColor / foregroundColor 的 pressed 态。
/// 不按 connected 禁用：连接状态靠反射读宿主，读到 false 也不该堵死用户。
Widget _primaryButton(
  BuildContext context,
  bool listening,
  VoidCallback onPressed,
) {
  final scheme = context.colorScheme;
  final label = Text(listening ? '停止监听' : '开始监听');
  if (uiStylePreset.primaryAction == PrimaryActionStyle.solid) {
    return FilledButton(onPressed: onPressed, child: label);
  }
  return FilledButton(
    onPressed: onPressed,
    style: ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.pressed)
            ? scheme.primaryContainer
            : scheme.primary,
      ),
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.pressed)
            ? scheme.onPrimaryContainer
            : scheme.onPrimary,
      ),
    ),
    child: label,
  );
}

/// 次按钮：A 纯文字 / B 主色 12% 底的 tonal / C 玻璃（TonalButtonTheme 的 glass 层）。
Widget _secondaryButton(BuildContext context) {
  final scheme = context.colorScheme;
  const label = '重推配置';
  void onPressed() => Bridge.call('pushConfig');
  return switch (uiStylePreset.secondaryAction) {
    SecondaryActionStyle.text => TextButton(
      onPressed: onPressed,
      child: const Text(label),
    ),
    SecondaryActionStyle.tonal => TonalButtonTheme(
      grouped: true,
      size: TonalButtonSize.bar,
      child: FilledButton(
        onPressed: onPressed,
        style: ButtonStyle(
          backgroundColor: WidgetStatePropertyAll(
            scheme.primary.withValues(alpha: 0.12),
          ),
          foregroundColor: WidgetStatePropertyAll(scheme.primary),
        ),
        child: const Text(label),
      ),
    ),
    SecondaryActionStyle.glass => TonalButtonTheme(
      glass: true,
      size: TonalButtonSize.bar,
      child: FilledButton(onPressed: onPressed, child: const Text(label)),
    ),
  };
}

void _openSettings(BuildContext context) {
  // prism 自带的卡片式转场（含侧滑返回），不再手写 PageRouteBuilder。
  Navigator.of(context).push(
    CardPageRoute<void>(builder: (_) => const SettingsPage()),
  );
}
