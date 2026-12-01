import 'dart:async';

import 'package:flutter/material.dart';

import 'bridge.dart';
import 'shell.dart';
import 'style.dart';

/// 顺手取当前主题的配色。
/// 现在改成本地扩展，用法不变。
extension AppBuildContext on BuildContext {
  ColorScheme get colorScheme => Theme.of(context).colorScheme;
}

/// 文字的字号与字重：按 iOS 风格的字阶本地定义（数值是近似值）。
class AppTextStyle {
  const AppTextStyle._(this.size, this.weight);

  final double size;
  final FontWeight weight;

  /// 大标题 24/w700。
  static const pageTitle = AppTextStyle._(24, FontWeight.w700);

  /// 内联小标题 17/w600。
  static const headline = AppTextStyle._(17, FontWeight.w600);

  /// 数值块的数字。
  static const title2 = AppTextStyle._(22, FontWeight.w600);

  /// Hero 卡标题。
  static const title3 = AppTextStyle._(20, FontWeight.w600);

  /// 正文。
  static const body = AppTextStyle._(17, FontWeight.w400);

  /// 次级正文。
  static const subheadline = AppTextStyle._(15, FontWeight.w400);

  /// 脚注。
  static const footnote = AppTextStyle._(13, FontWeight.w400);

  /// 小字。
  static const caption1 = AppTextStyle._(12, FontWeight.w400);

  /// 更小的字。
  static const caption2 = AppTextStyle._(11, FontWeight.w400);

  /// 取当前主题下的文字样式；emphasized 时加粗到 w600。
  TextStyle of(BuildContext context, {bool emphasized = false}) {
    final scheme = Theme.of(context).colorScheme;
    return TextStyle(
      fontSize: size,
      fontWeight: emphasized ? FontWeight.w600 : weight,
      color: scheme.onSurface,
    );
  }
}

/// 形状。用框架的形状本地定义。
abstract final class AppShape {
  /// 全圆角。
  static OutlinedBorder all(double radius) =>
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));

  /// 胶囊形。
  static const OutlinedBorder full = StadiumBorder();

  /// 直角。
  static const OutlinedBorder none = RoundedRectangleBorder();
}

/// 圆角。直接用框架的圆角。
abstract final class AppRadius {
  static BorderRadius all(double radius) => BorderRadius.circular(radius);
}

/// 小胶囊 chip（模型名、思考档、分组计数、状态码）。
///
/// 本地实现：底色 + 胶囊形 + 小字。
class TonalChip extends StatelessWidget {
  const TonalChip({
    super.key,
    required this.label,
    required this.color,
    required this.foregroundColor,
  });

  final String label;
  final Color color;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: ShapeDecoration(color: color, shape: const StadiumBorder()),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.caption1.of(context).copyWith(
          color: foregroundColor,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// 一行：标题（可带副标题）+ 右侧值。
///
/// 本地实现。
class ListRow extends StatelessWidget {
  const ListRow({
    super.key,
    this.minHeight = 56,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
  });

  final double minHeight;
  final Widget? leading;
  final Widget title;
  final Widget? subtitle;
  final Widget? trailing;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(minHeight: minHeight),
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          ?leading,
          if (leading != null) const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                title,
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  subtitle!,
                ],
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// 可按压的行：透明底 + 涟漪反馈。
///
/// 用 Material + InkWell 实现。
/// [ringStandsOff] 是原来的参数，框架实现里不需要，留着只是为了让调用处不用改。
class PressSurface extends StatelessWidget {
  const PressSurface({
    super.key,
    required this.fill,
    required this.shape,
    this.ringStandsOff = true,
    required this.onPressed,
    required this.child,
  });

  final Color fill;
  final OutlinedBorder shape;
  final bool ringStandsOff;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: fill,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        customBorder: shape,
        onTap: onPressed,
        child: child,
      ),
    );
  }
}

