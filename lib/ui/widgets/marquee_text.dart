import 'package:flutter/material.dart';

import '../theme/motion.dart';

/// 超长时横向滚动的单行标题；放得下时就是普通单行文本。
/// 滚动是首尾停顿的无缝循环（文案复制一份，位移一个文案宽度后回到起点）。
/// 系统开了减弱动效时不滚动，改省略号。
class MarqueeText extends StatefulWidget {
  const MarqueeText(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<MarqueeText>
    with SingleTickerProviderStateMixin {
  static const _gap = 48.0;
  static const _speed = 40.0; // px/s
  late final _controller = AnimationController(vsync: this);
  double? _textWidth;
  double _maxWidth = 0;

  bool get _overflows =>
      _textWidth != null && _maxWidth > 0 && _textWidth! > _maxWidth;

  @override
  void didUpdateWidget(covariant MarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text || oldWidget.style != widget.style) {
      _textWidth = null;
      _controller.stop();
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
    _restart();
  }

  void _restart() {
    _controller.stop();
    if (!_overflows || Motion.reduced(context)) return;
    final distance = _textWidth! + _gap;
    final scrollMs = (distance / _speed * 1000).round().clamp(2000, 10000);
    _controller.duration = Duration(milliseconds: 1200 + scrollMs + 1200);
    _controller.repeat();
  }

  Animation<double> get _offset {
    final distance = _textWidth! + _gap;
    final total = _controller.duration!.inMilliseconds.toDouble();
    final hold = 1200 / total;
    final scroll = 1 - hold * 2;
    return TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween<double>(0), weight: hold),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0, end: -distance),
        weight: scroll,
      ),
      TweenSequenceItem(tween: ConstantTween<double>(-distance), weight: hold),
    ]).animate(_controller);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _measure(constraints.maxWidth),
      );
      if (!_overflows || Motion.reduced(context)) {
        return Text(
          widget.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: widget.style,
        );
      }
      final text = Text(widget.text, maxLines: 1, style: widget.style);
      return ClipRect(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => Transform.translate(
            offset: Offset(_offset.value, 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(width: _textWidth, child: text),
                const SizedBox(width: _gap),
                SizedBox(width: _textWidth, child: text),
              ],
            ),
          ),
        ),
      );
    },
  );
}
