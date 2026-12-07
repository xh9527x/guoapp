import 'package:flutter/material.dart';

import 'app_language.dart';

/// 列表封面比例：照搬播放设置的 VideoFit 思路，只留 5 档。
/// 自动：按原图比例；其余固定比例完整显示；裁剪 = 固定 2:3 框填满裁切（现状做法）。
enum CoverFit {
  free('自动'),
  ratio16x9('16:9'),
  ratio4x3('4:3'),
  ratio2x3('2:3'),
  crop('裁剪');

  const CoverFit(this._label);

  final String _label;
  String get label => tr(_label);

  static CoverFit byName(String? name) => CoverFit.values.firstWhere(
    (fit) => fit.name == name,
    orElse: () => CoverFit.free,
  );
}

/// 每站源的列表布局：列数 + 封面比例。默认 2 列、自动（Wu 2026-12-07 定）。
/// 桌面另有手动列数 desktopColumns：0 = 自动（按宽自适应），1-8 = 固定列数。
class GridLayout {
  const GridLayout({
    this.columns = 2,
    this.coverFit = CoverFit.free,
    this.desktopColumns = 0,
  });

  final int columns;
  final CoverFit coverFit;

  /// 桌面（window）手动列数：0 = 自动，1-8 固定。手机端不用此字段。
  final int desktopColumns;

  GridLayout copyWith({int? columns, CoverFit? coverFit, int? desktopColumns}) =>
      GridLayout(
        columns: columns ?? this.columns,
        coverFit: coverFit ?? this.coverFit,
        desktopColumns: desktopColumns ?? this.desktopColumns,
      );

  Map<String, Object?> toJson() => {
    'columns': columns,
    'coverFit': coverFit.name,
    'desktopColumns': desktopColumns,
  };

  factory GridLayout.fromJson(Object? value) {
    if (value is! Map) return const GridLayout();
    final columns = value['columns'];
    final parsed = columns is int ? columns : 2;
    final desktop = value['desktopColumns'];
    final parsedDesktop = desktop is int ? desktop : 0;
    return GridLayout(
      columns: parsed < 1
          ? 1
          : parsed > 3
          ? 3
          : parsed,
      coverFit: CoverFit.byName(value['coverFit'] as String?),
      desktopColumns: parsedDesktop < 0
          ? 0
          : parsedDesktop > 8
          ? 8
          : parsedDesktop,
    );
  }
}

/// 封面框宽高比（宽/高）。自动档取该站源封面的多数比例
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
