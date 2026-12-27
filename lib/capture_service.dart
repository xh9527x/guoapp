import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

// 抓包（2026-12-21 替换播放链追踪）：核心记录模块请求/响应全文，这里是
// 数据模型、脱敏与导出 zip 的纯逻辑，与 UI 解耦。落盘原文，脱敏只在
// 查看/导出时生效：字段名和结构保留，cookie/token/签名参数/IP 的值打码。

class CaptureSettings {
  const CaptureSettings({
    this.enabled = false,
    this.capacityMb = 100,
    this.scope = 'module',
    this.mask = true,
  });

  final bool enabled;
  final int capacityMb;
  final String scope; // module=只模块站源 all=含内置站源
  final bool mask;

  bool get allSources => scope == 'all';

  CaptureSettings copyWith({
    bool? enabled,
    int? capacityMb,
    String? scope,
    bool? mask,
  }) => CaptureSettings(
    enabled: enabled ?? this.enabled,
    capacityMb: capacityMb ?? this.capacityMb,
    scope: scope ?? this.scope,
    mask: mask ?? this.mask,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'capacityMb': capacityMb,
    'scope': scope,
    'mask': mask,
  };

  factory CaptureSettings.fromJson(Map<String, dynamic> json) =>
      CaptureSettings(
        enabled: json['enabled'] == true,
        capacityMb: (json['capacityMb'] as num?)?.toInt() ?? 100,
        scope: json['scope'] as String? ?? 'module',
        mask: json['mask'] != false,
      );
}

class CaptureStats {
  const CaptureStats({this.count = 0, this.totalBytes = 0});

  final int count;
  final int totalBytes;

  factory CaptureStats.fromJson(Map<String, dynamic>? json) => CaptureStats(
    count: (json?['count'] as num?)?.toInt() ?? 0,
    totalBytes: (json?['totalBytes'] as num?)?.toInt() ?? 0,
  );
}

class CaptureRecord {
  const CaptureRecord({
    required this.id,
    required this.time,
    required this.sessionId,
    required this.source,
    required this.action,
    required this.kind,
    this.method = '',
    this.url = '',
    this.finalUrl = '',
    this.requestHeaders = const {},
    this.requestBody = '',
    this.requestSize = 0,
    this.status = 0,
    this.responseHeaders = const {},
    this.responseBody = '',
    this.responseSize = 0,
    this.contentType = '',
    this.truncated = false,
    this.binary = false,
    this.rewrittenBody = '',
    this.detail = '',
    this.note = '',
    this.error = '',
    this.durationMs = 0,
  });

  final String id;
  final DateTime time;
  final String sessionId;
  final String source;
  final String action;
  final String kind;
  final String method;
  final String url;
  final String finalUrl;
  final Map<String, List<String>> requestHeaders;
  final String requestBody;
  final int requestSize;
  final int status;
  final Map<String, List<String>> responseHeaders;
  final String responseBody;
  final int responseSize;
  final String contentType;
  final bool truncated;
  final bool binary;
  final String rewrittenBody;
  final String detail;
  final String note;
  final String error;
  final int durationMs;

  bool get failed =>
      error.isNotEmpty || status >= 400 || (status == 0 && kind != 'resolve');

  String get hostPath {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    return '${uri.host}${uri.path}';
  }

