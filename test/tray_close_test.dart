import 'package:duanju_app/app_device.dart';
import 'package:duanju_app/tray_icon.dart';
import 'package:duanju_app/window_frame.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'keeper does not close window when close-to-tray is on, '
    'closes after it is turned off',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(
        const MethodChannel('window_manager'),
        (call) async {
          calls.add(call.method);
          return null;
        },
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          null,
        ),
      );
      messenger.setMockMethodCallHandler(AppDevice.channel, (call) async {
        if (call.method == 'windowFrame') {
          return <String, num>{
            'left': 10,
            'top': 20,
            'width': 1280,
            'height': 800,
            'maximized': 0,
          };
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(AppDevice.channel, null),
      );
      addTearDown(() => closeToTrayEnabled.value = false);

      final keeper = WindowFrameKeeper(prefs, true);
      addTearDown(keeper.dispose);

      // 最小化到托盘：只保存位置，不关窗口（隐藏由托盘 handler 做）。
      closeToTrayEnabled.value = true;
      keeper.onWindowClose();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(calls, isNot(contains('close')));
      expect(prefs.getString('mainWindow'), '10,20,1280,800,0');

      // 改回退出模式再点 X：保存后真关闭，_closing 未被托盘路径挡住。
      closeToTrayEnabled.value = false;
      keeper.onWindowClose();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(calls, contains('close'));
    },
  );
}
