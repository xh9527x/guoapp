import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_language.dart';
import '../../trace_service.dart';
import '../widgets/focus_ring.dart';
import '../widgets/status_view.dart';

final _failure = RegExp('err|fail|exception|异常|失败', caseSensitive: false);

class TraceView extends StatefulWidget {
  const TraceView({super.key});

  @override
  State<TraceView> createState() => _TraceViewState();
}

class _TraceViewState extends State<TraceView> {
  @override
  void initState() {
    super.initState();
    TraceService.refresh().whenComplete(() {
      if (mounted) setState(() {});
    });
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: TraceService.fullText));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('追踪已复制'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final traces = TraceService.traces;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Row(
            spacing: 8,
            children: [
              FocusRing(
                radius: 999,
                child: TextButton.icon(
                  onPressed: _copy,
                  icon: const Icon(Icons.copy_rounded),
                  label: Text(tr('复制全部')),
                ),
              ),
              FocusRing(
                radius: 999,
                child: TextButton.icon(
                  onPressed: () => TraceService.refresh().whenComplete(() {
                    if (mounted) setState(() {});
                  }),
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(tr('刷新')),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: traces.isEmpty
              ? StatusView(
                  title: tr('暂无追踪记录'),
                  icon: Icons.receipt_long_outlined,
                )
              : Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: SelectionArea(
                    child: ListView.separated(
                      padding: EdgeInsets.zero,
                      itemCount: traces.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, index) {
                        final trace = traces[index];
                        return Material(
                          color: colors.surfaceContainer,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  trace.header,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: trace.played
                                        ? colors.onSurface
                                        : colors.error,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                for (final line in trace.lines)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 2,
                                    ),
                                    child: Text(
                                      line.display,
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 12,
                                        color:
                                            line.error ||
                                                _failure.hasMatch(line.text)
                                            ? colors.error
                                            : colors.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}
