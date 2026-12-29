import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'bridge.dart';
import 'shell.dart';
import 'style.dart';

/// 页面画布：prism 的 page 层（surfaceContainer）再叠预设的主色比例。
///
/// prism 的「colored canvas」在 ColorStyle.tinted 下本来就有；再叠这一层是
/// 为了让 ColorStyle.soft 的主题（例如评审截图用的那套）也带主色倾向，
/// 不至于退回灰白。标题栏的玻璃底用同一个颜色，避免两层不一致。
/// 比例随预设走：restrained 6%、vivid 8%（再叠顶部渐变）；
/// glass 不走比例，直接返回 palette 里写死的 #F6FAFF。
Color pageCanvasOf(ColorScheme scheme) => uiStylePreset.canvasOf(scheme);

// Prism 的 AppBar 自带系统栏标注，须与整页的标注一致。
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

double dockClearanceOf(BuildContext context, {double spacing = 24}) =>
    (DockSlot.maybeOf(context)?.inset ?? MediaQuery.paddingOf(context).bottom) +
    spacing;

/// 卡片形状：glass 给 1px 浅蓝描边（白卡靠它从画布上分出来），A/B 不描边。
OutlinedBorder cardShapeOf(double radius) {
  final side = uiStylePreset.cardSide;
  final shape = AppShape.all(radius);
  return side == null ? shape : shape.copyWith(side: side);
}

/// 页面骨架：prism 的浮起标题栏 + 可滚动内容。
class PrismPage extends StatefulWidget {
  const PrismPage({
    super.key,
    required this.title,
    required this.body,
    this.actions = const [],
    this.leading,
    this.titleBadge,
  });

  final String title;
  final Widget body;
  final List<Widget> actions;
  final Widget? leading;

  /// 标题旁的构建号；只有 glass 预设会把它画成 TonalChip。
  final String? titleBadge;

  @override
  State<PrismPage> createState() => _PrismPageState();
}

class _PrismPageState extends State<PrismPage> {
  /// 内容滚了多远，直接喂给 [ScaffoldBar] 的 listenable：
  /// 标题栏只重建自己，不重建页面。
  final _offset = ValueNotifier<double>(0);
  final _loading = ValueNotifier<bool>(false);

  /// 滚过这么远，大标题正好收成内联小标题。
  static const _collapseAt = 40.0;

  @override
  void dispose() {
    _offset.dispose();
    _loading.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification n) {
    _offset.value = n.metrics.pixels < 0 ? 0 : n.metrics.pixels;
    return false;
  }

  /// 大标题（pageTitle 24/w700）按滚动位移插值到内联小标题（headline 17/w600）。
  /// 收起态底下那层玻璃是 prism 的 FloatingHeader（ScaffoldBar 自带），这里不画。
  Widget _titleOf(BuildContext context) {
    final t = (_offset.value / _collapseAt).clamp(0.0, 1.0);
    final style = TextStyle.lerp(
      AppTextStyle.pageTitle.of(context, emphasized: true),
      AppTextStyle.headline.of(context, emphasized: true),
      t,
    );
    final title = Text(
      widget.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    final badge = widget.titleBadge;
    if (!uiStylePreset.barBuildChip || badge == null || badge.isEmpty) {
      return title;
    }
    final scheme = context.colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: title),
        const SizedBox(width: 8),
        TonalChip(
          label: badge,
          color: scheme.primary.withValues(alpha: 0.12),
          foregroundColor: scheme.primary,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    final preset = uiStylePreset;
    final canvas = pageCanvasOf(context.colorScheme);
    // dock 自己画在 scaffold 的 foot 槽里；内容底部的让位由页面自己的
    // ListView padding 负责（[dockClearanceOf]），这里不再套一层 Padding ——
    // 套两层会白空一整个 dock 高度。
    final dock = DockSlot.maybeOf(context);
    Widget body = NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: widget.body,
    );
    // 画布顶部那层渐变（B 的主色 12% → 0 / glass 的 #EFF6FF → #F6FAFF），
    // 画在滚动内容底下。
    final fade = preset.canvasFadeOf(context.colorScheme);
    if (fade != null) {
      body = Stack(fit: StackFit.expand, children: [fade, body]);
    }
    return PrismScaffold(
      backgroundColor: canvas,
      foot: dock?.foot,
      footInset: dock?.inset ?? 0,
      bar: ScaffoldBar(
        isCompact: false,
        listenable: _offset,
        loading: _loading,
        // 常驻玻璃底（B/C）用主色 8%；A 跟画布同色，滚起来才浮出。
        backgroundColor: preset.barOf(context.colorScheme),
        builder: (context) => AppBar(
          systemOverlayStyle: systemBars,
          leading: widget.leading ??
              (canPop
                  ? IconButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const GlyphIcon(Glyphs.chevronBack),
                    )
                  : null),
          title: _titleOf(context),
          actions: widget.actions,
        ),
      ),
      body: body,
    );
  }
}