  factory CaptureRecord.fromJson(Map<String, dynamic> json) {
    Map<String, List<String>> headers(Object? raw) => {
      for (final entry in (raw as Map<String, dynamic>? ?? {}).entries)
        entry.key: [
          for (final value in (entry.value as List? ?? const []))
            value.toString(),
        ],
    };
    return CaptureRecord(
      id: json['id'] as String? ?? '',
      time:
          DateTime.tryParse(json['time'] as String? ?? '')?.toLocal() ??
          DateTime.now(),
      sessionId: json['sessionId'] as String? ?? '',
      source: json['source'] as String? ?? '',
      action: json['action'] as String? ?? '',
      kind: json['kind'] as String? ?? '',
      method: json['method'] as String? ?? '',
      url: json['url'] as String? ?? '',
      finalUrl: json['finalUrl'] as String? ?? '',
      requestHeaders: headers(json['requestHeaders']),
      requestBody: json['requestBody'] as String? ?? '',
      requestSize: (json['requestSize'] as num?)?.toInt() ?? 0,
      status: (json['status'] as num?)?.toInt() ?? 0,
      responseHeaders: headers(json['responseHeaders']),
      responseBody: json['responseBody'] as String? ?? '',
      responseSize: (json['responseSize'] as num?)?.toInt() ?? 0,
      contentType: json['contentType'] as String? ?? '',
      truncated: json['truncated'] == true,
      binary: json['binary'] == true,
      rewrittenBody: json['rewrittenBody'] as String? ?? '',
      detail: json['detail'] as String? ?? '',
      note: json['note'] as String? ?? '',
      error: json['error'] as String? ?? '',
      durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson({required bool mask, String? bodyFile}) => {
    'id': id,
    'time': time.toUtc().toIso8601String(),
    'sessionId': sessionId,
    'source': source,
    'action': action,
    'kind': kind,
    if (method.isNotEmpty) 'method': method,
    if (url.isNotEmpty) 'url': CaptureMask.maybeUrl(url, mask),
    if (finalUrl.isNotEmpty) 'finalUrl': CaptureMask.maybeUrl(finalUrl, mask),
    if (requestHeaders.isNotEmpty)
      'requestHeaders': CaptureMask.maybeHeaders(requestHeaders, mask),
    if (requestBody.isNotEmpty)
      'requestBody': CaptureMask.maybeBody(requestBody, mask),
    if (requestSize > 0) 'requestSize': requestSize,
    if (status > 0) 'status': status,
    if (responseHeaders.isNotEmpty)
      'responseHeaders': CaptureMask.maybeHeaders(responseHeaders, mask),
    'bodyFile': ?bodyFile,
    if (responseSize > 0) 'responseSize': responseSize,
    if (contentType.isNotEmpty) 'contentType': contentType,
    if (truncated) 'truncated': true,
    if (binary) 'binary': true,
    if (rewrittenBody.isNotEmpty)
      'rewrittenBody': CaptureMask.maybeBody(rewrittenBody, mask),
    if (detail.isNotEmpty) 'detail': CaptureMask.maybeBody(detail, mask),
    if (note.isNotEmpty) 'note': CaptureMask.maybeText(note, mask),
    if (error.isNotEmpty) 'error': CaptureMask.maybeText(error, mask),
    'durationMs': durationMs,
  };
}

// 脱敏：字段名保留，值打码。范围：cookie/authorization 等敏感头、URL 与
// 表单/JSON 里的 token/签名类参数、IP 地址。
class CaptureMask {
  static const masked = '•••';

  static final _sensitiveName = RegExp(
    r'(token|cookie|auth|sign|signature|secret|password|passwd|session|credential|api[-_]?key|access[-_]?key|hash|ticket|nonce|salt|sid|uid|user[-_]?id|device[-_]?id|imei|mac|ip$|client[-_]?ip|remote[-_]?addr)',
    caseSensitive: false,
  );
  static final _ip = RegExp(r'\b(?:\d{1,3}\.){3}\d{1,3}\b');
  // 名长上限 64：无上限时压缩 HTML 里的长串会让敏感名正则二次扫描。
  static final _pair = RegExp(r'([A-Za-z0-9_\-\[\].]{1,64})=([^&\s;"<>]+)');
  // 正文里的 cookie 上下文：Cookie:/Set-Cookie: 头行、document.cookie 赋值。
  // 这类上下文里所有 pair 的值都是 cookie 值，通用名（theme/lang/ac…）
  // 也要打码，不能只靠敏感名匹配。
  static final _cookieContext = RegExp(
    r'''(set-cookie|cookie)(["']?\s*[:=]\s*["']?)([^\n\r"'<>]+)''',
    caseSensitive: false,
  );
  static final _bearer = RegExp(
    r'\b(Bearer|Basic)\s+[A-Za-z0-9._\-+/=]+',
    caseSensitive: false,
  );

  static bool sensitiveName(String name) =>
      name.length <= 64 && _sensitiveName.hasMatch(name);

  static String maybeText(String text, bool mask) =>
      mask ? maskText(text) : text;
  static String maybeUrl(String url, bool mask) => mask ? maskUrl(url) : url;
  static String maybeBody(String body, bool mask) =>
      mask ? maskBody(body) : body;
  static Map<String, List<String>> maybeHeaders(
    Map<String, List<String>> headers,
    bool mask,
  ) => mask ? maskHeaders(headers) : headers;

  static String maskCookieContexts(String text) =>
      text.replaceAllMapped(_cookieContext, (match) {
        // 值尾巴可能带 HTML/JS 标点，只打码 cookie 段本身。
        final raw = match.group(3)!;
        final trimmed = raw.trimRight();
        final suffix = raw.substring(trimmed.length);
        return '${match.group(1)}${match.group(2)}'
            '${maskCookieValue(trimmed)}$suffix';
      });

  static String maskText(String text) => maskPairs(
    maskCookieContexts(
      text,
    ).replaceAllMapped(_bearer, (match) => '${match.group(1)} $masked'),
  ).replaceAll(_ip, masked);

  static String maskUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return maskPairs(maskText(url));
    final query = uri.queryParametersAll;
    if (query.isEmpty) return maskText(url);
    final maskedQuery = {
      for (final entry in query.entries)
        entry.key: [
          for (final value in entry.value)
            sensitiveName(entry.key) ? masked : value,
        ],
    };
    return maskText(
      uri
          .replace(queryParameters: maskedQuery)
          .toString()
          .replaceAll('%E2%80%A2', '•'),
    );
  }

  static Map<String, List<String>> maskHeaders(
    Map<String, List<String>> headers,
  ) => {
    for (final entry in headers.entries)
      entry.key: [
        for (final value in entry.value)
          sensitiveName(entry.key) ||
                  entry.key.toLowerCase() == 'set-cookie' ||
                  entry.key.toLowerCase() == 'cookie'
              ? maskCookieValue(value)
              : maskText(value),
      ],
  };

  // cookie 头保留字段名：a=•••; b=•••
  static String maskCookieValue(String value) {
    if (!value.contains('=')) return masked;
    return value
        .split(';')
        .map((part) {
          final index = part.indexOf('=');
          if (index <= 0) return part.trim();
          return '${part.substring(0, index).trim()}=$masked';
        })
        .join('; ');
  }

  static String maskPairs(String text) => text.replaceAllMapped(
    _pair,
    (match) => sensitiveName(match.group(1)!)
        ? '${match.group(1)}=$masked'
        : match.group(0)!,
  );

  static String maskBody(String body) {
    final trimmed = body.trimLeft();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        final decoded = jsonDecode(body);
        return const JsonEncoder.withIndent('  ').convert(_maskJson(decoded));
      } catch (_) {
        // 不是合法 JSON 就按文本打码。
      }
    }
    return maskText(body);
  }

  static Object? _maskJson(Object? value) {
    if (value is Map) {
      return {
        for (final entry in value.entries)
          entry.key.toString(): sensitiveName(entry.key.toString())
              ? masked
              : _maskJson(entry.value),
      };
    }
    if (value is List) return [for (final item in value) _maskJson(item)];
    if (value is String) return maskText(maskUrlInText(value));
    return value;
  }

  static String maskUrlInText(String text) {
    if (text.startsWith('http://') || text.startsWith('https://')) {
      return maskUrl(text);
    }
    return maskText(text);
  }
}

