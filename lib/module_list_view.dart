import 'source_modules.dart';

/// 已安装模块列表的筛选方式。
enum ModuleListFilter { all, enabled, disabled }

/// 已安装模块列表的排序方式。
///
/// [custom] 是用户拖动排出的顺序（输入顺序），其余三种为自动排序。
enum ModuleListSort { custom, name, recent, enabledFirst }

int _byName(SourceModule a, SourceModule b) {
  final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
  return byName != 0 ? byName : a.id.compareTo(b.id);
}

/// 按搜索词、启用状态筛选，再按 [sort] 排序，返回要显示的模块。
///
/// 搜索匹配名称、标识和描述（不分大小写）。[ModuleListSort.recent]
/// 按安装时间从新到旧，没有安装时间记录的老模块排在最后（同组按名称）。
List<SourceModule> visibleModules(
  List<SourceModule> modules, {
  required String query,
  required ModuleListFilter filter,
  required ModuleListSort sort,
  required bool Function(String id) enabled,
  required int? Function(String id) installedAt,
}) {
  final needle = query.trim().toLowerCase();
  final visible = [
    for (final module in modules)
      if ((filter == ModuleListFilter.all ||
              enabled(module.id) == (filter == ModuleListFilter.enabled)) &&
          (needle.isEmpty ||
              module.name.toLowerCase().contains(needle) ||
              module.id.toLowerCase().contains(needle) ||
              module.description.toLowerCase().contains(needle)))
        module,
  ];
  switch (sort) {
    case ModuleListSort.custom:
      break;
    case ModuleListSort.name:
      visible.sort(_byName);
    case ModuleListSort.recent:
      visible.sort((a, b) {
        final atA = installedAt(a.id);
        final atB = installedAt(b.id);
        if (atA == null && atB == null) return _byName(a, b);
        if (atA == null) return 1;
        if (atB == null) return -1;
        final byTime = atB.compareTo(atA);
        return byTime != 0 ? byTime : _byName(a, b);
      });
    case ModuleListSort.enabledFirst:
      visible.sort((a, b) {
        final byEnabled = (enabled(b.id) ? 1 : 0).compareTo(
          enabled(a.id) ? 1 : 0,
        );
        return byEnabled != 0 ? byEnabled : _byName(a, b);
      });
  }
  return visible;
}
