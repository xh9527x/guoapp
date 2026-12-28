import 'package:flutter_test/flutter_test.dart';
import 'package:duanju_app/grid_layout.dart';
import 'package:duanju_app/ui/settings/settings_sections.dart';

void main() {
  test('调试组只在桌面菜单出现，手机/电视不变', () {
    expect(
      SettingsGroup.debug.visibleFor(television: false, window: true),
      isTrue,
    );
    expect(SettingsGroup.debug.visibleFor(television: false), isFalse);
    expect(
      SettingsGroup.debug.visibleFor(television: true, window: true),
      isFalse,
    );
    // 其余组手机端照常可见。
    expect(SettingsGroup.about.visibleFor(television: false), isTrue);
    expect(SettingsGroup.appearance.visibleFor(television: false), isTrue);
  });

  test('桌面列数存量值夹在 0-8，封面档位可恢复', () {
    final layout = GridLayout.fromJson({
      'columns': 2,
      'coverFit': 'ratio16x9',
      'desktopColumns': 99,
    });
    expect(layout.desktopColumns, 8);
    expect(layout.coverFit, CoverFit.ratio16x9);
    expect(coverAspectFor(layout.coverFit, 2 / 3), 16 / 9);
    expect(const GridLayout().desktopColumns, 0);
  });
}
