import 'package:flutter/material.dart';

/// 超长时可手动横向拖动的单行标题；放得下时就是普通单行文本。
/// 拖动只在标题行内：横向拖动滚标题，纵向滑动仍归外层列表，
/// 点按仍归卡片的 onTap。两端有渐隐提示可拖动，滚到头时该侧渐隐消失。
class DraggableTitleText extends StatefulWidget {
  const DraggableTitleText(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<DraggableTitleText> createState() => _DraggableTitleTextState();
}

class _DraggableTitleTextState extends State<DraggableTitleText> {
  static const _fadeWidth = 20.0;
  final _controller = ScrollController();
  double? _textWidth;
  double _maxWidth = 0;
  bool _atStart = true;
  bool _atEnd = false;

  bool get _overflows =>
      _textWidth != null && _maxWidth > 0 && _textWidth! > _maxWidth;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_controller.hasClients) return;
    final atStart = _controller.offset <= 0;
    final atEnd = _controller.offset >= _controller.position.maxScrollExtent;
    if (atStart != _atStart || atEnd != _atEnd) {
      setState(() {
        _atStart = atStart;
        _atEnd = atEnd;
      });
    }
  }

  @override
  void didUpdateWidget(covariant DraggableTitleText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text || oldWidget.style != widget.style) {
      _textWidth = null;
      _atStart = true;
      _atEnd = false;
      if (_controller.hasClients) _controller.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _measure(double maxWidth) {
    if (!maxWidth.isFinite || maxWidth <= 0) return;
    _maxWidth = maxWidth;
    final width = TextPainter(
      text: TextSpan(text: widget.text, style: widget.style),
      maxLines: 1,
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: double.infinity);
    final textWidth = width.width;
    if (textWidth == _textWidth) return;
    setState(() => _textWidth = textWidth);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _measure(constraints.maxWidth),
      );
      if (!_overflows) {
        return Text(
          widget.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: widget.style,
        );
      }
      return ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) {
          final f = (_fadeWidth / bounds.width).clamp(0.0, 0.5);
          return LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            stops: [0, f, 1 - f, 1],
            colors: [
              _atStart ? Colors.white : Colors.transparent,
              Colors.white,
              Colors.white,
              _atEnd ? Colors.white : Colors.transparent,
            ],
          ).createShader(bounds);
        },
        child: SingleChildScrollView(
          controller: _controller,
          scrollDirection: Axis.horizontal,
          child: Text(widget.text, maxLines: 1, style: widget.style),
        ),
      );
    },
  );
}
