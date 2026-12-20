import 'models.dart';

/// 切换站源面板的排序方式。
///
/// [custom] 是用户在模块页拖动排出的顺序（输入顺序），其余三种为
/// 自动排序。只影响切换面板的显示，不改全局站源顺序。
enum SourceSort { custom, name, date, type }

int _byName(SourceSite a, SourceSite b) {
  final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
  return byName != 0 ? byName : a.id.compareTo(b.id);
}

/// 按 [sort] 排序站源，[descending] 为逆向。
///
/// - custom：输入序，逆向整表翻转。
/// - name：名称（不分大小写），id 兜底。
/// - date：安装时间新→旧（正向最近安装在前）；没有安装记录的
///   永远排最后，正逆向都不翻到最前，同组按名称。
/// - type：普通在前、限制级在后，组内按名称；逆向限制级在前。
List<SourceSite> sortedSources(
  List<SourceSite> sources, {
  required SourceSort sort,
  required bool descending,
  required int? Function(String id) installedAt,
}) {
  final sorted = [...sources];
  switch (sort) {
    case SourceSort.custom:
      return descending ? sorted.reversed.toList() : sorted;
    case SourceSort.name:
      sorted.sort(_byName);
    case SourceSort.date:
      sorted.sort((a, b) {
        final atA = installedAt(a.id);
        final atB = installedAt(b.id);
        if (atA == null && atB == null) return _byName(a, b);
        if (atA == null) return 1;
        if (atB == null) return -1;
        final byTime = atB.compareTo(atA);
        return byTime != 0 ? byTime : _byName(a, b);
      });
      if (!descending) return sorted;
      // 逆向只翻有记录的部分，无记录仍在最后。
      final dated = [
        for (final source in sorted)
          if (installedAt(source.id) != null) source,
      ];
      final undated = [
        for (final source in sorted)
          if (installedAt(source.id) == null) source,
      ];
      return [...dated.reversed, ...undated];
    case SourceSort.type:
      sorted.sort((a, b) {
        final byType = (a.adult ? 1 : 0).compareTo(b.adult ? 1 : 0);
        if (byType == 0) return _byName(a, b);
        return descending ? -byType : byType;
      });
      return sorted;
  }
  return descending ? sorted.reversed.toList() : sorted;
}
