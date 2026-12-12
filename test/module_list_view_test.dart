import 'package:flutter_test/flutter_test.dart';
import 'package:duanju_app/module_list_view.dart';
import 'package:duanju_app/source_modules.dart';

void main() {
  const modules = [
    SourceModule(id: 'beeg', name: 'Beeg', description: '长片站'),
    SourceModule(id: 'xxxtik', name: 'xxxtik', description: '短视频'),
    SourceModule(id: '43kh', name: '51吃瓜网', description: '苹果 CMS'),
    SourceModule(id: 'badnews', name: 'bad.news', description: '推特转贴'),
  ];
  final enabledIds = {'beeg', '43kh', 'badnews'};
  bool enabled(String id) => enabledIds.contains(id);
  final installedAt = {'beeg': 300, 'xxxtik': 500, '43kh': 100};
  int? at(String id) => installedAt[id];

  List<String> ids(List<SourceModule> list) => [for (final m in list) m.id];

  List<SourceModule> visible({
    String query = '',
    ModuleListFilter filter = ModuleListFilter.all,
    ModuleListSort sort = ModuleListSort.custom,
  }) => visibleModules(
    modules,
    query: query,
    filter: filter,
    sort: sort,
    enabled: enabled,
    installedAt: at,
  );

  test('custom sort keeps input order', () {
    expect(ids(visible()), ['beeg', 'xxxtik', '43kh', 'badnews']);
  });

  test('search matches name, id and description case-insensitively', () {
    expect(ids(visible(query: 'BEE')), ['beeg']);
    expect(ids(visible(query: '43kh')), ['43kh']);
    expect(ids(visible(query: '推特')), ['badnews']);
    expect(ids(visible(query: '不存在')), isEmpty);
    expect(ids(visible(query: '  ')), hasLength(4));
  });

  test('filter by enabled state', () {
    expect(ids(visible(filter: ModuleListFilter.enabled)), [
      'beeg',
      '43kh',
      'badnews',
    ]);
    expect(ids(visible(filter: ModuleListFilter.disabled)), ['xxxtik']);
  });

  test('sort by name', () {
    expect(ids(visible(sort: ModuleListSort.name)), [
      '43kh',
      'badnews',
      'beeg',
      'xxxtik',
    ]);
  });

  test('recent sort puts newest first and unknown install time last', () {
    expect(ids(visible(sort: ModuleListSort.recent)), [
      'xxxtik',
      'beeg',
      '43kh',
      'badnews',
    ]);
  });

  test('enabled first, then by name', () {
    expect(ids(visible(sort: ModuleListSort.enabledFirst)), [
      '43kh',
      'badnews',
      'beeg',
      'xxxtik',
    ]);
  });

  test('search and filter combine', () {
    expect(ids(visible(query: 'x', filter: ModuleListFilter.enabled)), isEmpty);
    expect(ids(visible(query: 'x', filter: ModuleListFilter.disabled)), [
      'xxxtik',
    ]);
  });
}
