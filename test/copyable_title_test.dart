import 'package:duanju_app/ui/widgets/copyable_title.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('点击标题复制整行并提示', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: CopyableTitle(
            title: '某部剧的完整标题',
            style: TextStyle(fontSize: 19),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('copyable-title')));
    await tester.pump();
    expect(copied, '某部剧的完整标题');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('标题已复制'), findsOneWidget);
  });
}
