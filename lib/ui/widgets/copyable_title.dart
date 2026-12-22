import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_language.dart';

/// 标题点击复制整行并提示；只接点击，长按等其他手势不受影响。
class CopyableTitle extends StatelessWidget {
  const CopyableTitle({
    super.key,
    required this.title,
    required this.style,
    this.maxLines,
  });

  final String title;
  final TextStyle style;
  final int? maxLines;

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: title));
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('标题已复制'))));
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: tr('点击复制标题'),
    child: GestureDetector(
      key: const ValueKey('copyable-title'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _copy(context),
      child: Text(
        title,
        maxLines: maxLines,
        overflow: maxLines == null ? null : TextOverflow.ellipsis,
        style: style,
      ),
    ),
  );
}
