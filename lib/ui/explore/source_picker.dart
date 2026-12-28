import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../local_store.dart';
import '../../source_sort.dart';
import '../app_scope.dart';
import '../widgets/choice_panel.dart';
import '../widgets/focus_ring.dart';
import '../theme/motion.dart';

String _sortLabel(SourceSort sort) => switch (sort) {
  SourceSort.custom => tr('自定义顺序'),
  SourceSort.name => tr('按名称'),
  SourceSort.date => tr('按日期'),
  SourceSort.type => tr('按类型'),
};

/// 切换站源专用面板：网格同通用选择面板，标题行带排序菜单
/// （自定义顺序/按名称/按日期/按类型 + 正向/逆向），偏好持久化。
/// 电视端不加排序，调用方沿用通用面板。
Future<String?> showSourcePicker(
  BuildContext context,
  LocalStore store, {
  ChoiceAction? action,
}) {
  final form = AppScope.formFactorOf(context);
  Widget panel(BuildContext context) =>
      _SourcePicker(store: store, form: form, action: action);
  switch (form) {
    case FormFactor.phone:
      return showModalBottomSheet<String>(
        context: context,
        useRootNavigator: true,
        sheetAnimationStyle: Motion.reduced(context)
            ? AnimationStyle.noAnimation
            : const AnimationStyle(
                duration: Motion.long,
                curve: Curves.easeInOutCubic,
                reverseCurve: Curves.easeInOutCubic,
              ),
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        constraints: const BoxConstraints(maxHeight: 640),
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
        builder: panel,
      );
    case FormFactor.pad || FormFactor.window:
      return showAnchoredPanel<String>(
        context: context,
        width: ChoiceGrid.sources.wideWidth,
        builder: panel,
      );
    case FormFactor.television:
      return Future.value(null);
  }
}

/// 排序菜单（自定义/名称/日期/类型 + 正逆向），面板与桌面切换页共用。
class SourceSortMenu extends StatelessWidget {
  const SourceSortMenu({
    super.key,
    required this.sort,
    required this.descending,
    required this.onChanged,
  });

  final SourceSort sort;
  final bool descending;
  final void Function(SourceSort sort, bool descending) onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopupMenuButton<String>(
      tooltip: tr('排序'),
      onSelected: (value) {
        if (value == 'direction') {
          onChanged(sort, !descending);
        } else {
          onChanged(SourceSort.values.byName(value), descending);
        }
      },
      itemBuilder: (context) => [
        for (final item in SourceSort.values)
          PopupMenuItem(
            value: item.name,
            child: Row(
              children: [
                Icon(
                  item == sort ? Icons.check_rounded : null,
                  size: 18,
                  color: colors.primary,
                ),
                const SizedBox(width: 8),
                Text(_sortLabel(item)),
              ],
            ),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'direction',
          child: Row(
            children: [
              Icon(
                descending
                    ? Icons.arrow_downward_rounded
                    : Icons.arrow_upward_rounded,
                size: 18,
                color: colors.primary,
              ),
              const SizedBox(width: 8),
              Text(tr(descending ? '逆向排序' : '正向排序')),
            ],
          ),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.sort_rounded, size: 18, color: colors.primary),
            const SizedBox(width: 4),
            Text(
              _sortLabel(sort),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: colors.primary,
              ),
            ),
            Icon(
              descending
                  ? Icons.arrow_downward_rounded
                  : Icons.arrow_upward_rounded,
              size: 14,
              color: colors.primary,
            ),
          ],
        ),
      ),
    );
  }
}

class _SourcePicker extends StatefulWidget {
  const _SourcePicker({required this.store, required this.form, this.action});
  final LocalStore store;
  final FormFactor form;
  final ChoiceAction? action;

  @override
  State<_SourcePicker> createState() => _SourcePickerState();
}

class _SourcePickerState extends State<_SourcePicker> {
  late var _sort = widget.store.sourcePickerSort;
  late var _descending = widget.store.sourcePickerDescending;
  final _searchController = TextEditingController();
  var _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _apply(SourceSort sort, bool descending) {
    setState(() {
      _sort = sort;
      _descending = descending;
    });
    widget.store.setSourcePickerSort(sort, descending);
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final form = widget.form;
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final sorted = sortedSources(
      store.sources,
      sort: _sort,
      descending: _descending,
      installedAt: store.moduleInstalledAt,
    );
    final query = _query.trim().toLowerCase();
    final sources = query.isEmpty
        ? sorted
        : [
            for (final source in sorted)
              if (source.name.toLowerCase().contains(query) ||
                  source.id.toLowerCase().contains(query))
                source,
          ];
    final header = Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('全部站源'),
                style: text.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontSize: form == FormFactor.phone ? null : 17,
                ),
              ),
              Text(
                query.isEmpty
                    ? tr('{0} 个', [sources.length])
                    : tr('显示 {0} / 共 {1} 个', [sources.length, sorted.length]),
                style: text.bodySmall?.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
        SourceSortMenu(sort: _sort, descending: _descending, onChanged: _apply),
        if (form == FormFactor.phone)
          IconButton(
            tooltip: tr('关闭'),
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close_rounded),
          ),
      ],
    );
    return Padding(
      padding: switch (form) {
        FormFactor.phone => const EdgeInsets.fromLTRB(16, 0, 4, 20),
        _ => const EdgeInsets.fromLTRB(16, 12, 16, 12),
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          const SizedBox(height: 8),
          Padding(
            padding: EdgeInsets.only(right: form == FormFactor.phone ? 12 : 0),
            child: TextField(
              controller: _searchController,
              autofocus: true,
              onChanged: (value) => setState(() => _query = value),
              decoration: InputDecoration(
                hintText: tr('搜索站源名称 / 标识'),
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded),
                        tooltip: tr('清除'),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      ),
                filled: true,
                fillColor: colors.surfaceContainer,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (sources.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  tr('没有匹配的站源'),
                  style: text.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            Flexible(
              child: Padding(
                padding: EdgeInsets.only(
                  right: form == FormFactor.phone ? 12 : 0,
                ),
                child: GridView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(6),
                  itemCount: sources.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    mainAxisExtent: form == FormFactor.phone ? 44 : 36,
                  ),
                  itemBuilder: (context, index) {
                    final source = sources[index];
                    final selected = source.id == store.source;
                    return FocusRing(
                      radius: form == FormFactor.phone ? 12 : 10,
                      child: Material(
                        color: selected
                            ? colors.secondaryContainer
                            : Colors.transparent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            form == FormFactor.phone ? 12 : 10,
                          ),
                          side: selected
                              ? BorderSide.none
                              : BorderSide(color: colors.outlineVariant),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          focusColor: Colors.transparent,
                          onTap: () => Navigator.pop(context, source.id),
                          child: Semantics(
                            selected: selected,
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                child: Text(
                                  source.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: selected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: selected
                                        ? colors.onSecondaryContainer
                                        : colors.onSurface,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          if (widget.action case final action?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FocusRing(
                radius: 999,
                child: TextButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    action.onPressed();
                  },
                  icon: Icon(action.icon),
                  label: Text(action.label),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