// JSON 响应体格式化（详情页用）；不是 JSON 原样返回。
String prettyCaptureBody(String body) {
  final trimmed = body.trimLeft();
  if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) return body;
  try {
    return const JsonEncoder.withIndent('  ').convert(jsonDecode(body));
  } catch (_) {
    return body;
  }
}

String formatCaptureBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}

// 导出 zip：index.json + bodies/<id>.txt（每条响应体独立文件，拿到当夹具）。
// 手写 store（不压缩）zip，避免新增依赖；响应体多为文本，体积可控。
// 打包+脱敏移出界面线程：12 条 2.6MB 在 UI 线程同步跑会整机假死
// （2026-12-27 真机）。记录是纯数据，可跨 isolate 传。
Future<Uint8List> buildCaptureZipAsync(
  List<CaptureRecord> records, {
  required bool mask,
}) => Isolate.run(() => buildCaptureZip(records, mask: mask));

Uint8List buildCaptureZip(List<CaptureRecord> records, {required bool mask}) {
  final files = <(String, List<int>)>[];
  final index = <Map<String, dynamic>>[];
  for (final record in records) {
    String? bodyFile;
    if (record.responseBody.isNotEmpty) {
      bodyFile = 'bodies/${record.id}.txt';
      files.add((
        bodyFile,
        utf8.encode(CaptureMask.maybeBody(record.responseBody, mask)),
      ));
    }
    index.add(record.toJson(mask: mask, bodyFile: bodyFile));
  }
  final indexJson = const JsonEncoder.withIndent('  ').convert({
    'exportedAt': DateTime.now().toUtc().toIso8601String(),
    'masked': mask,
    'count': records.length,
    'records': index,
  });
  return zipStore([('index.json', utf8.encode(indexJson)), ...files]);
}

