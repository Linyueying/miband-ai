import 'package:flutter/material.dart' as m;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'shell.dart';

/// 两个主页面共用 Material 配色，滚动区域止于悬浮导航上方。
class MainTabBody extends StatelessWidget {
  const MainTabBody({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final bottom =
        DockSlot.maybeOf(context)?.inset ??
        MediaQuery.paddingOf(context).bottom;
    return AppBarClearance(
      child: m.Theme(
        data: m.ThemeData(
          colorScheme: m.ColorScheme.fromSeed(seedColor: scheme.primary)
              .copyWith(
                onSurface: scheme.onSurface,
                onSurfaceVariant: scheme.onSurfaceVariant,
              ),
          listTileTheme: const m.ListTileThemeData(
            visualDensity: m.VisualDensity(vertical: -1),
            contentPadding: EdgeInsets.symmetric(horizontal: 20),
            minLeadingWidth: 32,
          ),
        ),
        child: Padding(
          padding: EdgeInsets.only(bottom: bottom + 8),
          child: m.Material(type: m.MaterialType.transparency, child: child),
        ),
      ),
    );
  }
}
