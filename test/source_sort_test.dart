import 'package:flutter_test/flutter_test.dart';
import 'package:duanju_app/models.dart';
import 'package:duanju_app/source_sort.dart';

void main() {
  const sources = [
    SourceSite('beeg', 'Beeg', '', adult: true),
    SourceSite('appmovie', 'APP影院', ''),
    SourceSite('xxxtik', 'xxxtik', '', adult: true),
    SourceSite('old', 'Old', ''),
  ];
  final installedAt = {'beeg': 300, 'appmovie': 500, 'xxxtik': 100};
  int? at(String id) => installedAt[id];

  List<String> ids(List<SourceSite> list) => [for (final s in list) s.id];

  List<String> sorted(SourceSort sort, {bool descending = false}) => ids(
    sortedSources(sources, sort: sort, descending: descending, installedAt: at),
  );

  test('custom keeps input order, descending reverses', () {
    expect(sorted(SourceSort.custom), ['beeg', 'appmovie', 'xxxtik', 'old']);
    expect(sorted(SourceSort.custom, descending: true), [
      'old',
      'xxxtik',
      'appmovie',
      'beeg',
    ]);
  });

  test('name sorts case-insensitively, descending reverses', () {
    expect(sorted(SourceSort.name), ['appmovie', 'beeg', 'old', 'xxxtik']);
    expect(sorted(SourceSort.name, descending: true), [
      'xxxtik',
      'old',
      'beeg',
      'appmovie',
    ]);
  });

  test('date newest first, undated always last', () {
    expect(sorted(SourceSort.date), ['appmovie', 'beeg', 'xxxtik', 'old']);
    expect(sorted(SourceSort.date, descending: true), [
      'xxxtik',
      'beeg',
      'appmovie',
      'old',
    ]);
  });

  test('type normal first then adult, by name within group', () {
    expect(sorted(SourceSort.type), ['appmovie', 'old', 'beeg', 'xxxtik']);
    expect(sorted(SourceSort.type, descending: true), [
      'beeg',
      'xxxtik',
      'appmovie',
      'old',
    ]);
  });
}