Uint8List zipStore(List<(String, List<int>)> files) {
  final output = BytesBuilder();
  final central = BytesBuilder();
  final now = DateTime.now();
  final dosTime = (now.hour << 11) | (now.minute << 5) | (now.second ~/ 2);
  final dosDate = ((now.year - 1980) << 9) | (now.month << 5) | now.day;
  for (final (name, data) in files) {
    final nameBytes = utf8.encode(name);
    final crc = crc32(data);
    final offset = output.length;
    void local(List<int> bytes) => output.add(bytes);
    local(_u32(0x04034b50));
    local(_u16(20)); // version needed
    local(_u16(0x0800)); // UTF-8 flag
    local(_u16(0)); // store
    local(_u16(dosTime));
    local(_u16(dosDate));
    local(_u32(crc));
    local(_u32(data.length));
    local(_u32(data.length));
    local(_u16(nameBytes.length));
    local(_u16(0));
    local(nameBytes);
    local(data);

    void entry(List<int> bytes) => central.add(bytes);
    entry(_u32(0x02014b50));
    entry(_u16(20));
    entry(_u16(20));
    entry(_u16(0x0800));
    entry(_u16(0));
    entry(_u16(dosTime));
    entry(_u16(dosDate));
    entry(_u32(crc));
    entry(_u32(data.length));
    entry(_u32(data.length));
    entry(_u16(nameBytes.length));
    entry(_u16(0)); // extra
    entry(_u16(0)); // comment
    entry(_u16(0)); // disk
    entry(_u16(0)); // internal attrs
    entry(_u32(0)); // external attrs
    entry(_u32(offset));
    entry(nameBytes);
  }
  final centralBytes = central.takeBytes();
  final centralOffset = output.length;
  output.add(centralBytes);
  output.add(_u32(0x06054b50));
  output.add(_u16(0));
  output.add(_u16(0));
  output.add(_u16(files.length));
  output.add(_u16(files.length));
  output.add(_u32(centralBytes.length));
  output.add(_u32(centralOffset));
  output.add(_u16(0)); // comment length
  return output.takeBytes();
}

List<int> _u16(int value) => [value & 0xff, (value >> 8) & 0xff];
List<int> _u32(int value) => [
  value & 0xff,
  (value >> 8) & 0xff,
  (value >> 16) & 0xff,
  (value >> 24) & 0xff,
];

final _crcTable = () {
  final table = List<int>.filled(256, 0);
  for (var i = 0; i < 256; i++) {
    var crc = i;
    for (var bit = 0; bit < 8; bit++) {
      crc = crc & 1 != 0 ? 0xedb88320 ^ (crc >> 1) : crc >> 1;
    }
    table[i] = crc;
  }
  return table;
}();

int crc32(List<int> data) {
  var crc = 0xffffffff;
  for (final byte in data) {
    crc = _crcTable[(crc ^ byte) & 0xff] ^ (crc >> 8);
  }
  return crc ^ 0xffffffff;
}
