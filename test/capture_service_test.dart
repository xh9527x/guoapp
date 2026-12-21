import 'dart:convert';

import 'package:duanju_app/capture_service.dart';
import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/settings/capture_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  group('masking', () {
    test('url keeps structure, masks token/sign/ip', () {
      final masked = CaptureMask.maskUrl(
        'https://cdn.example.com/v.mp4?sign=abc123&quality=hd&token=xyz&ip=1.2.3.4',
      );
      expect(masked, contains('quality=hd'));
      expect(masked, isNot(contains('abc123')));
      expect(masked, isNot(contains('xyz')));
      expect(masked, isNot(contains('1.2.3.4')));
      expect(masked, contains('sign='));
    });

    test('headers keep names, mask cookie values', () {
      final masked = CaptureMask.maskHeaders({
        'Cookie': ['session=secret; theme=dark'],
        'User-Agent': ['Mozilla/5.0'],
        'Authorization': ['Bearer abc'],
      });
      expect(masked['Cookie']!.single, 'session=•••; theme=•••');
      expect(masked['User-Agent']!.single, 'Mozilla/5.0');
      expect(masked['Authorization']!.single, '•••');
    });

    test('set-cookie headers masked in view and export', () {
      final masked = CaptureMask.maskHeaders({
        'Set-Cookie': [
          'PHPSESSID=abc123; path=/; domain=.example.com; HttpOnly',
          'dle_password=deadbeef; expires=Wed, 01 Jan 2030 00:00:00 GMT',
        ],
        'cookie': ['kt_acctoken=tok123; theme=dark'],
        'Referer': ['https://example.com/play?sign=secret&page=2'],
      });
      final joined = masked.values.expand((values) => values).join('\n');
      expect(joined, isNot(contains('abc123')));
      expect(joined, isNot(contains('deadbeef')));
      expect(joined, isNot(contains('tok123')));
      expect(joined, isNot(contains('dark')));
      expect(joined, isNot(contains('secret')));
      expect(joined, contains('PHPSESSID=•••'));
      expect(joined, contains('HttpOnly'));
      expect(joined, contains('page=2'));
    });

    test('cookie contexts in body mask generic cookie names', () {
      final masked = CaptureMask.maskBody(
        'Set-Cookie: ac=xyz789; theme=dark; Path=/\n'
        '<script>document.cookie = "lang=zh; uid2=42";</script>\n'
        'Authorization: Bearer abc.def.ghi',
      );
      expect(masked, isNot(contains('xyz789')));
      expect(masked, isNot(contains('dark')));
      expect(masked, isNot(contains('lang=zh')));
      expect(masked, isNot(contains('uid2=42')));
      expect(masked, isNot(contains('abc.def.ghi')));
      expect(masked, contains('ac=•••'));
    });

    test('json string cookie header masked', () {
      final masked = CaptureMask.maskBody(
        '{"headers":"Cookie: ac=xyz789; theme=dark","ok":true}',
      );
      expect(masked, isNot(contains('xyz789')));
      expect(masked, isNot(contains('dark')));
      expect(masked, contains('"ok": true'));
    });

    test('json body masks sensitive fields, keeps structure', () {
      final masked = CaptureMask.maskBody(
        '{"data":{"url":"https://x.example/v.m3u8?hash=deadbeef","title":"hi"},"access_token":"t1"}',
      );
      expect(masked, contains('"title": "hi"'));
      expect(masked, isNot(contains('deadbeef')));
      expect(masked, isNot(contains('t1')));
      expect(masked, contains('"access_token"'));
    });

    test('html body masks pairs and ips', () {
      final masked = CaptureMask.maskBody(
        '<a href="/play?ticket=abc&page=2">x</a> from 10.0.0.9',
      );
      expect(masked, isNot(contains('ticket=abc')));
      expect(masked, contains('page=2'));
      expect(masked, isNot(contains('10.0.0.9')));
    });
  });

  test('pretty json body', () {
    expect(prettyCaptureBody('{"a":1}'), contains('"a": 1'));
    expect(prettyCaptureBody('<html>'), '<html>');
    expect(prettyCaptureBody('{broken'), '{broken');
  });

  test('settings json round trip', () {
    const settings = CaptureSettings(
      enabled: true,
      capacityMb: 200,
      scope: 'all',
      mask: false,
    );
    final restored = CaptureSettings.fromJson(settings.toJson());
    expect(restored.enabled, isTrue);
    expect(restored.capacityMb, 200);
    expect(restored.allSources, isTrue);
    expect(restored.mask, isFalse);
  });

  test('export zip has index.json and body files, masking applies', () {
    final record = CaptureRecord(
      id: '0001-000001',
      time: DateTime.utc(2026, 12, 21, 6, 42),
      sessionId: 'cap-1',
      source: 'eporner',
      action: 'resolve',
      kind: 'fetchText',
      method: 'GET',
      url: 'https://www.eporner.com/xhr?hash=secret',
      requestHeaders: {
        'Cookie': ['session=cookie-secret; theme=dark'],
      },
      status: 200,
      responseHeaders: {
        'Set-Cookie': ['PHPSESSID=set-secret; path=/; HttpOnly'],
      },
      responseBody: '{"token":"abc","ok":true}',
      responseSize: 24,
      note: 'retry sign=note-secret',
    );
    final zip = buildCaptureZip([record], mask: true);
    // 本地文件头签名 + EOCD 签名。
    expect(zip.sublist(0, 4), [0x50, 0x4b, 0x03, 0x04]);
    final tail = zip.sublist(zip.length - 22);
    expect(tail.sublist(0, 4), [0x50, 0x4b, 0x05, 0x06]);
    final text = utf8.decode(zip, allowMalformed: true);
    expect(text, contains('index.json'));
    expect(text, contains('bodies/0001-000001.txt'));
    expect(text, contains('"masked": true'));
    expect(text, isNot(contains('hash=secret')));
    expect(text, isNot(contains('"abc"')));
    expect(text, isNot(contains('cookie-secret')));
    expect(text, isNot(contains('set-secret')));
    expect(text, isNot(contains('note-secret')));
    expect(text, contains('PHPSESSID='));
    // 未脱敏导出保留原文。
    final raw = utf8.decode(
      buildCaptureZip([record], mask: false),
      allowMalformed: true,
    );
    expect(raw, contains('hash=secret'));
    expect(raw, contains('"masked": false'));
  });

  testWidgets('capture view lists records masked and opens detail', (
    tester,
  ) async {
    final repository = _CaptureRepository();
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        child: const MaterialApp(home: Scaffold(body: CaptureView())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('抓包开关'), findsOneWidget);
    expect(find.textContaining('记录中'), findsWidgets);
    expect(find.textContaining('eporner · resolve'), findsWidgets);
    // 列表里签名参数已脱敏。
    expect(find.textContaining('sign=secret'), findsNothing);
    expect(find.text('失败'), findsWidgets);
    // 失败过滤只剩超时那条。
    await tester.tap(find.text('失败').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('cdn.example.com'), findsOneWidget);
    expect(find.textContaining('www.eporner.com'), findsNothing);
    // 点开详情：只看本组入口在。
    await tester.tap(find.textContaining('cdn.example.com'));
    await tester.pumpAndSettle();
    expect(find.text('只看本组'), findsOneWidget);
    expect(find.textContaining('脱敏已开'), findsOneWidget);
  });

  testWidgets('capture settings fit 360dp, incognito notice shown', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AppScope(
        repository: _CaptureRepository(),
        child: const MaterialApp(home: Scaffold(body: CaptureView())),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('抓包开启时无痕站源也会记录'), findsWidgets);
    // 脱敏开关完整落在 360dp 内（旧布局被挤出右缘）。
    final maskSwitch = find.byType(Switch).last;
    final rect = tester.getRect(maskSwitch);
    expect(rect.right, lessThanOrEqualTo(360));
    expect(rect.left, greaterThanOrEqualTo(0));
  });

  test('crc32 known value', () {
    expect(crc32(utf8.encode('123456789')), 0xcbf43926);
  });
}

