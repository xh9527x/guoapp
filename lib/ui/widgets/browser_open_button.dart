import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app_language.dart';
import 'focus_ring.dart';

/// 用系统浏览器打开原站页面；打不开时复制链接并提示。
Future<void> openInBrowser(BuildContext context, String url) async {
  final opened = await launchUrl(
    Uri.parse(url),
    mode: LaunchMode.externalApplication,
  ).catchError((_) => false);
  if (opened || !context.mounted) return;
  await Clipboard.setData(ClipboardData(text: url));
  if (context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(tr('无法打开浏览器，链接已复制'))));
  }
}

/// 完整按钮（图标+「浏览器打开」），与追剧胶囊同高同圆角。
class BrowserOpenPill extends StatelessWidget {
  const BrowserOpenPill({super.key, required this.url, this.height = 40});
  final String url;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return FocusRing(
      radius: height / 2,
      child: FilledButton.tonalIcon(
        key: const ValueKey('browser-open'),
        onPressed: () => openInBrowser(context, url),
        style: FilledButton.styleFrom(
          minimumSize: Size(0, height),
          padding: EdgeInsets.fromLTRB(height / 4, 0, height * 0.35, 0),
          backgroundColor: colors.surfaceContainerHighest,
          foregroundColor: colors.onSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(height / 2),
          ),
          iconSize: height * 0.45,
          textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
            fontSize: height >= 44 ? 15 : 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        icon: const Icon(Icons.open_in_new_rounded),
        label: Text(tr('浏览器打开')),
      ),
    );
  }
}

/// 只图标版（简介/选集用）。
class BrowserOpenIcon extends StatelessWidget {
  const BrowserOpenIcon({
    super.key,
    required this.url,
    this.color,
    this.extent = 44,
  });
  final String url;
  final Color? color;
  final double extent;

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('browser-open'),
    tooltip: tr('浏览器打开'),
    onPressed: () => openInBrowser(context, url),
    style: IconButton.styleFrom(fixedSize: Size.square(extent)),
    icon: Icon(Icons.open_in_new_rounded, color: color),
  );
}
