import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../grid_layout.dart';
import '../../local_store.dart';
import 'bar_button.dart';
import 'choice_panel.dart';

/// 顶栏中间的列数切换按钮：点一下 1 → 2 → 3 列循环。
class GridColumnsButton extends StatelessWidget {
  const GridColumnsButton({
    super.key,
    required this.store,
    required this.sourceId,
  });

  final LocalStore store;
  final String sourceId;

  @override
  Widget build(BuildContext context) {
    final columns = store.gridLayoutFor(sourceId).columns;
    return BarButton(
      icon: Icons.grid_view_rounded,
      tooltip: tr('列数：{0} 列', [columns]),
      onPressed: () {
        final layout = store.gridLayoutFor(sourceId);
        store.setGridLayout(
          sourceId,
          layout.copyWith(columns: layout.columns % 3 + 1),
        );
      },
    );
  }
}

/// 顶栏中间的封面比例按钮：点开菜单选 5 档。
class CoverRatioButton extends StatelessWidget {
  const CoverRatioButton({
    super.key,
    required this.store,
    required this.sourceId,
  });

  final LocalStore store;
  final String sourceId;

  @override
  Widget build(BuildContext context) {
    final fit = store.gridLayoutFor(sourceId).coverFit;
    return Builder(
      builder: (anchor) => BarButton(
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
