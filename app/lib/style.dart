import 'package:flutter/material.dart';

/// 配色风格：tinted 是带主色倾向的画布，vivid 更饱和，soft 更柔和。
///
/// 本地枚举。
enum ColorStyle { tinted, vivid, soft }

/// 玻璃画质：standard 是普通玻璃，ultra 是更强的液态玻璃。
///
/// 本地枚举。
enum LiquidGlassQuality { standard, ultra }

/// 用种子色生成一套 Material 配色。
///
/// 直接用框架的
/// [ColorScheme.fromSeed]，再按风格调一下种子色的饱和度：
/// vivid 拉满饱和，soft 降到约一半，tinted 原样。
ColorScheme seededColorScheme({
  required Color seedColor,
  required Brightness brightness,
  required ColorStyle style,
}) {
  final seed = switch (style) {
    ColorStyle.vivid => HSLColor.fromColor(seedColor)
        .withSaturation(1.0)
        .toColor(),
    ColorStyle.soft => HSLColor.fromColor(seedColor)
        .withSaturation(
          (HSLColor.fromColor(seedColor).saturation * 0.55).clamp(0.0, 1.0),
        )
        .toColor(),
    ColorStyle.tinted => seedColor,
  };
  return ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
}

/// 框架 [ColorScheme] 里没有成功色；日志状态码 chip 要用，在这里补两个。
extension AppColorScheme on ColorScheme {
  /// 成功状态的容器底色（浅绿）。
  Color get successContainer => const Color(0xFFDDF2E3);

  /// 成功状态容器里的文字色（深绿）。
  Color get onSuccessContainer => const Color(0xFF1E6B34);
}

/// 风格预设：三套设计语言，编译期用 --dart-define=UI_STYLE 选一套。
///
/// 这里只管「风格」——颜色构成、圆角、玻璃、外壳。业务逻辑、文案、SharedPreferences
/// key、MethodChannel 一行不动；三套共用同一批页面，切换只改一个 dart-define。
enum UiStyle { restrained, vivid, glass }

/// 编译期传入的原始字符串，默认 [UiStyle.glass]（= 用户拍板的「白底 + 淡蓝 + dock」）。
const uiStyleDefine = String.fromEnvironment(
  'UI_STYLE',
  defaultValue: 'glass',
);

/// 把 --dart-define 的字符串折成枚举；拼错就退回默认，不崩。
UiStyle uiStyleOf(String raw) => switch (raw.trim().toLowerCase()) {
  'vivid' => UiStyle.vivid,
  'glass' => UiStyle.glass,
  _ => UiStyle.restrained,
};

/// 本次构建实际生效的风格。
final uiStyle = uiStyleOf(uiStyleDefine);

/// 主按钮：实心 primary；pressTonal 时按下换成 tonal 底。
enum PrimaryActionStyle { solid, pressTonal }

/// 次按钮：纯文字 / tonal（有底色的填充按钮）/ 玻璃。
enum SecondaryActionStyle { text, tonal, glass }

/// 分组标题的记号：竖条 / 主色圆点 + 胶囊 / 竖条 + 条目数 chip。
enum SectionMarkStyle { bar, dotPill, barCount }

/// Hero 卡的填充：tinted / 渐变 + 外描边 / tinted + 内描边。
enum HeroFillStyle { tinted, gradient, ring }

/// glass 用的显式白蓝色板。
///
/// [ColorStyle.tinted] 会把种子的色相混进 surface（surface 的 chroma
/// 取种子色度的一部分），#4C8DF6 的 HCT 色相仍偏蓝紫，画布就会带出一层淡紫。
/// 所以 glass 不靠 tinted 算画布：这里把画布 / 卡片 / 描边 / 强调 / 文字 / chip
/// 全部写死成「白 + 淡蓝」，再由 [UiStylePreset.schemeOf] 覆盖到 ColorScheme 上，
/// 避免主题里的 surface 把紫带回来。
@immutable
class UiPalette {
  const UiPalette({
    required this.canvas,
    required this.canvasFadeTop,
    required this.canvasFadeBottom,
    required this.canvasFadeHeight,
    required this.cardFill,
    required this.cardStroke,
    required this.sectionBar,
    required this.sectionTitle,
    required this.chipFill,
    required this.chipInk,
    required this.accent,
    required this.textPrimary,
    required this.textSecondary,
    required this.heroStroke,
    required this.heroWash,
  });

