import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:path_provider/path_provider.dart';

import 'library.dart';
import 'player_controller.dart';

/// iOSのロック画面・コントロールセンターに、再生中の曲（曲名・アルバム・カバー）と
/// 操作ボタン（前の曲・再生/一時停止・次の曲・シークバー）を出す。
/// 音の再生そのものは PlayerController（audioplayers）が行い、これは状態を映して、
/// ロック画面からの操作を PlayerController に伝えるだけ。
class NowPlayingHandler extends BaseAudioHandler {
  NowPlayingHandler(this._c) {
    _c.addListener(_sync);
    _c.position.addListener(_onPosition);
    _sync();
  }

  final PlayerController _c;

  String? _lastPath;
  Duration? _lastDuration;
  Uri? _lastArt;
  File? _lastArtFile;
  Duration _pushedPos = Duration.zero;
  DateTime _pushedAt = DateTime.now();

  // ---------- ロック画面などからの操作 ----------

  @override
  Future<void> play() => _c.play();

  @override
  Future<void> pause() => _c.pause();

  @override
  Future<void> stop() => _c.stop();

  @override
  Future<void> skipToNext() => _c.next();

  @override
  Future<void> skipToPrevious() => _c.previous();

  @override
  Future<void> seek(Duration position) => _c.seek(position);

  // ---------- 状態をロック画面に反映する ----------

  Future<void> _sync() async {
    final track = _c.current;
    if (track == null) {
      if (_lastPath != null) {
        _lastPath = null;
        _lastDuration = null;
        mediaItem.add(null);
      }
      _push();
      return;
    }
    final duration = _c.duration > Duration.zero ? _c.duration : track.duration;
    final changedTrack = track.path != _lastPath;
    final changedDuration = !changedTrack &&
        duration != null &&
        _lastDuration != null &&
        (duration - _lastDuration!).abs() > const Duration(milliseconds: 500);
    if (changedTrack || changedDuration) {
      _lastPath = track.path;
      _lastDuration = duration;
      if (changedTrack) {
        final art = await _writeCover(track);
        if (_lastPath != track.path) return; // 待っている間に、別の曲に変わった
        _lastArt = art;
      }
      mediaItem.add(
        MediaItem(
          id: track.path,
          title: track.title,
          album: track.album,
          artist: track.artist,
          duration: duration,
          artUri: _lastArt,
        ),
      );
    }
    _push();
  }

  /// 再生位置が、予想（前回から時間が経った分だけ進んだ位置）から大きくずれたら、知らせ直す
  void _onPosition() {
    final pos = _c.position.value;
    if (_c.isPlaying) {
      final expected = _pushedPos + DateTime.now().difference(_pushedAt);
      if ((pos - expected).abs() > const Duration(seconds: 1)) _push();
    } else if ((pos - _pushedPos).abs() > const Duration(milliseconds: 500)) {
      _push();
    }
  }

  void _push() {
    final playing = _c.isPlaying;
    final pos = _c.position.value;
    _pushedPos = pos;
    _pushedAt = DateTime.now();
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.skipToNext,
          MediaAction.skipToPrevious,
        },
        androidCompactActionIndices: const [0, 1, 2],
        // 曲の切り替え中などに「停止」扱いにすると、バックグラウンドで止められるおそれがあるため、
        // 常に「準備できている」状態にして、再生中かどうかだけを伝える
        processingState: AudioProcessingState.ready,
        playing: playing,
        updatePosition: pos,
        bufferedPosition: pos,
        speed: 1.0,
      ),
    );
  }

  /// カバー画像を一時ファイルに書き出して、そのアドレスを返す（ロック画面は、ファイルのアドレスで画像を受け取る）
  Future<Uri?> _writeCover(Track t) async {
    final bytes = _c.covers.get(t.path);
    if (bytes == null) return null;
    try {
      final dir = await getTemporaryDirectory();
      final isPng = bytes.length > 4 && bytes[0] == 0x89 && bytes[1] == 0x50;
      final file = File(
        '${dir.path}/nowplaying_${t.path.hashCode}.${isPng ? 'png' : 'jpg'}',
      );
      await file.writeAsBytes(bytes, flush: true);
      final old = _lastArtFile;
      _lastArtFile = file;
      if (old != null && old.path != file.path) {
        try {
          await old.delete();
        } catch (_) {}
      }
      return file.uri;
    } catch (_) {
      return null;
    }
  }
}
