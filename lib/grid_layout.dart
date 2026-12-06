import 'package:flutter/material.dart';

import 'app_language.dart';

/// 列表封面比例：照搬播放设置的 VideoFit 思路，只留 5 档。
/// 自由 = 自动，按原图比例；其余固定比例完整显示；裁剪 = 固定 2:3 框填满裁切（现状做法）。
enum CoverFit {
  free('自由'),
  ratio16x9('16:9'),
  ratio4x3('4:3'),
  ratio2x3('2:3'),
  crop('裁剪');

  const CoverFit(this._label);

  final String _label;
  String get label => tr(_label);

  static CoverFit byName(String? name) => CoverFit.values.firstWhere(
    (fit) => fit.name == name,
    orElse: () => CoverFit.ratio16x9,
  );
}

/// 每站源的列表布局：列数 + 封面比例。默认 3 列、16:9（Wu 2026-12-06 定）。
class GridLayout {
  const GridLayout({this.columns = 3, this.coverFit = CoverFit.ratio16x9});

  final int columns;
  final CoverFit coverFit;

  GridLayout copyWith({int? columns, CoverFit? coverFit}) => GridLayout(
    columns: columns ?? this.columns,
    coverFit: coverFit ?? this.coverFit,
  );

  Map<String, Object?> toJson() => {
    'columns': columns,
    'coverFit': coverFit.name,
  };

  factory GridLayout.fromJson(Object? value) {
    if (value is! Map) return const GridLayout();
    final columns = value['columns'];
    final parsed = columns is int ? columns : 3;
    return GridLayout(
      columns: parsed < 1
          ? 1
          : parsed > 3
          ? 3
          : parsed,
      coverFit: CoverFit.byName(value['coverFit'] as String?),
    );
  }
}

/// 封面框宽高比（宽/高）。自由档取该站源封面的多数比例
///（见 CatalogUpdates.coverAspect；站内封面基本统一，多数即代表整站）。
double coverAspectFor(CoverFit fit, double naturalAspect) => switch (fit) {
  CoverFit.free => naturalAspect,
  CoverFit.ratio16x9 => 16 / 9,
  CoverFit.ratio4x3 => 4 / 3,
  CoverFit.ratio2x3 => 2 / 3,
  CoverFit.crop => 2 / 3,
};

/// 封面图填充方式：裁剪档填满裁切，其余完整显示（不合比例留空边）。
BoxFit boxFitFor(CoverFit fit) =>
    fit == CoverFit.crop ? BoxFit.cover : BoxFit.contain;
