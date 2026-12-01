import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'home_page.dart';
import 'settings_page.dart';
import 'style.dart';

/// dock 槽：页面从这里拿到贴在底部的导航，以及它占多高。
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

/// 底部导航 dock：悬浮胶囊 + BackdropFilter 玻璃模糊 + 两个目的地。
class NavigationDock extends StatelessWidget {
  const NavigationDock({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<NavigationDockDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// dock 本体高度。
  static const double height = 60;

  /// dock 与屏幕底边的距离（不含安全区）。
  static const double bottomMargin = 12;

  /// dock 高度 + 底边距 + 安全区底边，内容要给它让出来。
  static double insetOf(BuildContext context) =>
      height + bottomMargin + MediaQuery.viewPaddingOf(context).bottom;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          height: height,
          decoration: BoxDecoration(
            color: scheme.surface.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(height / 2),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Row(
            children: [
              for (var i = 0; i < destinations.length; i++)
                Expanded(
                  child: InkWell(
                    onTap: () => onSelected(i),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          destinations[i].icon,
                          size: 22,
                          color: i == selectedIndex
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          destinations[i].label,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: i == selectedIndex
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// dock 的一个目的地：图标 + 文字。
class NavigationDockDestination {
  const NavigationDockDestination({
    required this.icon,
    required this.label,
  });

  final IconData icon;
  final String label;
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
        // 对话气泡和调节滑杆用框架的 Icons。
        destinations: const [
          NavigationDockDestination(
            icon: Icons.chat_bubble_outline,
            label: '对话',
          ),
          NavigationDockDestination(icon: Icons.tune, label: '设置'),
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
