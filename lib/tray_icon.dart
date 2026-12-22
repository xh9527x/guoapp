import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'app_language.dart';
import 'diary_service.dart';
import 'playback_session.dart';

/// PC 托盘（通知区域）与关闭按钮行为，两个独立开关：
/// - 托盘图标：开时常驻，单击恢复窗口，右键菜单显示/退出。
/// - 点击关闭按钮：退出 / 最小化到托盘后台运行。
/// 组合：托盘关 + 后台运行时，窗口隐藏后临时显示托盘图标，
/// 恢复窗口后自动撤下，否则无处恢复。
/// 设置值存 LocalStore（随备份），本模块只管应用到系统。
final trayIconEnabled = ValueNotifier<bool>(false);
final closeToTrayEnabled = ValueNotifier<bool>(false);

bool get _desktop => Platform.isWindows || Platform.isMacOS || Platform.isLinux;

bool _iconShown = false;
bool _hiddenToTray = false;

Future<void> _showIcon() async {
  if (_iconShown) return;
  await trayManager.setIcon(
    Platform.isWindows ? 'assets/tray_icon.ico' : 'assets/tray_icon.png',
  );
  await trayManager.setToolTip(tr('小果影视'));
  await trayManager.setContextMenu(
    Menu(
      items: [
        MenuItem(key: 'show', label: tr('显示窗口')),
        MenuItem.separator(),
        MenuItem(key: 'exit', label: tr('退出')),
      ],
    ),
  );
  _iconShown = true;
}

Future<void> _hideIcon() async {
  if (!_iconShown) return;
  await trayManager.destroy();
  _iconShown = false;
}

class _TrayHandler with TrayListener, WindowListener {
  bool _exiting = false;

  @override
  void onTrayIconMouseDown() {
    if (Platform.isMacOS) {
      // macOS 单击弹菜单（系统惯例），显示窗口走菜单项。
      trayManager.popUpContextMenu();
    } else {
      _showWindow();
    }
  }

  @override
  void onTrayIconRightMouseDown() => trayManager.popUpContextMenu();

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'show':
        _showWindow();
      case 'exit':
        _exit();
    }
  }

  @override
  Future<void> onWindowClose() async {
    if (_exiting || !closeToTrayEnabled.value) return;
    _hiddenToTray = true;
    await windowManager.hide();
    // 托盘开关关时临时显示图标，保证能恢复。
    try {
      await _showIcon();
    } catch (error) {
      DiaryService.add('[App] 临时托盘图标显示失败: $error');
    }
  }

  Future<void> _showWindow() async {
    await windowManager.show();
    await windowManager.focus();
    if (_hiddenToTray && !trayIconEnabled.value) {
      try {
        await _hideIcon();
      } catch (_) {}
    }
    _hiddenToTray = false;
  }

  Future<void> _exit() async {
    if (_exiting) return;
    _exiting = true;
    try {
      await PlaybackSession.disposeForAppExit();
    } finally {
      await trayManager.destroy();
      await windowManager.destroy();
    }
  }
}

final _handler = _TrayHandler();
bool _listening = false;

/// 同步托盘/关闭行为到开关值；值未变时无操作（可挂在 store 监听上）。
Future<void> syncTrayIcon(bool icon, bool closeToTray) async {
  if (!_desktop) return;
  if (_listening &&
      trayIconEnabled.value == icon &&
      closeToTrayEnabled.value == closeToTray) {
    return;
  }
  trayIconEnabled.value = icon;
  closeToTrayEnabled.value = closeToTray;
  try {
    if (!_listening) {
      trayManager.addListener(_handler);
      windowManager.addListener(_handler);
      _listening = true;
    }
    if (icon || _hiddenToTray) {
      await _showIcon();
    } else {
      await _hideIcon();
    }
    // 常开拦截关闭按钮：托盘隐藏与窗口位置保存都靠它；
    // 退出模式由 WindowFrameKeeper 保存后自行 close 放行
    // （Linux 退出守卫已常开，不在此重复）。
    if (!Platform.isLinux) {
      await windowManager.setPreventClose(true);
    }
  } catch (error) {
    DiaryService.add('[App] 托盘同步失败: $error');
  }
}
