import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// 表示の種類（棒グラフ／波形／円／なし）
enum VisualizerStyle { bars, wave, circle, none }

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
      case VisualizerStyle.circle:
        _paintCircle(canvas, size);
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

  /// 円：円の外側に向かって、棒が放射状に伸びる。低い音が下、高い音が上で、左右対称
  void _paintCircle(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = math.min(size.width, size.height) / 2;
    final inner = radius * (0.50 + 0.04 * data.energy); // 勢いに合わせて、内側の円も少し脈打つ
    final maxLen = radius * 0.42;
    const count = 72; // 偶数にする（左右対称にするため）
    const half = count ~/ 2;
    final levels = data.levels;
    final barWidth = math.max(2.0, 2 * math.pi * inner / count * 0.55);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = barWidth
      ..strokeCap = StrokeCap.butt // 先端は丸めず、角ばらせる
      ..color = color;
    for (var i = 0; i < count; i++) {
      // 真下から始めて、左右に同じ並びで回る
      final idx = i <= half ? i : count - i;
      final level = levels[(idx * (levels.length - 1) / half).round()];
      final angle = math.pi / 2 + 2 * math.pi * i / count;
      final dir = Offset(math.cos(angle), math.sin(angle));
      final len = math.max(3.0, level * maxLen);
      canvas.drawLine(center + dir * inner, center + dir * (inner + len), paint);
    }
    // 内側の輪
    canvas.drawCircle(
      center,
      inner - 6,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color.withValues(alpha: color.a * 0.6),
    );
  }

  /// 波形：中央の線を軸に、上下対称の細い縦線（両端は丸い）が横に並ぶ。
  /// 普段は小さな点で、ところどころに、拍に合わせて高く伸びる山ができ、山はゆっくり横に動く。
  /// 縦線には、ほんのり光がにじむ。
  void _paintWave(Canvas canvas, Size size) {
    const pitch = 11.0; // 縦線の間隔
    const barW = 3.0; // 縦線の太さ
    final count = math.max(8, (size.width / pitch).floor());
    final slot = size.width / count;
    final midY = size.height / 2;
    final maxHalf = size.height / 2 * 0.95;
    final t = data.t;
    final energy = data.energy;

    // 山（ピーク）の位置と強さ：ゆっくり横に動き、拍（energy）に合わせて伸び縮みする
    const peakCount = 3;
    const peakFactors = [1.0, 0.8, 0.6];
    final centers = List<double>.generate(
      peakCount,
      (k) => 0.5 + 0.4 * math.sin(t * (0.21 + 0.07 * k) + k * 2.3),
    );
    final strengths = List<double>.generate(
      peakCount,
      (k) =>
          energy *
          peakFactors[k] *
          (0.6 + 0.4 * math.sin(t * (0.9 + 0.3 * k) + k * 1.7).abs()),
    );

    final core = Paint()..color = color;
    final glow = Paint()
      ..color = color.withValues(alpha: color.a * 0.5)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);

    for (var i = 0; i < count; i++) {
      final x = (i + 0.5) / count;
      // 点に近い、小さな揺れ（止まっているときは、ほぼ点になる）
      final jitter = 0.5 + 0.5 * math.sin(t * (4.0 + (i * 7) % 5) + i * 1.9);
      var level = (0.04 + 0.10 * jitter) * (0.3 + 0.7 * energy);
      for (var k = 0; k < peakCount; k++) {
        final d = (x - centers[k]) / 0.012; // 1単位＝縦線1〜2本ぶん
        level += strengths[k] * math.exp(-d * d); // 高い山
        level += strengths[k] * 0.22 * math.exp(-d * d / 30); // 山のまわりの、中くらいの高さ
      }
      final half = math.max(barW / 2, level.clamp(0.0, 1.0) * maxHalf);
      final cx = (i + 0.5) * slot;
      final bar = RRect.fromLTRBR(
        cx - barW / 2,
        midY - half,
        cx + barW / 2,
        midY + half,
        const Radius.circular(barW / 2),
      );
      canvas.drawRRect(bar, glow);
      canvas.drawRRect(bar, core);
    }
  }

  @override
  bool shouldRepaint(_VisualPainter oldDelegate) =>
      oldDelegate.style != style || oldDelegate.color != color;
}