  /// 画布基准色（pageCanvasOf 的返回值）：近白带一点蓝。
  final Color canvas;

  /// 顶部竖向渐变的两端与高度（dp）；渐变的终点就是画布色，不往紫走。
  final Color canvasFadeTop;
  final Color canvasFadeBottom;
  final double canvasFadeHeight;

  /// 卡片：纯白底 + 1px 浅蓝描边。
  final Color cardFill;
  final Color cardStroke;

  /// 分组标题：竖条色 + 标题色。
  final Color sectionBar;
  final Color sectionTitle;

  /// chip（模型 / 思考档 / 分组计数）：底 + 字。
  final Color chipFill;
  final Color chipInk;

  /// 强调色（主按钮实心底、统计数字）。
  final Color accent;

  /// 正文主色 / 次要文字。
  final Color textPrimary;
  final Color textSecondary;

  /// Hero 卡：1px 描边 + 左上角的淡蓝 wash。
  final Color heroStroke;
  final Color heroWash;
}

/// 一套预设的全部可调参数。数值一律写死，不做「感觉一下」。
@immutable
class UiStylePreset {
  const UiStylePreset({
    required this.style,
    required this.seed,
    required this.colorStyle,
    required this.liquidGlass,
    required this.canvasPrimary,
    required this.canvasTopFade,
    required this.cardRadius,
    required this.persistentBar,
    required this.barBuildChip,
    required this.hero,
    required this.primaryAction,
    required this.secondaryAction,
    required this.sectionMark,
    required this.statAccentNumber,
    required this.statCornerDot,
    required this.primaryChip,
    required this.dock,
    this.palette,
  });

  final UiStyle style;

  /// 主题种子色。
  final Color seed;

  /// 配色风格：tinted 是带主色倾向的画布，vivid 更饱和。
  final ColorStyle colorStyle;

  /// 玻璃画质；dock 与标题栏的玻璃效果都吃这个开关。
  final LiquidGlassQuality liquidGlass;

  /// 画布上叠的主色比例（0.06 = 6%）。
  final double canvasPrimary;

  /// 画布顶部竖向渐变的起点强度（0 = 不加渐变），终点始终是 0。
  final double canvasTopFade;

  /// 卡片圆角。
  final double cardRadius;

  /// 标题栏是否常驻主色 8% 的玻璃底（false = 跟画布同色，滚起来才浮出）。
  final bool persistentBar;

  /// 标题右边是否挂构建号 chip。
  final bool barBuildChip;

  final HeroFillStyle hero;
  final PrimaryActionStyle primaryAction;
  final SecondaryActionStyle secondaryAction;
  final SectionMarkStyle sectionMark;

  /// 用量块数字是否用主色。
  final bool statAccentNumber;

  /// 用量块左上角是否点一颗 8% 主色圆点。
  final bool statCornerDot;

  /// 模型 chip 是否用主色 12% 底。
  final bool primaryChip;

  /// 是否挂底部导航 dock（挂上后设置从 dock 进，不再走右上角）。
  final bool dock;

  /// 显式写死的白蓝色板；只有 glass 有，A/B 为 null（沿用主题算出来的颜色）。
  final UiPalette? palette;

  String get name => style.name;

  /// 画布基准色：glass 直接用写死的 #F6FAFF —— 不走 tinted 算出来的 surface，
  /// 紫就不会从主题里漏出来。A/B 仍是 surfaceContainer 再叠 [canvasPrimary] 主色。
  Color canvasOf(ColorScheme scheme) =>
      palette?.canvas ??
      Color.alphaBlend(
        scheme.primary.withValues(alpha: canvasPrimary),
        scheme.surfaceContainer,
      );

