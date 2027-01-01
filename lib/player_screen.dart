import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'marquee_text.dart';
import 'player_controller.dart';
import 'playlist_ui.dart';
import 'spectrum.dart';

/// 再生画面。背景はカバー画像をぼかしたもの
class PlayerScreen extends StatelessWidget {
  const PlayerScreen({super.key, required this.controller});

  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final track = controller.current;
        final hasTrack = track != null;
        final subtitle = track?.subtitle;
        final cover = track == null ? null : controller.covers.get(track.path);
        final screen = MediaQuery.sizeOf(context);
        // スマホ（iOS・Android）では、スペクトラムをカバー画像の上に重ねる。
        // パソコンでは、これまで通り、画面の中央に背景として敷く
        final isPhone = Platform.isIOS || Platform.isAndroid;
        final showVisualizer = !isPhone;
        final titleStyle = Theme.of(context).textTheme.headlineSmall?.copyWith(
          color: Colors.white,
          fontWeight: FontWeight.bold,
        );
        final coverSize = math.min(
          (screen.width - 48).clamp(180.0, 440.0).toDouble(),
          screen.height * 0.45,
        );
        final textTheme = Theme.of(context).textTheme;

        return Scaffold(
          extendBodyBehindAppBar: true,
          backgroundColor: Colors.black,
          appBar: AppBar(
            title: const Text('再生中'),
            backgroundColor: Colors.transparent,
            foregroundColor: Colors.white,
            elevation: 0,
            scrolledUnderElevation: 0,
            actions: [
              // スペクトラムの表示を選ぶ（棒グラフ／波形／なし）
              PopupMenuButton<VisualizerStyle>(
                tooltip: 'スペクトラムの表示',
                icon: const Icon(Icons.graphic_eq),
                onSelected: controller.setVisualizerStyle,
                itemBuilder: (_) => [
                  for (final (style, label) in const [
                    (VisualizerStyle.bars, '棒グラフ'),
                    (VisualizerStyle.wave, '波形'),
                    (VisualizerStyle.none, 'なし'),
                  ])
                    CheckedPopupMenuItem(
                      value: style,
                      checked: controller.visualizerStyle == style,
                      child: Text(label),
                    ),
                ],
              ),
              // 今かかっている曲を、プレイリストに追加する
              IconButton(
                tooltip: 'この曲をプレイリストに追加',
                icon: const Icon(Icons.playlist_add),
                onPressed: track == null
                    ? null
                    : () => addTracksToPlaylistFlow(context, controller, [track]),
              ),
            ],
          ),
          body: Stack(
            fit: StackFit.expand,
            children: [
              _BlurredBackground(bytes: cover, keyValue: track?.path),
              // 画面の中央に敷く、飾りの波形（左右に余白。操作は邪魔しない）
              if (showVisualizer && controller.visualizerStyle != VisualizerStyle.none)
                Positioned.fill(
                child: IgnorePointer(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: math.max(24.0, screen.width * 0.08),
                    ),
                    child: Center(
                      child: SizedBox(
                        width: double.infinity,
                        height: 200,
                        child: SpectrumView(
                          playing: controller.isPlaying,
                          style: controller.visualizerStyle,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              SafeArea(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _Cover(
                            bytes: cover,
                            size: coverSize,
                            overlay: isPhone && controller.visualizerStyle != VisualizerStyle.none
                                ? _CoverSpectrum(controller: controller)
                                : null,
                          ),
                          const SizedBox(height: 28),
                          isPhone
                              ? MarqueeText(
                                  track?.title ?? '曲が選択されていません',
                                  style: titleStyle,
                                )
                              : Text(
                                  track?.title ?? '曲が選択されていません',
                                  style: titleStyle,
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                          if (subtitle != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: isPhone
                                  ? MarqueeText(
                                      subtitle,
                                      style: textTheme.titleMedium
                                          ?.copyWith(color: Colors.white70),
                                    )
                                  : Text(
                                      subtitle,
                                      style: textTheme.titleMedium
                                          ?.copyWith(color: Colors.white70),
                                      textAlign: TextAlign.center,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                            ),
                          const SizedBox(height: 16),
                          _buildSeekBar(context, hasTrack),
                          const SizedBox(height: 8),
                          _buildControls(hasTrack),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSeekBar(BuildContext context, bool hasTrack) {
    return ValueListenableBuilder<Duration>(
      valueListenable: controller.position,
      builder: (context, pos, _) {
        final maxMs = controller.duration.inMilliseconds.toDouble();
        final curMs = pos.inMilliseconds
            .toDouble()
            .clamp(0, maxMs > 0 ? maxMs : 1)
            .toDouble();
        return Column(
          children: [
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 6,
                activeTrackColor: kAccentColor,
                thumbColor: kAccentColor,
                inactiveTrackColor: Colors.white30,
                overlayColor: kAccentColor.withValues(alpha: 0.25),
                disabledActiveTrackColor: Colors.white38,
                disabledInactiveTrackColor: Colors.white24,
                disabledThumbColor: Colors.white38,
              ),
              child: Slider(
                value: curMs,
                max: maxMs > 0 ? maxMs : 1,
                onChanged: hasTrack
                    ? (v) => controller.seek(Duration(milliseconds: v.toInt()))
                    : null,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    formatDuration(pos),
                    style: const TextStyle(color: Colors.white70, fontSize: 15),
                  ),
                  Text(
                    formatDuration(controller.duration),
                    style: const TextStyle(color: Colors.white70, fontSize: 15),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _control(
    IconData icon, {
    required String tooltip,
    required VoidCallback? onPressed,
    double size = 38,
    Color color = Colors.white,
  }) {
    return IconButton(
      tooltip: tooltip,
      iconSize: size,
      onPressed: onPressed,
      icon: Icon(icon, color: onPressed == null ? Colors.white38 : color),
    );
  }

  Widget _buildControls(bool hasTrack) {
    final noTracks = controller.tracks.isEmpty;
    final repeatActive = controller.repeat != RepeatSetting.off;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _control(
          Icons.shuffle,
          tooltip: 'シャッフル',
          size: 30,
          color: controller.shuffle ? kAccentColor : Colors.white,
          onPressed: controller.toggleShuffle,
        ),
        _control(
          Icons.skip_previous,
          tooltip: '前の曲',
          size: 44,
          onPressed: hasTrack ? controller.previous : null,
        ),
        IconButton.filled(
          tooltip: controller.isPlaying ? '一時停止' : '再生',
          iconSize: 52,
          style: IconButton.styleFrom(
            backgroundColor: kAccentColor,
            foregroundColor: Colors.black87,
            disabledBackgroundColor: Colors.white24,
          ),
          onPressed: noTracks ? null : controller.togglePlayPause,
          icon: Icon(controller.isPlaying ? Icons.pause : Icons.play_arrow),
        ),
        _control(
          Icons.stop,
          tooltip: '停止',
          size: 40,
          onPressed: hasTrack ? controller.stop : null,
        ),
        _control(
          Icons.skip_next,
          tooltip: '次の曲',
          size: 44,
          onPressed: noTracks ? null : () => controller.next(),
        ),
        _control(
          controller.repeat == RepeatSetting.one ? Icons.repeat_one : Icons.repeat,
          tooltip: switch (controller.repeat) {
            RepeatSetting.off => 'リピートなし',
            RepeatSetting.all => '全曲リピート',
            RepeatSetting.one => '1曲リピート',
          },
          size: 30,
          color: repeatActive ? kAccentColor : Colors.white,
          onPressed: controller.cycleRepeat,
        ),
      ],
    );
  }
}

/// カバー画像をぼかして画面いっぱいに敷いた背景（曲が変わるとゆっくり切り替わる）
class _BlurredBackground extends StatelessWidget {
  const _BlurredBackground({required this.bytes, required this.keyValue});

  final Uint8List? bytes;
  final String? keyValue;

  @override
  Widget build(BuildContext context) {
    final data = bytes;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 600),
      child: RepaintBoundary(
        key: ValueKey(keyValue),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (data != null)
              ClipRect(
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 40, sigmaY: 40),
                  child: Image.memory(
                    data,
                    fit: BoxFit.cover,
                    // ぼかすので低解像度でデコードして軽くする
                    cacheWidth: 200,
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => const _FallbackGradient(),
                  ),
                ),
              )
            else
              const _FallbackGradient(),
            // 文字が読みやすいように暗くする
            ColoredBox(color: Colors.black.withValues(alpha: 0.45)),
          ],
        ),
      ),
    );
  }
}

/// カバー画像が無いときの背景
class _FallbackGradient extends StatelessWidget {
  const _FallbackGradient();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [kSubColor, Color(0xFF004F59)],
        ),
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({required this.bytes, required this.size, this.overlay});

  final Uint8List? bytes;
  final double size;

  /// カバー画像の上に重ねる表示（スペクトラムなど）
  final Widget? overlay;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: size,
      height: size,
      color: Colors.white12,
      child: Icon(Icons.music_note, size: size * 0.4, color: Colors.white54),
    );
    final data = bytes;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(color: Colors.black54, blurRadius: 30, offset: Offset(0, 12)),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Stack(
          children: [
            data == null
                ? placeholder
                : Image.memory(
                    data,
                    width: size,
                    height: size,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => placeholder,
                  ),
            if (overlay != null) Positioned.fill(child: overlay!),
          ],
        ),
      ),
    );
  }
}

/// スマホで、カバー画像の上に重ねるスペクトラム（下側をうっすら暗くして、見やすくする）
class _CoverSpectrum extends StatelessWidget {
  const _CoverSpectrum({required this.controller});

  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    final bars = controller.visualizerStyle == VisualizerStyle.bars;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [Colors.black.withValues(alpha: 0.55), Colors.transparent],
                stops: const [0.0, 0.8],
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: FractionallySizedBox(
              widthFactor: 1,
              heightFactor: bars ? 0.55 : 0.8,
              child: Padding(
                // 下の余白はつくらず、棒の底辺をカバー画像の底辺に合わせる
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: SpectrumView(
                  playing: controller.isPlaying,
                  style: controller.visualizerStyle,
                  color: const Color(0x99FFFFFF), // 透明度を高めの白
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
