import 'dart:convert';
import 'dart:io';

import 'package:duanju_app/diary_service.dart';
import 'package:duanju_app/trace_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only played or detail-failed traces are kept, newest first', () async {
    final directory = await Directory.systemTemp.createTemp('trace');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/app.log';
    final time = DateTime(2026, 12, 8, 14, 30, 0);
    Map<String, Object?> event(
      String traceId,
      String name,
      String level,
      String message, {
      String source = 'sextb',
      String dramaId = 'sextb:nitr-041-rm',
      int minutes = 0,
    }) => {
      'time': time.add(Duration(minutes: minutes)).toUtc().toIso8601String(),
      'level': level,
      'event': name,
      'source': source,
      'dramaId': dramaId,
      'traceId': traceId,
      'message': message,
    };
    await File(path).writeAsString(
      [
        // 只进详情页看看就走：不保留。
        event('tr-browse', 'trace.detail', 'info', 'ok chapters=1'),
        // 点了播放：保留。
        event('tr-play', 'trace.detail', 'info', 'ok chapters=1', minutes: 1),
        event(
          'tr-play',
          'module.fetch',
          'info',
          'fetchText https://sextb.net/e/nitr-041-rm ok 231ms',
          minutes: 2,
        ),
        event('tr-play', 'trace.resolve', 'info', 'ok', minutes: 3),
        // 详情加载失败：保留。
        event(
          'tr-fail',
          'trace.detail',
          'error',
          'sextb.net HTTP 404',
          minutes: 4,
        ),
        // 没有 traceId 的旧事件：忽略。
        {
          'time': time.toUtc().toIso8601String(),
          'level': 'info',
          'event': 'stream.upstream_status',
          'message': 'ignored',
        },
      ].map(jsonEncode).join('\n'),
    );
    DiaryService.nativeLogPath = path;
    addTearDown(() => DiaryService.nativeLogPath = null);

    await TraceService.refresh();

    expect(TraceService.traces.length, 2);
    // 最新的在前。
    expect(TraceService.traces.first.id, 'tr-fail');
    expect(TraceService.traces.first.played, isFalse);
    expect(TraceService.traces.first.detailFailed, isTrue);
    expect(TraceService.traces.last.id, 'tr-play');
    expect(TraceService.traces.last.played, isTrue);
    expect(TraceService.traces.last.lines.length, 3);
    // dramaId 本身已带站源前缀，标题不能再拼一遍：sextb:nitr-041-rm，不是 sextb:sextb:nitr-041-rm。
    expect(
      TraceService.traces.last.header,
      contains('已播放 · sextb:nitr-041-rm · '),
    );
    expect(TraceService.traces.last.header, isNot(contains('sextb:sextb:')));
    expect(TraceService.traces.last.lines[1].label, '模块');
    expect(TraceService.traces.last.lines[1].text, contains('ok 231ms'));
    expect(TraceService.fullText, contains('详情失败'));
    expect(TraceService.fullText, contains('已播放'));
    expect(TraceService.fullText, isNot(contains('tr-browse')));
  });

  test('keeps at most 5 traces', () async {
    final directory = await Directory.systemTemp.createTemp('trace');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/app.log';
    final time = DateTime(2026, 12, 8, 14, 30, 0);
    final lines = <String>[];
    for (var i = 0; i < 7; i++) {
      lines.add(
        jsonEncode({
          'time': time.add(Duration(minutes: i)).toUtc().toIso8601String(),
          'level': 'info',
          'event': 'trace.resolve',
          'source': 'sextb',
          'dramaId': 'sextb:video-$i',
          'traceId': 'tr-$i',
          'message': 'ok',
        }),
      );
    }
    await File(path).writeAsString(lines.join('\n'));
    DiaryService.nativeLogPath = path;
    addTearDown(() => DiaryService.nativeLogPath = null);

    await TraceService.refresh();

    expect(TraceService.traces.length, 5);
    expect(TraceService.traces.first.id, 'tr-6');
    expect(TraceService.traces.last.id, 'tr-2');
  });
}
