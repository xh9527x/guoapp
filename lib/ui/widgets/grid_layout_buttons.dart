import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../grid_layout.dart';
import '../../local_store.dart';
import '../app_scope.dart';
import 'bar_button.dart';
import 'choice_panel.dart';

/// 顶栏中间的列数切换按钮。
/// 手机：点一下 1 → 2 → 3 列循环。
/// 桌面：点开菜单选 自动 + 1-8 列（自动 = 按宽自适应，默认）。
class GridColumnsButton extends StatelessWidget {
  const GridColumnsButton({
    super.key,
    required this.store,
    required this.sourceId,
    this.appearance = BarAppearance.standard,
  });

  final LocalStore store;
  final String sourceId;
  final BarAppearance appearance;

  @override
  Widget build(BuildContext context) {
    final desktop = AppScope.formFactorOf(context) == FormFactor.window;
    final layout = store.gridLayoutFor(sourceId);
    final tooltip = desktop
        ? (layout.desktopColumns > 0
              ? tr('列数：{0} 列', [layout.desktopColumns])
              : tr('列数：自动'))
        : tr('列数：{0} 列', [layout.columns]);
    return Builder(
      builder: (anchor) => BarButton(
        appearance: appearance,
        icon: Icons.grid_view_rounded,
        tooltip: tooltip,
        onPressed: () {
          if (desktop) {
            _pickColumns(anchor);
          } else {
            final current = store.gridLayoutFor(sourceId);
            store.setGridLayout(
              sourceId,
              current.copyWith(columns: current.columns % 3 + 1),
            );
          }
        },
      ),
    );
  }

  Future<void> _pickColumns(BuildContext anchor) async {
    final current = store.gridLayoutFor(sourceId);
    final value = await showChoicePanel<int>(
      context: anchor,
      title: tr('列数'),
      options: [
        ChoiceOption(0, tr('自动')),
        for (var i = 1; i <= 8; i++) ChoiceOption(i, tr('{0} 列', [i])),
      ],
      selected: current.desktopColumns,
      grid: const ChoiceGrid(
        phone: 3,
        wide: 3,
        television: 3,
        wideWidth: 320,
        televisionWidth: 320,
      ),
    );
    if (value == null || value == current.desktopColumns) return;
    await store.setGridLayout(
      sourceId,
      current.copyWith(desktopColumns: value),
    );
  }
}

/// 顶栏中间的封面比例按钮：点开菜单选 5 档。
class CoverRatioButton extends StatelessWidget {
  const CoverRatioButton({
    super.key,
    required this.store,
    required this.sourceId,
    this.appearance = BarAppearance.standard,
  });

  final LocalStore store;
  final String sourceId;
  final BarAppearance appearance;

  @override
  Widget build(BuildContext context) {
    final fit = store.gridLayoutFor(sourceId).coverFit;
    return Builder(
      builder: (anchor) => BarButton(
        appearance: appearance,
        icon: Icons.aspect_ratio_rounded,
        tooltip: tr('封面比例：{0}', [fit.label]),
        onPressed: () => _pickRatio(anchor),
      ),
    );
  }

  Future<void> _pickRatio(BuildContext anchor) async {
    final current = store.gridLayoutFor(sourceId);
    final value = await showChoicePanel<CoverFit>(
      context: anchor,
      title: tr('封面比例'),
      options: [
        for (final fit in CoverFit.values) ChoiceOption(fit, fit.label),
      ],
      selected: current.coverFit,
      grid: const ChoiceGrid(
        phone: 3,
        wide: 5,
        television: 3,
        wideWidth: 320,
        televisionWidth: 320,
      ),
    );
    if (value == null || value == current.coverFit) return;
    await store.setGridLayout(sourceId, current.copyWith(coverFit: value));
  }
}
