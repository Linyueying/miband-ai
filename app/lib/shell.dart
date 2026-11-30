import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'glyphs.dart';
import 'home_page.dart';
import 'settings_page.dart';
import 'style.dart';

/// dock 槽：PrismPage 从这里拿到贴在底部的导航，以及它占多高。
///
/// 这样首页/设置页不用知道自己是不是被 dock 包着——页面还是那两份，外壳换了一层。
class DockSlot extends InheritedWidget {
  const DockSlot({
    super.key,
    required this.foot,
    required this.inset,
    required super.child,
  });

  final Widget foot;

  /// dock 高度 + 底边距，内容要给它让出来。
  final double inset;

  static DockSlot? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DockSlot>();

  @override
  bool updateShouldNotify(DockSlot oldWidget) =>
      inset != oldWidget.inset || foot != oldWidget.foot;
}

/// 外壳：glass 预设是「对话 / 设置」两个目的地 + 玻璃 dock；
/// 其余预设直接就是首页（设置仍走右上角那张卡片式转场）。
class AppShell extends StatefulWidget {
  const AppShell({super.key, this.initialIndex = 0});

  /// 评审截图用：直接落在设置页。
  final int initialIndex;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late int _index = widget.initialIndex;

  @override
  Widget build(BuildContext context) {
    // 没有 dock 的预设就是「首页 + 右上角设置卡」，保持原样。
    if (!uiStylePreset.dock) {
      return _index == 1 ? const SettingsPage() : const HomePage();
    }
    return DockSlot(
      foot: NavigationDock(
        // prism 的 glyph 集里没有对话气泡和调节滑杆，自己画（lib/glyphs.dart）。
        destinations: const [
          NavigationDockDestination(glyph: AppGlyphs.chat, label: '对话'),
          NavigationDockDestination(glyph: AppGlyphs.settings, label: '设置'),
        ],
        selectedIndex: _index,
        onSelected: (i) => setState(() => _index = i),
      ),
      inset: NavigationDock.insetOf(context),
      // 两个页面**同时挂着**，切页只换显示的那一个（IndexedStack 只画 index 那个，
      // 另一个留在 Element 树里不 paint）。这样切页不会销毁/重建整棵子树：
      // 玻璃 dock 与标题栏的 Element、页面里的滚动位置和 State 都原地留着，
      // 也就没有「玻璃 pane 重新取背景 → 闪一下白」那一帧。
      // 别换成 AnimatedSwitcher / 条件挂载：新旧两棵子树交替或重建，闪就回来了。
      child: IndexedStack(
        index: _index,
        children: const [HomePage(), SettingsPage()],
      ),
    );
  }
}
