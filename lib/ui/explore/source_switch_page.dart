import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../local_store.dart';
import '../../source_sort.dart';
import '../app_scope.dart';
import '../theme/app_theme.dart';
import '../widgets/desktop_page_header.dart';
import '../widgets/motion/motion_widgets.dart';
import '../widgets/status_view.dart';
import 'source_picker.dart';

class SourceSwitchPage extends StatefulWidget {
  const SourceSwitchPage({
    super.key,
    required this.store,
    required this.onSelected,
  });

  final LocalStore store;
  final VoidCallback onSelected;

  @override
  State<SourceSwitchPage> createState() => _SourceSwitchPageState();
}

class _SourceSwitchPageState extends State<SourceSwitchPage> {
  bool _switching = false;
  // 桌面搜索/排序（与站源面板共用 sourcePickerSort 偏好）；手机端不用。
  late var _sort = widget.store.sourcePickerSort;
  late var _descending = widget.store.sourcePickerDescending;
  final _searchController = TextEditingController();
  var _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _applySort(SourceSort sort, bool descending) {
    setState(() {
      _sort = sort;
      _descending = descending;
    });
    widget.store.setSourcePickerSort(sort, descending);
  }

  Future<void> _select(String id) async {
    if (_switching || !widget.store.canBrowse) return;
    if (id != widget.store.source) {
      setState(() => _switching = true);
      try {
        await widget.store.setSource(id);
      } catch (_) {
        if (mounted && ModalRoute.isCurrentOf(context) == true) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(tr('未能切换站源，请重试'))));
        }
        return;
      } finally {
        if (mounted) setState(() => _switching = false);
      }
    }
    if (mounted &&
        ModalRoute.isCurrentOf(context) == true &&
        widget.store.source == id) {
      widget.onSelected();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final store = widget.store;
      final current = store.source;
      final colors = Theme.of(context).colorScheme;
      final desktop = AppScope.formFactorOf(context) == FormFactor.window;
      // 桌面：按偏好排序 + 名称/标识过滤；手机保持原序原样。
      final sorted = desktop
          ? sortedSources(
              store.sources,
              sort: _sort,
              descending: _descending,
              installedAt: store.moduleInstalledAt,
            )
          : store.sources;
      final query = desktop ? _query.trim().toLowerCase() : '';
      final sources = query.isEmpty
          ? sorted
          : [
              for (final source in sorted)
                if (source.name.toLowerCase().contains(query) ||
                    source.id.toLowerCase().contains(query))
                  source,
            ];
      return Scaffold(
        appBar: desktop ? null : AppBar(title: Text(tr('切换站源'))),
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (desktop) ...[
                DesktopPageHeader(title: tr('切换站源'), actions: const []),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    DesktopPageHeader.inset,
                    4,
                    DesktopPageHeader.inset,
                    0,
                  ),
                  child: Row(
                    spacing: 12,
                    children: [
                      SizedBox(
                        width: 280,
                        child: TextField(
                          controller: _searchController,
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
                      SourceSortMenu(
                        sort: _sort,
                        descending: _descending,
                        onChanged: _applySort,
                      ),
                      Text(
                        query.isEmpty
                            ? tr('{0} 个', [sources.length])
                            : tr('显示 {0} / 共 {1} 个', [
                                sources.length,
                                sorted.length,
                              ]),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              Expanded(
                child: StaggerScope(
                  offsetY: 16,
                  child:
                      desktop &&
                          store.canBrowse &&
                          sorted.isNotEmpty &&
                          sources.isEmpty
                      ? StaggerWave(
                          wave: 0,
                          child: StatusView(
                            title: tr('没有匹配的站源'),
                            icon: Icons.search_off_rounded,
                          ),
                        )
                      : !store.canBrowse || sources.isEmpty
                      ? StaggerWave(
                          wave: 0,
                          child: StatusView(
                            title: tr('暂无可用站源'),
                            message: store.profile.admin
                                ? tr('在模块管理中开启站源，即可浏览剧集。')
                                : null,
                            icon: Icons.public_off_rounded,
                          ),
                        )
                      : LayoutBuilder(
                          builder: (context, constraints) {
                            final inset = desktop
                                ? DesktopPageHeader.inset
                                : 16.0;
                            final usable = math.max(
                              0.0,
                              constraints.maxWidth - inset * 2,
                            );
                            final columns = math.max(
                              1,
                              ((usable + 12) / (192 + 12)).ceil(),
                            );
                            return GridView.builder(
                              padding: EdgeInsets.fromLTRB(
                                inset,
                                DesktopPageHeader.contentGap(hasFilters: false),
                                inset,
                                32,
                              ),
                              gridDelegate:
                                  const SliverGridDelegateWithMaxCrossAxisExtent(
                                    maxCrossAxisExtent: 192,
                                    mainAxisExtent: 48,
                                    crossAxisSpacing: 12,
                                    mainAxisSpacing: 12,
                                  ),
                              itemCount: sources.length,
                              itemBuilder: (context, index) {
                                final site = sources[index];
                                final selected = site.id == current;
                                return StaggerWave(
                                  key: ValueKey(site.id),
                                  wave: (index ~/ columns) + (index % columns),
                                  child: Semantics(
                                    selected: selected,
                                    inMutuallyExclusiveGroup: true,
                                    child: TextButton(
                                      onPressed: _switching
                                          ? null
                                          : () => _select(site.id),
                                      style: TextButton.styleFrom(
                                        shape: smoothShape(AppRadius.item),
                                        backgroundColor: selected
                                            ? colors.accentOn(colors.surface)
                                            : colors.surfaceContainer,
                                        foregroundColor: selected
                                            ? colors.primary
                                            : colors.onSurface,
                                        overlayColor: colors.onSurface,
                                        splashFactory: NoSplash.splashFactory,
                                      ),
                                      child: Text(
                                        site.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: selected
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