/// 分组标题：记号 + footnote/w600/字距 0.4。右侧可以挂一个动作（首页「清空」）。
///
/// 记号随预设换：A 竖条、B 主色圆点 + 主色 10% 胶囊底、C 竖条 + 条目数 chip。
class SectionTitle extends StatelessWidget {
  const SectionTitle({super.key, required this.title, this.action, this.count});

  final String title;
  final Widget? action;

  /// 这一组有几条；只有 C（glass）会画成标题右侧的 chip。
  final int? count;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final mark = uiStylePreset.sectionMark;
    // 记号色 / 标题色：glass 是写死的 #9CC2F5 + #1E3A5F，A/B 沿用主题。
    final (barColor, titleColor) = uiStylePreset.sectionColorsOf(scheme);
    final (chipFill, chipInk) = uiStylePreset.chipColorsOf(scheme);
    final label = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyle.footnote.of(context).copyWith(
        color: titleColor,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.4,
      ),
    );

    final Widget bar = switch (mark) {
      SectionMarkStyle.bar || SectionMarkStyle.barCount => Container(
        width: 4,
        height: 14,
        decoration: ShapeDecoration(
          color: barColor,
          shape: AppShape.all(3),
        ),
      ),
      SectionMarkStyle.dotPill => Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: scheme.primary,
        ),
      ),
    };
    final titleWidget = switch (mark) {
      SectionMarkStyle.dotPill => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: ShapeDecoration(
          color: scheme.primary.withValues(alpha: 0.10),
          shape: AppShape.full,
        ),
        child: label,
      ),
      _ => label,
    };

    return Row(
      children: [
        bar,
        const SizedBox(width: 8),
        Expanded(
          child: Align(alignment: Alignment.centerLeft, child: titleWidget),
        ),
        if (mark == SectionMarkStyle.barCount && count != null) ...[
          const SizedBox(width: 6),
          TonalChip(
            label: '$count',
            color: chipFill,
            foregroundColor: chipInk,
          ),
        ],
        ?action,
      ],
    );
  }
}

/// 分组卡片：小标题 + 一组行。
class Section extends StatelessWidget {
  const Section({
    super.key,
    this.title,
    this.footer,
    required this.children,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
  });

  final String? title;
  final String? footer;
  final List<Widget> children;
  final EdgeInsets padding;