class _CaptureRepository extends FakeRepository {
  var settings = const CaptureSettings(enabled: true);
  final records = [
    CaptureRecord(
      id: '0001-000001',
      time: DateTime(2026, 12, 21, 6, 42),
      sessionId: 'cap-1',
      source: 'eporner',
      action: 'resolve',
      kind: 'fetchText',
      method: 'GET',
      url: 'https://www.eporner.com/xhr?hash=secret',
      status: 200,
      responseBody: '{"ok":true}',
      responseSize: 11,
      durationMs: 120,
    ),
    CaptureRecord(
      id: '0002-000002',
      time: DateTime(2026, 12, 21, 6, 43),
      sessionId: 'cap-1',
      source: 'eporner',
      action: 'resolve',
      kind: 'fetch',
      method: 'GET',
      url: 'https://cdn.example.com/v.mp4?sign=secret',
      error: 'timeout',
      durationMs: 30000,
    ),
  ];

  @override
  Future<
    ({
      CaptureSettings settings,
      CaptureStats stats,
      List<CaptureRecord> records,
    })
  >
  captureList({String query = ''}) async => (
    settings: settings,
    stats: CaptureStats(count: records.length, totalBytes: 2048),
    records: records,
  );

  @override
  Future<CaptureRecord> captureRecord(String id) async =>
      records.firstWhere((record) => record.id == id);

  @override
  Future<({CaptureSettings settings, CaptureStats stats})> saveCaptureSettings(
    CaptureSettings value,
  ) async => (
    settings: settings = value,
    stats: CaptureStats(count: records.length, totalBytes: 2048),
  );
}
