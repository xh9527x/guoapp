import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_language.dart';
import '../../capture_service.dart';
import '../../diary_service.dart';
import '../app_scope.dart';
import '../widgets/focus_ring.dart';
import '../widgets/status_view.dart';

// 抓包（替换播放链追踪）：开关/容量/范围/脱敏、记录列表过滤搜索、
// 详情（头/体、JSON 格式化、复制、只看本组）、导出 zip、清空。
// 手机+桌面；电视端入口不加（关于页隐藏）。
class CaptureView extends StatefulWidget {
  const CaptureView({super.key});

  @override
  State<CaptureView> createState() => _CaptureViewState();
}

class _CaptureViewState extends State<CaptureView> {
  var _settings = const CaptureSettings();
  var _stats = const CaptureStats();
  var _records = const <CaptureRecord>[];
  var _loading = true;
  var _busy = false;
  String? _error;
  var _query = '';
  var _filter = 'all'; // all / fail / action 名
  String? _sourceFilter;
  String? _sessionFilter;
  CaptureRecord? _selected;
  Timer? _searchDebounce;
  final _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    // AppScope.of 不能在 initState 里调（dependOnInheritedWidget），延到首帧后。
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final result = await AppScope.of(
        context,
      ).repository.captureList(query: _query);
      if (!mounted) return;
      setState(() {
        _settings = result.settings;
        _stats = result.stats;
        _records = result.records;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _save(CaptureSettings settings) async {
    setState(() => _settings = settings);
    try {
      final result = await AppScope.of(
        context,
      ).repository.saveCaptureSettings(settings);
      if (!mounted) return;
      setState(() {
        _settings = result.settings;
        _stats = result.stats;
      });
    } catch (error) {
      _snack(error.toString());
      await _refresh();
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  List<CaptureRecord> get _visible => [
    for (final record in _records)
      if ((_filter == 'all' ||
              (_filter == 'fail' ? record.failed : record.action == _filter)) &&
          (_sourceFilter == null || record.source == _sourceFilter) &&
          (_sessionFilter == null || record.sessionId == _sessionFilter))
        record,
  ];

  List<String> get _actions =>
      {for (final record in _records) record.action}.toList()..sort();
  List<String> get _sources =>
      {for (final record in _records) record.source}.toList()..sort();

  Future<void> _openDetail(CaptureRecord meta, bool wide) async {
    try {
      final full = await AppScope.of(context).repository.captureRecord(meta.id);
      if (!mounted) return;
      if (wide) {
        setState(() => _selected = full);
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: AppBar(title: Text(tr('记录详情'))),
            body: CaptureDetail(
              record: full,
              mask: _settings.mask,
              onOnlyGroup: (sessionId) {
                Navigator.of(context).pop();
                setState(() => _sessionFilter = sessionId);
              },
              onExportGroup: (sessionId) {
                Navigator.of(context).pop();
                _export([
                  for (final record in _records)
                    if (record.sessionId == sessionId) record,
                ]);
              },
            ),
          ),
        ),
      );
    } catch (error) {
      _snack(error.toString());
    }
  }

  Future<void> _export(List<CaptureRecord> metas) async {
    if (metas.isEmpty) {
      _snack(tr('没有可导出的记录'));
      return;
    }
    if (!_settings.mask) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('未脱敏导出？')),
          content: Text(tr('脱敏是关的：这个包里有完整的 cookie、token 和签名地址。只发给可信的人。')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('完整导出')),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
    }
    setState(() => _busy = true);
    // 进度弹窗：导出各阶段可见，界面永不假死（2026-12-27 真机卡死）。
    final stage = ValueNotifier<String>(tr('正在读取记录…'));
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          content: Row(
            spacing: 16,
            children: [
              const CircularProgressIndicator(),
              Expanded(
                child: ValueListenableBuilder<String>(
                  valueListenable: stage,
                  builder: (_, text, _) => Text(text),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    try {
      DiaryService.add('[Capture] 导出开始 ${metas.length} 条');
      final repository = AppScope.of(context).repository;
      final full = <CaptureRecord>[];
      for (final meta in metas) {
        full.add(await repository.captureRecord(meta.id));
        stage.value = tr('正在读取记录 {0}/{1}…', [full.length, metas.length]);
      }
      DiaryService.add('[Capture] 记录读取完成，开始打包');
      stage.value = tr('正在打包…');
      final bytes = await buildCaptureZipAsync(full, mask: _settings.mask)
          .timeout(
            const Duration(seconds: 90),
            onTimeout: () => throw TimeoutException(tr('打包超时，已取消导出')),
          );
      DiaryService.add('[Capture] 打包完成 ${bytes.length} 字节，调保存界面');
      stage.value = tr('请选择保存位置…');
      final stamp = DateTime.now()
          .toIso8601String()
          .substring(0, 19)
          .replaceAll(':', '-');
      Uri? saved;
      try {
        saved =
            await FilePicker.saveFile(
              fileName: 'guoapp-capture-$stamp.zip',
              bytes: bytes,
              mimeType: 'application/zip',
            ).timeout(
              const Duration(minutes: 5),
              onTimeout: () => throw TimeoutException(tr('保存界面长时间未响应，已取消导出')),
            );
      } on PlatformException catch (error) {
        if (error.code == 'explorer_not_found') {
          throw StateError(tr('当前设备没有系统文件管理器，无法选择或保存文件'));
        }
        rethrow;
      }
      DiaryService.add('[Capture] 导出结束 saved=${saved != null}');
      if (saved != null) {
        _snack(
          tr('已导出 {0} 条{1}', [full.length, _settings.mask ? tr('（脱敏）') : '']),
        );
      }
    } catch (error) {
      DiaryService.add('[Capture] 导出失败：$error');
      _snack(error.toString());
    } finally {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        setState(() => _busy = false);
      }
      stage.dispose();
    }
  }

  Future<void> _clear() async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('清空抓包记录？')),
        content: Text(tr('全部记录和响应体一起删掉，删了找不回来。还没导出的先导出。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('清空')),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    try {
      await AppScope.of(context).repository.captureClear();
      setState(() {
        _selected = null;
        _sessionFilter = null;
      });
      await _refresh();
    } catch (error) {
      _snack(error.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return StatusView.loading();
    if (_error != null) {
      return StatusView(
        title: tr('抓包记录读取失败'),
        message: _error,
        icon: Icons.error_outline_rounded,
        action: tr('刷新'),
        onAction: _refresh,
      );
    }
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final list = _buildList(context, wide);
    if (!wide || _selected == null) return list;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: list),
        const VerticalDivider(width: 1),
        Expanded(
          child: CaptureDetail(
            record: _selected!,
            mask: _settings.mask,
            onOnlyGroup: (sessionId) =>
                setState(() => _sessionFilter = sessionId),
            onExportGroup: (sessionId) => _export([
              for (final record in _records)
                if (record.sessionId == sessionId) record,
            ]),
          ),
        ),
      ],
    );
  }

  Widget _buildList(BuildContext context, bool wide) {
    final colors = Theme.of(context).colorScheme;
    final visible = _visible;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              _settingsCard(context),
              TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded),
                  hintText: tr('搜索 URL、站源或响应体，如 xhr、mp4、403'),
                  border: const OutlineInputBorder(),
                ),
                onChanged: (value) {
                  _searchDebounce?.cancel();
                  _searchDebounce = Timer(
                    const Duration(milliseconds: 350),
                    () {
                      _query = value.trim();
                      _refresh();
                    },
                  );
                },
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  spacing: 8,
                  children: [
                    _chip(tr('全部'), _filter == 'all', () {
                      setState(() => _filter = 'all');
                    }),
                    _chip(tr('失败'), _filter == 'fail', () {
                      setState(() => _filter = 'fail');
                    }),
                    for (final action in _actions)
                      _chip(action, _filter == action, () {
                        setState(() => _filter = action);
                      }),
                    if (_sources.length > 1)
                      for (final source in _sources)
                        _chip(source, _sourceFilter == source, () {
                          setState(
                            () => _sourceFilter = _sourceFilter == source
                                ? null
                                : source,
                          );
                        }),
                    if (_sessionFilter != null)
                      _chip(tr('退出本组'), true, () {
                        setState(() => _sessionFilter = null);
                      }),
                  ],
                ),
              ),
              // 360dp 下三按钮+条数一行放不下（实测溢出 50px），用 Wrap
              // 让条数折到下一行，宽屏仍一行。
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FocusRing(
                    radius: 999,
                    child: TextButton.icon(
                      onPressed: _busy ? null : () => _export(visible),
                      icon: const Icon(Icons.archive_outlined),
                      label: Text(tr('导出 ZIP')),
                    ),
                  ),
                  FocusRing(
                    radius: 999,
                    child: TextButton.icon(
                      onPressed: _busy ? null : _clear,
                      icon: const Icon(Icons.delete_outline_rounded),
                      label: Text(tr('清空')),
                    ),
                  ),
                  FocusRing(
                    radius: 999,
                    child: TextButton.icon(
                      onPressed: _refresh,
                      icon: const Icon(Icons.refresh_rounded),
                      label: Text(tr('刷新')),
                    ),
                  ),
                  Text(
                    tr('{0} 条', [visible.length]),
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: visible.isEmpty
              ? StatusView(
                  title: _settings.enabled ? tr('暂无抓包记录') : tr('抓包未开启'),
                  message: _settings.enabled
                      ? tr('打开站源列表、详情或播放，请求会出现在这里')
                      : tr('打开开关后，模块的请求与响应会全留档'),
                  icon: Icons.receipt_long_outlined,
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  itemCount: visible.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) =>
                      _recordRow(context, visible[index], wide),
                ),
        ),
      ],
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) => FocusRing(
    radius: 999,
    child: FilterChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      visualDensity: VisualDensity.compact,
    ),
  );

  Widget _settingsCard(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('抓包开关'),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        _settings.enabled
                            ? tr('记录中 · 抓包开启时无痕站源也会记录')
                            : tr('已关闭 · 关时零开销、零记录'),
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        tr('已用 {0} · {1} 条 · 上限 {2} MB', [
                          formatCaptureBytes(_stats.totalBytes),
                          _stats.count,
                          _settings.capacityMb,
                        ]),
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _settings.enabled,
                  onChanged: (value) =>
                      _save(_settings.copyWith(enabled: value)),
                ),
              ],
            ),
            Row(
              children: [
                Text(tr('容量上限')),
                Expanded(
                  child: Slider(
                    value: _settings.capacityMb.toDouble(),
                    min: 20,
                    max: 500,
                    divisions: 48,
                    label: '${_settings.capacityMb} MB',
                    onChanged: (value) => setState(
                      () => _settings = _settings.copyWith(
                        capacityMb: value.round(),
                      ),
                    ),
                    onChangeEnd: (value) =>
                        _save(_settings.copyWith(capacityMb: value.round())),
                  ),
                ),
                Text('${_settings.capacityMb} MB'),
              ],
            ),
            // 范围与脱敏拆两行：一行塞下在窄屏会把脱敏开关挤出右缘
            // （2026-12-21 真机截图）。360dp 算术：页边距 32 + 卡内边距
            // 32，内容宽 296；范围行 标签 56 + 间距 8 + 分段按钮约 200
            // = 264 < 296；脱敏行 标签 28 + 开关 52，Spacer 吸收余量。
            Row(
              spacing: 8,
              children: [
                Text(tr('抓取范围')),
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(value: 'module', label: Text(tr('只模块'))),
                    ButtonSegment(value: 'all', label: Text(tr('全部'))),
                  ],
                  selected: {_settings.scope},
                  onSelectionChanged: (selected) =>
                      _save(_settings.copyWith(scope: selected.first)),
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
            Row(
              spacing: 8,
              children: [
                Text(tr('脱敏')),
                Expanded(
                  child: Text(
                    tr('查看与导出时 cookie/token/签名打码'),
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                Switch(
                  value: _settings.mask,
                  onChanged: (value) => _save(_settings.copyWith(mask: value)),
                ),
              ],
            ),
            Text(
              tr(
                '单条响应体上限 512 KB，超了截断并标记；分片和图片不存体。数据只存本机，不进备份、不上报。抓包开启时无痕站源也会记录。保留方式：容量滚动淘汰最旧 + 手动清空。',
              ),
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _recordRow(BuildContext context, CaptureRecord record, bool wide) {
    final colors = Theme.of(context).colorScheme;
    final statusText = record.error.isNotEmpty && record.status == 0
        ? tr('失败')
        : record.status > 0
        ? '${record.status}'
        : record.note;
    return Material(
      color: _selected?.id == record.id
          ? colors.secondaryContainer
          : colors.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openDetail(record, wide),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 2,
            children: [
              Row(
                spacing: 8,
                children: [
                  Text(
                    _clock(record.time),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      '${record.source} · ${record.action} · ${record.kind}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Text(
                    statusText,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: record.failed ? colors.error : colors.primary,
                    ),
                  ),
                ],
              ),
              Text(
                [
                  if (record.method.isNotEmpty) record.method,
                  CaptureMask.maybeUrl(record.hostPath, _settings.mask),
                ].join(' '),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
              Text(
                [
                  if (record.responseSize > 0)
                    formatCaptureBytes(record.responseSize),
                  if (record.durationMs > 0) '${record.durationMs}ms',
                  if (record.truncated) tr('已截断'),
                  if (record.binary) tr('二进制'),
                  if (record.error.isNotEmpty)
                    CaptureMask.maybeText(record.error, _settings.mask),
                ].join(' · '),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _clock(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}:${time.second.toString().padLeft(2, '0')}';
}

class CaptureDetail extends StatelessWidget {
  const CaptureDetail({
    super.key,
    required this.record,
    required this.mask,
    required this.onOnlyGroup,
    required this.onExportGroup,
  });

  final CaptureRecord record;
  final bool mask;
  final ValueChanged<String> onOnlyGroup;
  final ValueChanged<String> onExportGroup;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final sections = <(String, String)>[
      if (record.requestHeaders.isNotEmpty)
        (tr('请求头'), _headersText(record.requestHeaders)),
      if (record.requestBody.isNotEmpty)
        (
          tr('请求体'),
          prettyCaptureBody(CaptureMask.maybeBody(record.requestBody, mask)),
        ),
      if (record.responseHeaders.isNotEmpty)
        (tr('响应头'), _headersText(record.responseHeaders)),
      if (record.responseBody.isNotEmpty)
        (
          tr('响应体'),
          prettyCaptureBody(CaptureMask.maybeBody(record.responseBody, mask)),
        ),
      if (record.rewrittenBody.isNotEmpty)
        (tr('重写后清单'), CaptureMask.maybeBody(record.rewrittenBody, mask)),
      if (record.detail.isNotEmpty)
        (
          'media',
          prettyCaptureBody(CaptureMask.maybeBody(record.detail, mask)),
        ),
    ];
    return SelectionArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            '${record.source} · ${record.action} · ${record.kind}'
            '${record.note.isEmpty ? '' : ' · ${record.note}'}',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          _meta(
            context,
            tr('时间'),
            record.time.toIso8601String().substring(0, 19),
          ),
          _meta(context, tr('会话'), record.sessionId),
          if (record.method.isNotEmpty || record.url.isNotEmpty)
            _meta(
              context,
              'URL',
              '${record.method} ${CaptureMask.maybeUrl(record.url, mask)}',
            ),
          if (record.finalUrl.isNotEmpty && record.finalUrl != record.url)
            _meta(
              context,
              tr('最终地址'),
              CaptureMask.maybeUrl(record.finalUrl, mask),
            ),
          if (record.status > 0) _meta(context, tr('状态'), '${record.status}'),
          if (record.contentType.isNotEmpty)
            _meta(context, tr('类型'), record.contentType),
          _meta(
            context,
            tr('大小'),
            '${formatCaptureBytes(record.responseSize)}'
            '${record.truncated ? ' · ${tr('已截断（原始大小如上）')}' : ''}'
            '${record.binary ? ' · ${tr('二进制，只记元数据')}' : ''}',
          ),
          if (record.durationMs > 0)
            _meta(context, tr('耗时'), '${record.durationMs}ms'),
          if (record.error.isNotEmpty)
            _meta(context, tr('错误'), CaptureMask.maybeText(record.error, mask)),
          _meta(
            context,
            tr('脱敏'),
            mask ? tr('脱敏已开 · 查看与导出都打码') : tr('脱敏已关 · 显示原文'),
          ),
          const SizedBox(height: 8),
          Row(
            spacing: 8,
            children: [
              FocusRing(
                radius: 999,
                child: TextButton.icon(
                  onPressed: () => onOnlyGroup(record.sessionId),
                  icon: const Icon(Icons.group_work_outlined),
                  label: Text(tr('只看本组')),
                ),
              ),
              FocusRing(
                radius: 999,
                child: TextButton.icon(
                  onPressed: () => onExportGroup(record.sessionId),
                  icon: const Icon(Icons.archive_outlined),
                  label: Text(tr('导出这一组 ZIP')),
                ),
              ),
            ],
          ),
          for (final (title, body) in sections) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                FocusRing(
                  radius: 999,
                  child: TextButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: body));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(mask ? tr('已复制（脱敏版）') : tr('已复制')),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: Text(tr('复制')),
                  ),
                ),
              ],
            ),
            Material(
              color: colors.surfaceContainer,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  body,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ),
            ),
          ],
          if (sections.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                tr('这条只有元数据，没有头和体'),
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }

  Widget _meta(BuildContext context, String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
      ],
    ),
  );

  String _headersText(Map<String, List<String>> headers) =>
      CaptureMask.maybeHeaders(headers, mask).entries
          .map((entry) => '${entry.key}: ${entry.value.join(', ')}')
          .join('\n');
}
