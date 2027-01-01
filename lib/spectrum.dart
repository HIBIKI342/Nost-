import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// 表示の種類（棒グラフ／波形／なし）
enum VisualizerStyle { bars, wave, none }

/// 波形を作る正弦波の成分：(波の細かさ, 大きさ, 動く速さ, 位相)
const List<(double, double, double, double)> _waveComponents = [
  (1.6, 0.55, 1.3, 0.0),
  (3.1, 0.30, -2.1, 1.7),
  (5.7, 0.22, 3.0, 0.6),
  (11.3, 0.12, -4.4, 2.4),
  (23.0, 0.06, 6.0, 4.0),
];

/// 飾りのビジュアライザー。
/// 実際の音は解析しておらず、音とは連動しない。再生中だけ動き、停止・一時停止すると静かに収まる。
class SpectrumView extends StatefulWidget {
  const SpectrumView({
    super.key,
    required this.playing,
    this.style = VisualizerStyle.wave,
    this.color = const Color(0x80FFFFFF), // 半透明の白
  });

  final bool playing;
  final VisualizerStyle style;
  final Color color;

  @override
  State<SpectrumView> createState() => _SpectrumViewState();
}

/// 描画に使う値（変わるたびに通知して、描画だけをやり直す）
class _VisualData extends ChangeNotifier {
  static const int bars = 64;

  final List<double> levels = List<double>.filled(bars, 0.03); // 棒グラフ用
  double t = 0; // 経過時間（秒）
  double energy = 0; // 波形の大きさ（0〜1）
  double phase = 0; // 波が進んだ量（勢いが強いほど速く進む）

  void notify() => notifyListeners();
}

class _SpectrumViewState extends State<SpectrumView>
    with SingleTickerProviderStateMixin {
  static const double _rest = 0.03; // 棒グラフで、止まっているときの高さ（割合）

  late final Ticker _ticker;
  final _VisualData _data = _VisualData();

  // 棒ごとの揺れ方（毎回同じになるよう、固定のシードで作る）
  late final List<double> _f1;
  late final List<double> _f2;
  late final List<double> _p1;
  late final List<double> _p2;
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    final rnd = math.Random(7);
    const n = _VisualData.bars;
    _f1 = List.generate(n, (_) => 2.0 + rnd.nextDouble() * 5.0);
    _f2 = List.generate(n, (_) => 5.0 + rnd.nextDouble() * 9.0);
    _p1 = List.generate(n, (_) => rnd.nextDouble() * math.pi * 2);
    _p2 = List.generate(n, (_) => rnd.nextDouble() * math.pi * 2);
    _ticker = createTicker(_onTick);
    if (widget.playing) _ticker.start();
  }

  @override
  void didUpdateWidget(SpectrumView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playing && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _data.dispose();
    super.dispose();
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    _data.t += dt;
    final t = _data.t;
    final playing = widget.playing;
    // ゆっくりした「拍」のようなうねり（毎秒2回ほど）
    final beat = math.pow(math.max(0.0, math.sin(t * 2 * math.pi * 2.0)), 3).toDouble();
    var settled = true;

    // 棒グラフ：棒ごとの目標の高さへ、素早く上がり、ゆっくり下がる
    for (var i = 0; i < _VisualData.bars; i++) {
      var target = _rest;
      if (playing) {
        final x = i / (_VisualData.bars - 1);
        // 低い音（左側）ほど大きく、高い音（右側）ほど小さくする
        final envelope = 0.25 + 0.75 * math.pow(1 - x, 1.6).toDouble();
        final wave = 0.6 * math.sin(t * _f1[i] + _p1[i]) + 0.4 * math.sin(t * _f2[i] + _p2[i]);
        final n = 0.5 + 0.5 * wave;
        target = (envelope * (0.25 + 0.75 * n) * (0.65 + 0.35 * beat))
            .clamp(_rest, 1.0)
            .toDouble();
      }
      final cur = _data.levels[i];
      final rate = target > cur ? 0.35 : 0.10;
      final k = 1 - math.pow(1 - rate, dt * 60).toDouble();
      final next = cur + (target - cur) * k;
      _data.levels[i] = next;
      if (!playing && (next - _rest).abs() > 0.002) settled = false;
    }

    // 波形：拍ごとに強く弾み、拍のあいだと数秒ごとの「間」で静まる、メリハリのある動き
    const bpm = 120.0; // 飾りなので、拍の速さは固定
    final beats = t * bpm / 60.0;
    final beatPhase = beats - beats.floorToDouble(); // 拍の中での進み具合（0〜1）
    const accents = [1.0, 0.45, 0.75, 0.45]; // 4拍のうち、1拍目を最も強く
    final kick = math.exp(-beatPhase * 5.5) * accents[beats.floor() % 4];
    final phrase = 0.5 + 0.5 * math.sin(t * 0.55); // 数秒ごとの強弱
    final energyTarget = playing
        ? (0.12 + 0.30 * phrase + 0.58 * kick).clamp(0.0, 1.0).toDouble()
        : 0.0;
    // 拍の頭では一気に跳ね上がり、そのあと素早く静まる
    final energyRate = energyTarget > _data.energy ? 0.70 : 0.09;
    final ek = 1 - math.pow(1 - energyRate, dt * 60).toDouble();
    _data.energy += (energyTarget - _data.energy) * ek;
    _data.phase += dt * (0.7 + 1.0 * _data.energy);
    if (!playing && _data.energy > 0.003) settled = false;

    _data.notify();
    // 止まっていて、動きが収まりきったら、アニメーションを止めて負荷を無くす
    if (!playing && settled) _ticker.stop();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.style == VisualizerStyle.none) return const SizedBox.shrink();
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: _VisualPainter(_data, widget.style, widget.color),
      ),
    );
  }
}