  /// 画布顶部渐变，画在内容底下：
  /// - glass：写死的 #EFF6FF → #F6FAFF，竖向，只画到 120dp 高（终点就是画布色）；
  /// - A/B：canvasTopFade > 0 时才有，主色 alpha 递减到 0。
  Widget? canvasFadeOf(ColorScheme scheme) {
    final fixed = palette;
    if (fixed != null) {
      return Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          height: fixed.canvasFadeHeight,
          width: double.infinity,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [fixed.canvasFadeTop, fixed.canvasFadeBottom],
              ),
            ),
          ),
        ),
      );
    }
    return canvasTopFade == 0
        ? null
        : DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  scheme.primary.withValues(alpha: canvasTopFade),
                  scheme.primary.withValues(alpha: 0),
                ],
              ),
            ),
          );
  }

  /// 标题栏玻璃底：常驻预设给「画布 + 8% 主色」，其余跟画布同色（避免两层不一致）。
  ///
  /// 注意不能直接把 8% 透明的颜色丢给标题栏：玻璃底是用 BackdropFilter
  /// 在半透明底上做模糊，透明色会直接透出底下的内容，颜色会偏淡。
  /// 所以这里先把 8% 预混进不透明底色，再在渲染时按玻璃强度降一点不透明度。
  Color barOf(ColorScheme scheme) {
    final canvas = canvasOf(scheme);
    return persistentBar
        ? Color.alphaBlend(scheme.primary.withValues(alpha: 0.08), canvas)
        : canvas;
  }

  /// 卡片描边：glass 的白卡靠 1px 浅蓝边从画布上分出来；A/B 不描边。
  BorderSide? get cardSide =>
      palette == null ? null : BorderSide(color: palette!.cardStroke);

  /// 分组标题的（竖条色, 标题色）：glass 是 #9CC2F5 竖条 + #1E3A5F 标题。
  (Color, Color) sectionColorsOf(ColorScheme scheme) => (
    palette?.sectionBar ?? scheme.primary,
    palette?.sectionTitle ?? scheme.onSurfaceVariant,
  );

  /// chip（模型 / 思考档 / 分组计数）的（底色, 字色）。
  (Color, Color) chipColorsOf(ColorScheme scheme) {
    final fixed = palette;
    if (fixed != null) return (fixed.chipFill, fixed.chipInk);
    return primaryChip
        ? (scheme.primary.withValues(alpha: 0.12), scheme.primary)
        : (scheme.surfaceContainerHighest, scheme.onSurfaceVariant);
  }

  /// 把写死的白蓝色板覆盖到种子配色上（只覆盖亮色主题）。
  ///
  /// [ColorStyle.tinted] 的 surface 是「种子色相 + 低色度」算出来的：#4C8DF6 的
  /// HCT 色相仍偏蓝紫，画布会带一层淡紫。这里把 surface / 文字 / 强调 / chip
  /// 这些角色整组换成 glass 的显式颜色，页面里所有 scheme.xxx 的用法
  /// （正文、次要文字、主按钮、开关、统计数字）就一起落回「白 + 淡蓝」。
  ColorScheme schemeOf(ColorScheme seeded) {
    final fixed = palette;
    if (fixed == null || seeded.brightness != Brightness.light) return seeded;
    return seeded.copyWith(
      primary: fixed.accent,
      onPrimary: fixed.cardFill,
      primaryContainer: fixed.chipFill,
      onPrimaryContainer: fixed.chipInk,
      surfaceTint: fixed.accent,
      surface: fixed.cardFill,
      surfaceBright: fixed.cardFill,
      surfaceContainerLowest: fixed.cardFill,
      surfaceContainerLow: fixed.cardFill,
      surfaceContainer: fixed.canvas,
      surfaceContainerHigh: fixed.canvas,
      surfaceContainerHighest: fixed.chipFill,
      surfaceDim: fixed.canvas,
      onSurface: fixed.textPrimary,
      onSurfaceVariant: fixed.textSecondary,
      outlineVariant: fixed.cardStroke,
    );
  }

  /// A restrained：上一轮的调子，只把细节收紧（竖条 4px、卡片 24）。
  static const restrained = UiStylePreset(
    style: UiStyle.restrained,
    seed: Color(0xFF3B6FF6),
    colorStyle: ColorStyle.tinted,
    liquidGlass: LiquidGlassQuality.standard,
    canvasPrimary: 0.06,
    canvasTopFade: 0,
    cardRadius: 24,
    persistentBar: false,
    barBuildChip: false,
    hero: HeroFillStyle.tinted,
    primaryAction: PrimaryActionStyle.solid,
    secondaryAction: SecondaryActionStyle.text,
    sectionMark: SectionMarkStyle.bar,
    statAccentNumber: false,
    statCornerDot: false,
    primaryChip: false,
    dock: false,
  );

  /// B vivid：饱和配色 + 渐变画布 + 渐变 Hero，色彩构成最重的一套。
  static const vivid = UiStylePreset(
    style: UiStyle.vivid,
    seed: Color(0xFF2F5BFF),
    colorStyle: ColorStyle.vivid,
    liquidGlass: LiquidGlassQuality.standard,
    canvasPrimary: 0.08,
    canvasTopFade: 0.12,
    cardRadius: 26,
    persistentBar: true,
    barBuildChip: false,
    hero: HeroFillStyle.gradient,
    primaryAction: PrimaryActionStyle.pressTonal,
    secondaryAction: SecondaryActionStyle.tonal,
    sectionMark: SectionMarkStyle.dotPill,
    statAccentNumber: true,
    statCornerDot: false,
    primaryChip: true,
    dock: false,
  );

  /// glass 的显式色板：全部写死，不从 tinted 的 surface 里推。
  static const _glassPalette = UiPalette(
    canvas: Color(0xFFF6FAFF),
    canvasFadeTop: Color(0xFFEFF6FF),
    canvasFadeBottom: Color(0xFFF6FAFF),
    canvasFadeHeight: 120,
    cardFill: Color(0xFFFFFFFF),
    cardStroke: Color(0xFFE4EEFB),
    sectionBar: Color(0xFF9CC2F5),
    sectionTitle: Color(0xFF1E3A5F),
    chipFill: Color(0xFFEAF2FF),
    chipInk: Color(0xFF3C74C9),
    accent: Color(0xFF4C8DF6),
    textPrimary: Color(0xFF1E3A5F),
    textSecondary: Color(0xFF6B7C93),
    heroStroke: Color(0xFFE4EEFB),
    heroWash: Color(0xFF4C8DF6),
  );

  /// C glass：白底 + 淡蓝 + 常驻玻璃 + 底部 dock。
  ///
  /// 颜色一律来自 [_glassPalette]（tinted 只负责给非玻璃的组件一个蓝调起点）；
  /// 层级靠 1px 描边和 chip 分层，不叠渐变扫光。
  static const glass = UiStylePreset(
    style: UiStyle.glass,
    seed: Color(0xFF4C8DF6),
    colorStyle: ColorStyle.tinted,
    liquidGlass: LiquidGlassQuality.ultra,
    // 画布由 palette 写死，这两个叠色参数在 glass 上不参与计算。
    canvasPrimary: 0,
    canvasTopFade: 0,
    cardRadius: 28,
    persistentBar: true,
    barBuildChip: true,
    hero: HeroFillStyle.ring,
    primaryAction: PrimaryActionStyle.solid,
    secondaryAction: SecondaryActionStyle.glass,
    sectionMark: SectionMarkStyle.barCount,
    statAccentNumber: true,
    statCornerDot: true,
    primaryChip: true,
    dock: true,
    palette: _glassPalette,
  );
}

/// 当前生效的预设。全 App 只读这一个，省得每层都传参。
final uiStylePreset = switch (uiStyle) {
  UiStyle.restrained => UiStylePreset.restrained,
  UiStyle.vivid => UiStylePreset.vivid,
  UiStyle.glass => UiStylePreset.glass,
};