  /// 卡片圆角：跟预设走（A 24 / B 26 / C 28），曲率交给 prism 的 squircle。
  static double get radius => uiStylePreset.cardRadius;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      rows.add(children[i]);
      if (i != children.length - 1) {
        rows.add(
          Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Container(height: 0.6, color: scheme.outlineVariant),
          ),
        );
      }
    }
    return Padding(
      padding: padding.copyWith(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
              child: SectionTitle(title: title!, count: children.length),
            ),
          Card(
            radius: radius,
            shape: cardShapeOf(radius),
            padding: EdgeInsets.zero,
            child: ClipRSuperellipse(
              borderRadius: AppRadius.all(radius),
              child: Column(children: rows),
            ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
              child: Text(
                footer!,
                style: AppTextStyle.caption2.of(context).copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 一行：标题（可带副标题）+ 右侧值，可点击。
class ValueRow extends StatelessWidget {
  const ValueRow({
    super.key,
    required this.label,
    this.value,
    this.subtitle,
    this.onTap,
    this.valueColor,
    this.labelColor,
    this.showChevron = true,
    this.leading,
    this.trailing,
  });

  final String label;
  final String? value;
  final String? subtitle;
  final VoidCallback? onTap;
  final Color? valueColor;

  /// 标题的颜色，给「删除」这种破坏性行动用。
  final Color? labelColor;

  /// 值后面那个 chevronForward。删除这类动作不是「跳转」，关掉。
  final bool showChevron;
  final Widget? leading;

  /// 整块替掉右侧的值，例如首页「本次请求」那颗数值胶囊。
  final Widget? trailing;

  /// 行高统一 56：prism 的 listRowMinHeight。
  static const minHeight = 56.0;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final row = ListRow(
      minHeight: minHeight,
      leading: leading,
      title: Text(
        label,
        style: AppTextStyle.body.of(context).copyWith(
          color: labelColor ?? scheme.onSurfaceVariant,
        ),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption1.of(context).copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
      trailing: trailing ?? (value == null ? null : _valueOf(context, scheme)),
      padding: const EdgeInsets.symmetric(horizontal: 16),
    );
    if (onTap == null) return row;
    // 按压反馈交给 prism 的 PressSurface，不再自己写 GestureDetector。
    return PressSurface(
      fill: const Color(0x00000000),
      shape: AppShape.none,
      ringStandsOff: true,
      onPressed: onTap,
      child: row,
    );
  }

  /// 值：body/w500；能跳转的行用强调色并挂一个 chevronForward。
  Widget _valueOf(BuildContext context, ColorScheme scheme) {
    final colorScheme = scheme;
    final color =
        valueColor ??
        (onTap == null ? colorScheme.onSurface : colorScheme.primary);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            value!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.body.of(context).copyWith(
              color: color,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        if (onTap != null && showChevron) ...[
          const SizedBox(width: 4),
          GlyphIcon(
            Glyphs.chevronForward,
            size: 13,
            color: colorScheme.onSurfaceVariant,
          ),
        ],
      ],
    );
  }
}

/// 一个纯文字行，居中，用于「+ 添加」这类动作。
///
/// [small] 用 caption1：设置里「清空最近对话」这种附属动作不该跟行一样重。
class ActionRow extends StatelessWidget {
  const ActionRow({
    super.key,
    required this.label,
    required this.onTap,
    this.destructive = false,
    this.small = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool destructive;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return PressSurface(
      fill: const Color(0x00000000),
      shape: AppShape.none,
      ringStandsOff: true,
      onPressed: onTap,
      child: SizedBox(
        height: small ? 44 : 56,
        child: Center(
          child: Text(
            label,
            style: (small ? AppTextStyle.caption1 : AppTextStyle.body)
                .of(context)
                .copyWith(
                  color: destructive ? scheme.error : scheme.primary,
                  fontWeight: FontWeight.w500,
                ),
          ),
        ),
      ),
    );
  }
}

/// 在线绿，prism 的成功色。
const onlineGreen = Color(0xFF2BA471);

/// 状态圆点：在线绿 / 离线 onSurfaceVariant / 出错 error。
class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.on, this.size = 10, this.color});

  final bool on;
  final double size;

  /// 给了就用它，例如出错时传 scheme.error。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color ?? (on ? onlineGreen : scheme.onSurfaceVariant),
      ),
    );
  }
}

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

/// 全局提示气泡：叠在所有页面（包括对话框）之上，2.6 秒后自己消失。
///
/// 之前 `Bridge.toast` 只是个没人监听的 ValueNotifier —— 后端所有 toast
/// （测试连通性结果、已推送配置、已导出…）都被静默丢掉，看起来就是「点了没反应」。
class ToastHost extends StatefulWidget {
  const ToastHost({super.key, required this.child});

  final Widget child;

  @override
  State<ToastHost> createState() => _ToastHostState();
}

class _ToastHostState extends State<ToastHost> {
  ToastMsg? _msg;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    Bridge.toast.addListener(_onToast);
  }

  @override
  void dispose() {
    Bridge.toast.removeListener(_onToast);
    _timer?.cancel();
    super.dispose();
  }

  void _onToast() {
    final m = Bridge.toast.value;
    if (m == null) return;
    _timer?.cancel();
    setState(() => _msg = m);
    _timer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _msg = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final msg = _msg;
    return Stack(
      children: [
        widget.child,
        Positioned(
          left: 24,
          right: 24,
          bottom: 30 + MediaQuery.viewInsetsOf(context).bottom,
          child: IgnorePointer(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              child: msg == null
                  ? const SizedBox.shrink()
                  : Center(
                      key: ValueKey<int>(msg.seq),
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 420),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: scheme.outlineVariant),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x1A000000),
                              blurRadius: 18,
                              offset: Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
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
                            Flexible(
                              child: Text(
                                msg.text,
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyle.subheadline.of(context)
                                    .copyWith(
                                      color: scheme.onSurface,
                                      height: 1.4,
                                    ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }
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
  final scheme = context.colorScheme;
  final ok = await showFloatingDialog<bool>(
    context: context,
    child: AlertDialog(
      title: title,
      destructive: true,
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
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
        child: Text(
          message,
          style: AppTextStyle.subheadline
              .of(context)
              .copyWith(color: scheme.onSurfaceVariant, height: 1.5),
        ),
      ),
    ),
  );
  if (ok == true) await Bridge.call(method);
}