class _VisualPainter extends CustomPainter {
  _VisualPainter(this.data, this.style, this.color) : super(repaint: data);

  final _VisualData data;
  final VisualizerStyle style;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    switch (style) {
      case VisualizerStyle.bars:
        _paintBars(canvas, size);
      case VisualizerStyle.wave:
        _paintWave(canvas, size);
      case VisualizerStyle.none:
        break;
    }
  }

  void _paintBars(Canvas canvas, Size size) {
    final levels = data.levels;
    // 画面の幅に合わせて本数を決め、64本のデータから間引いて使う
    final count = (size.width / 18).floor().clamp(12, levels.length).toInt();
    final slot = size.width / count;
    final barW = slot * 0.62;
    final paint = Paint()..color = color;
    for (var i = 0; i < count; i++) {
      final idx = (i * (levels.length - 1) / math.max(1, count - 1)).round();
      final h = math.max(4.0, levels[idx] * size.height);
      // 先端は丸めず、角ばった四角にする
      canvas.drawRect(
        Rect.fromLTWH(i * slot + (slot - barW) / 2, size.height - h, barW, h),
        paint,
      );
    }
  }

  void _paintWave(Canvas canvas, Size size) {
    final midY = size.height / 2;
    final maxAmp = size.height / 2 * 0.9 * data.energy;
    final steps = (size.width / 3).floor().clamp(40, 500).toInt();
    final totalAmp = _waveComponents.fold<double>(0, (sum, c) => sum + c.$2);
    // 勢いが強いほど細かい揺れが増え、静かなときは滑らかな波になる
    final detail = 0.2 + 0.8 * data.energy;

    // 3本の波を重ねる（手前ほど濃く・大きく、奥ほど薄く・小さく）
    const strokeWidths = [3.0, 2.0, 2.0];
    const alphaFactors = [1.0, 0.55, 0.35];
    const scales = [1.0, 0.75, 0.55];

    for (var layer = 0; layer < 3; layer++) {
      final path = Path();
      for (var i = 0; i <= steps; i++) {
        final x = i / steps;
        // 両端は中央の線に収まるようにする
        final taper = math.pow(math.sin(math.pi * x), 0.8).toDouble();
        var v = 0.0;
        for (var k = 0; k < _waveComponents.length; k++) {
          final c = _waveComponents[k];
          final weight = k < 2 ? 1.0 : detail; // 細かい成分ほど、勢いに応じて増減する
          v += c.$2 *
              weight *
              math.sin(2 * math.pi * c.$1 * x +
                  c.$3 * data.phase * (1 + layer * 0.15) +
                  c.$4 +
                  layer * 1.1);
        }
        final y = midY - (v / totalAmp) * taper * maxAmp * scales[layer];
        if (i == 0) {
          path.moveTo(size.width * x, y);
        } else {
          path.lineTo(size.width * x, y);
        }
      }
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidths[layer] * (0.8 + 0.6 * data.energy) // 勢いが強いほど太く
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = color.withValues(alpha: color.a * alphaFactors[layer]);
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_VisualPainter oldDelegate) =>
      oldDelegate.style != style || oldDelegate.color != color;
}
