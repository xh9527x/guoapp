import 'dart:convert';
import 'dart:io';

import 'diary_service.dart';

// 播放链追踪：从详情页进 → 点播放 → 取地址的整条链。
// 核心（Go）把带 traceId 的诊断事件写进 logs/app.log；这里读出来按 traceId 分组，
// 只留点过播放、或详情加载失败的 trace，最近 5 条。列表不记，所以这里没有列表的记录。
class PlayTraceLine {
  const PlayTraceLine({
    required this.time,
    required this.label,
    required this.text,
    required this.error,
  });

  final DateTime time;
  final String label;
  final String text;
  final bool error;

  String get display => '[${_clock(time)}] [$label] $text';
}

class PlayTrace {
  const PlayTrace({
    required this.id,
    required this.startedAt,
    required this.source,
    required this.dramaId,
    required this.played,
    required this.detailFailed,
    required this.lines,
  });

  final String id;
  final DateTime startedAt;
  final String source;
  final String dramaId;
  final bool played;
  final bool detailFailed;
  final List<PlayTraceLine> lines;

  String get outcome => played ? '已播放' : '详情失败';

  // dramaId 本来就是 source:sourceId 的形式（ProviderDramaID），再拼 source 会重复。
  String get header {
    final who = source.isEmpty || dramaId.startsWith('$source:')
        ? dramaId
        : '$source:$dramaId';
    return '$outcome · $who · ${_clock(startedAt)}';
  }
}

class TraceService {
  static List<PlayTrace> traces = const [];
  static const int maxTraces = 5;
  static const int _tailBytes = 512 * 1024;

  static Future<void> refresh() async {
    final path = DiaryService.nativeLogPath;
    if (path == null) {
      traces = const [];
      return;
    }
    final groups = <String, _Group>{};
    final order = <String>[];
    for (final name in ['$path.1', path]) {
      RandomAccessFile? file;
      try {
        file = await File(name).open();
        final size = await file.length();
        final start = size > _tailBytes ? size - _tailBytes : 0;
        await file.setPosition(start);
        final text = utf8.decode(
          await file.read(size - start),
          allowMalformed: true,
        );
        for (final line in text.split('\n').skip(start > 0 ? 1 : 0)) {
          if (line.isEmpty) continue;
          try {
            final event = jsonDecode(line) as Map<String, dynamic>;
            final traceId = event['traceId'] as String?;
            if (traceId == null || traceId.isEmpty) continue;
            final group = groups.putIfAbsent(traceId, () {
              order.add(traceId);
              return _Group();
            });
            group.add(event);
          } catch (_) {}
        }
      } on FileSystemException {
        continue;
      } finally {
        await file?.close();
      }
    }
    final kept = <PlayTrace>[];
    for (final id in order) {
      final trace = groups[id]!.build(id);
      if (trace != null) kept.add(trace);
    }
    kept.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    traces = kept.take(maxTraces).toList();
  }

  static String get fullText => traces
      .map(
        (trace) => [
          trace.header,
          ...trace.lines.map((line) => line.display),
        ].join('\n'),
      )
      .join('\n\n');
}

class _Group {
  final _lines = <PlayTraceLine>[];
  var _played = false;
  var _detailFailed = false;
  DateTime? _startedAt;
  var _source = '';
  var _dramaId = '';

  void add(Map<String, dynamic> event) {
    final name = event['event'] as String? ?? '';
    final level = event['level'] as String? ?? '';
    DateTime time;
    try {
      time = DateTime.parse(event['time'] as String).toLocal();
    } catch (_) {
      return;
    }
    _startedAt ??= time;
    _source = event['source'] as String? ?? _source;
    _dramaId = event['dramaId'] as String? ?? _dramaId;
    if (name == 'trace.resolve') _played = true;
    if (name == 'trace.detail' && level == 'error') _detailFailed = true;
    _lines.add(
      PlayTraceLine(
        time: time,
        label: _label(name),
        text: event['message'] as String? ?? '',
        error: level == 'error',
      ),
    );
  }

  // 没点过播放、详情也没失败的 trace（只进详情页看看就走）不保留。
  PlayTrace? build(String id) {
    if (!_played && !_detailFailed) return null;
    return PlayTrace(
      id: id,
      startedAt: _startedAt ?? DateTime.now(),
      source: _source,
      dramaId: _dramaId,
      played: _played,
      detailFailed: _detailFailed,
      lines: List.unmodifiable(_lines),
    );
  }

  static String _label(String event) => switch (event) {
    'trace.detail' => '详情',
    'trace.resolve' => '播放',
    'module.fetch' => '模块',
    'module' => '模块日志',
    _ => event,
  };
}

String _clock(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}:${time.second.toString().padLeft(2, '0')}.${time.millisecond ~/ 100}';