/// 顶部标题栏的占位。标题栏现在是固定布局的一部分（见 AppPage），
/// 内容不再需要额外让位；保留这个壳，调用处不用改。
class AppBarClearance extends StatelessWidget {
  const AppBarClearance({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// 页面画布：主题的 surfaceContainer 再叠预设的主色比例。
///
/// 再叠这一层是为了让 soft 风格的主题（例如评审截图用的那套）也带主色倾向，
/// 不至于退回灰白。标题栏的玻璃底用同一个颜色，避免两层不一致。
/// 比例随预设走：restrained 6%、vivid 8%（再叠顶部渐变）；
/// glass 不走比例，直接返回 palette 里写死的 #F6FAFF。
Color pageCanvasOf(ColorScheme scheme) => uiStylePreset.canvasOf(scheme);

/// 滚动内容底部给 dock 让出的留白：dock 高度 + 底边距（[NavigationDock.insetOf]）
/// 再加 24 的呼吸。任务要求「至少 insetOf + 12」，这里取 +24，滚到底时最后一行
/// 离 dock 还留着 24dp，不会被压住。
double dockClearanceOf(BuildContext context) =>
    NavigationDock.insetOf(context) + 24;

/// 卡片形状：glass 给 1px 浅蓝描边（白卡靠它从画布上分出来），A/B 不描边。
OutlinedBorder cardShapeOf(double radius) {
  final side = uiStylePreset.cardSide;
  final shape = AppShape.all(radius);
  return side == null ? shape : shape.copyWith(side: side);
}

/// 页面骨架：浮起标题栏 + 可滚动内容。
class AppPage extends StatefulWidget {
  const AppPage({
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
  State<AppPage> createState() => _AppPageState();
}

class _AppPageState extends State<AppPage> {
  /// 内容滚了多远，直接喂给标题栏的 ValueListenableBuilder：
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
  /// 收起态底下那层玻璃由标题栏的半透明底色近似，这里不画。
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
    return Scaffold(
      backgroundColor: canvas,
      body: Stack(
        children: [
          Column(
            children: [
              _header(context, canPop),
              Expanded(child: body),
            ],
          ),
          // dock 浮在内容底部；内容底部的让位由页面自己的
          // ListView padding 负责（[dockClearanceOf]）。
          if (dock != null)
            Positioned(
              left: 20,
              right: 20,
              bottom:
                  NavigationDock.bottomMargin +
                  MediaQuery.viewPaddingOf(context).bottom,
              child: dock.foot,
            ),
        ],
      ),
    );
  }

  /// 顶部标题栏：固定在顶部，大标题随滚动收成内联小标题。
  ///
  /// 原来是浮起式标题栏实现；
  /// 现在用框架的 Scaffold + AppBar 实现：标题栏固定在内容上方（不悬浮），
  /// 底色由预设给；glass 预设（liquidGlass ultra）把底色降一点不透明度，
  /// 透出一点画布，近似原来的玻璃感。内容不会滑到标题栏底下去，
  /// 所以这里不做 BackdropFilter（浮在内容上的 dock 那边还有真的模糊）。
  /// [_loading] 预留了加载指示（现在还没有地方把它置 true，能力先留着）。
  Widget _header(BuildContext context, bool canPop) {
    final preset = uiStylePreset;
    final glass = preset.liquidGlass == LiquidGlassQuality.ultra;
    final barColor = preset.barOf(context.colorScheme);
    // 玻璃底降一点不透明度，透出一点画布；非玻璃预设保持不透明。
    final background = glass
        ? barColor.withValues(alpha: 0.82)
        : barColor;
    return Container(
      color: background,
      child: SafeArea(
        top: true,
        bottom: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ValueListenableBuilder<double>(
              valueListenable: _offset,
              builder: (context, _, _) => AppBar(
                backgroundColor: Colors.transparent,
                elevation: 0,
                scrolledUnderElevation: 0,
                leading:
                    widget.leading ??
                    (canPop
                        ? IconButton(
                            onPressed: () =>
                                Navigator.of(context).maybePop(),
                            icon: const Icon(Icons.chevron_left),
                          )
                        : null),
                title: _titleOf(context),
                actions: widget.actions,
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: _loading,
              builder: (context, loading, _) => loading
                  ? const LinearProgressIndicator(minHeight: 2)
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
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

  /// 卡片圆角：跟预设走（A 24 / B 26 / C 28），曲率用框架的圆角。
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
            margin: EdgeInsets.zero,
            elevation: 0,
            color: uiStylePreset.palette?.cardFill,
            shape: cardShapeOf(radius),
            clipBehavior: Clip.antiAlias,
            child: ClipRRect(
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

  /// 行高统一 56。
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
    // 按压反馈交给 PressSurface（Material + InkWell），不再自己写 GestureDetector。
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
          Icon(
            Icons.chevron_right,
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

/// 在线绿。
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
