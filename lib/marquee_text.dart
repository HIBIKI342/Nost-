import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 1行に収まらない文字を、折り返さずに横へゆっくり流して、全体を読めるようにする。
/// 収まるときは、中央に静止して表示する。
class MarqueeText extends StatefulWidget {
  const MarqueeText(
    this.text, {
    super.key,
    this.style,
    this.pauseSeconds = 1.5,
    this.pixelsPerSecond = 36,
  });

  final String text;
  final TextStyle? style;

  /// 端で止まっている時間（秒）
  final double pauseSeconds;

  /// 流れる速さ（1秒に進む量）
  final double pixelsPerSecond;

  @override
  State<MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<MarqueeText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctl = AnimationController(vsync: this);
  double _overflow = 0; // はみ出している幅
  double _moveSeconds = 0; // 端から端まで流れる時間（秒）

  @override
  void didUpdateWidget(MarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text || oldWidget.style != widget.style) {
      _overflow = -1; // 次の描画で、設定し直す
      _ctl.stop();
      _ctl.value = 0;
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _configure(double overflow) {
    if ((overflow - _overflow).abs() < 0.5) return;
    _overflow = overflow;
    if (overflow <= 0) {
      _ctl.stop();
      _ctl.value = 0;
      return;
    }
    _moveSeconds = math.max(1.0, overflow / widget.pixelsPerSecond);
    final total = _moveSeconds + 2 * widget.pauseSeconds;
    _ctl.duration = Duration(milliseconds: (total * 1000).round());
    _ctl.value = 0;
    // 行って、戻ってくるを繰り返す（両端で少し止まる）
    _ctl.repeat(reverse: true);
  }

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          maxLines: 1,
          textDirection: TextDirection.ltr,
          textScaler: scaler,
        )..layout();
        final textWidth = painter.width;
        final height = painter.height;
        painter.dispose();
        final overflow = textWidth - constraints.maxWidth;

        // 描画中に状態を変えないよう、描画が終わってから設定する
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _configure(overflow);
        });

        final text = Text(
          widget.text,
          style: style,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.visible,
        );
        if (overflow <= 0) {
          return SizedBox(height: height, child: Center(child: text));
        }
        return SizedBox(
          height: height,
          child: ClipRect(
            child: AnimatedBuilder(
              animation: _ctl,
              builder: (context, child) {
                final totalSeconds = (_ctl.duration?.inMilliseconds ?? 0) / 1000;
                final t = _ctl.value * totalSeconds;
                final progress = _moveSeconds <= 0
                    ? 0.0
                    : ((t - widget.pauseSeconds) / _moveSeconds)
                        .clamp(0.0, 1.0)
                        .toDouble();
                return Transform.translate(
                  offset: Offset(-overflow * progress, 0),
                  child: child,
                );
              },
              child: OverflowBox(
                alignment: Alignment.centerLeft,
                minWidth: 0,
                maxWidth: double.infinity,
                child: text,
              ),
            ),
          ),
        );
      },
    );
  }
}
