import 'package:prism_ui/icons/icons.dart';

/// 本 App 自己画的两个 dock 图标：prism 的 Glyphs 里没有读得懂的对话 / 设置。
///
/// 都用 24 单位画布、描边型（[GlyphRole.line]）。dock 里的 GlyphIcon 传的是
/// fill: 1，body 会被填成一块实心，只有 line 仍然是加粗描边 —— 所以两个 glyph
/// 全部用 line，轮廓才不会糊成一坨。
abstract final class AppGlyphs {
  /// 对话气泡：圆角矩形 + 左下一条尾巴。
  static const chat = Glyph([
    GlyphBox(4, 5, 20, 17, 4, role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(9.5, 17),
      GlyphVertex(8, 21),
      GlyphVertex(13.5, 17),
    ], role: GlyphRole.line),
  ]);

  /// 设置：两条滑杆 + 两个圆角滑块。
  ///
  /// 滑杆在滑块处断开（4→8.5 / 12.5→20、4→13.5 / 17.5→20），
  /// 否则线会横穿滑块、读起来像网格不像滑杆。
  static const settings = Glyph([
    GlyphPolyline([
      GlyphVertex(4, 9),
      GlyphVertex(8.5, 9),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12.5, 9),
      GlyphVertex(20, 9),
    ], role: GlyphRole.line),
    GlyphBox(8.5, 6.5, 12.5, 11.5, 2, role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(4, 16),
      GlyphVertex(13.5, 16),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(17.5, 16),
      GlyphVertex(20, 16),
    ], role: GlyphRole.line),
    GlyphBox(13.5, 13.5, 17.5, 18.5, 2, role: GlyphRole.line),
  ]);
}
