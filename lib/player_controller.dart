import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as pth;

import 'library.dart';
import 'playlist.dart';
import 'spectrum.dart';

enum RepeatSetting { off, all, one }

enum SortKey { title, album, year, duration }

String sortKeyTitle(SortKey k) => switch (k) {
      SortKey.title => 'タイトル',
      SortKey.album => 'アルバム',
      SortKey.year => '年代',
      SortKey.duration => '長さ',
    };

/// サイドバーで切り替える分類
enum GroupBy { album, year, artist, composer, arranger, playlist }

/// 画面のモード：曲（アルバムなどで分類）／プレイリスト
enum ViewMode { songs, playlists }

String groupByTitle(GroupBy g) => switch (g) {
      GroupBy.artist => 'アーティスト',
      GroupBy.album => 'アルバム',
      GroupBy.composer => '作曲者',
      GroupBy.arranger => '編曲者',
      GroupBy.year => '年代',
      GroupBy.playlist => 'プレイリスト',
    };

/// 「不明」グループ（アーティストやアルバムのタグが無い曲）を表すキー
const String kUnknownGroup = '\u0000unknown';

/// サイドバーの1項目（アーティスト名・アルバム名など）
class GroupEntry {
  GroupEntry({required this.key, required this.label, String? sortKey})
      : sortKey = sortKey ?? key ?? '';

  final String? key; // nullは「すべて」
  final String label;
  final String sortKey; // サイドバーでの並び替え用（普段はkeyと同じ）
  int count = 0;
  final List<String> coverPaths = []; // カバー画像探し用（先頭の数曲）
}

/// 曲一覧の左のジャンプバーの1項目（あ行・A・2010年代など）と、その先頭の曲の位置
class JumpEntry {
  const JumpEntry(this.label, this.index);

  final String label;
  final int index; // 表示中の曲一覧（visible）での位置
}

/// 並べ替え用に正規化した文字列の先頭から、ジャンプバーの見出し（#・A〜Z・あ〜わ行・漢・他）を決める
String _kanaLabel(String? key) {
  if (key == null || key.isEmpty) return '?';
  final c = key.runes.first;
  if (c >= 0x61 && c <= 0x7A) return String.fromCharCode(c - 0x20); // a〜z → A〜Z
  if (c < 0x61 || (c >= 0x7B && c <= 0x7E)) return '#'; // 数字・記号
  if (c >= 0x3041 && c <= 0x3093) {
    // ひらがな（カタカナは、正規化でひらがなになっている）
    if (c <= 0x304A) return 'あ';
    if (c <= 0x3054) return 'か';
    if (c <= 0x305E) return 'さ';
    if (c <= 0x3069) return 'た';
    if (c <= 0x306E) return 'な';
    if (c <= 0x307D) return 'は';
    if (c <= 0x3082) return 'ま';
    if (c <= 0x3088) return 'や';
    if (c <= 0x308D) return 'ら';
    return 'わ';
  }
  if (c >= 0x4E00 && c <= 0x9FFF) return '漢';
  return '他';
}

String formatDuration(Duration d) {
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return d.inHours > 0 ? '${d.inHours}:$m:$s' : '$m:$s';
}

/// ライブラリ・並べ替え・検索・再生の状態をまとめて持つ。
/// 一覧画面と再生画面の両方が、これを見て表示を更新する。
class PlayerController extends ChangeNotifier {
  PlayerController() {
    _subs.addAll([
      _player.onPlayerStateChanged.listen((s) {
        playerState = s;
        notifyListeners();
      }),
      _player.onDurationChanged.listen((d) {
        duration = d;
        notifyListeners();
      }),
      // 再生位置は更新が頻繁なので、画面全体ではなくスライダーだけが見る
      _player.onPositionChanged.listen((p) => position.value = p),
      _player.onPlayerComplete.listen((_) => _onComplete()),
    ]);
  }

  final AudioPlayer _player = AudioPlayer();
  final MusicLibrary library = MusicLibrary();
  final CoverCache covers = CoverCache();
  final List<StreamSubscription<dynamic>> _subs = [];
  bool _disposed = false;

  // ライブラリと表示
  List<Track> tracks = []; // 全曲（現在の並び順）
  SortKey sortKey = SortKey.title;
  bool ascending = true;
  String query = '';
  List<int> visible = []; // 検索に一致する曲（tracksのインデックス）
  bool busy = false; // 取り込み中

  // サイドバー（アーティスト／アルバムの選択）
  GroupBy groupBy = GroupBy.artist;
  bool groupAscending = true; // サイドバー項目の並び順（昇順／降順）

  // 再生画面の飾りビジュアライザーの種類（棒グラフ／波形）
  VisualizerStyle visualizerStyle = VisualizerStyle.bars;

  // 曲モード／プレイリストモードの切り替え（今使っていないほうのモードの状態を覚えておく）
  GroupBy _songGroupBy = GroupBy.artist;
  String? _songSelectedKey;
  String? _playlistSelectedKey;

  ViewMode get viewMode =>
      groupBy == GroupBy.playlist ? ViewMode.playlists : ViewMode.songs;
  String? selectedKey; // null = すべて
  List<GroupEntry> groups = [];
  int scopeCount = 0; // 選択中のグループに含まれる曲数（検索で絞る前）

  // プレイリスト
  List<Playlist> playlists = [];
  Map<String, List<(String, String)>> _playlistIndex = {}; // ファイル名(小文字) → [(プレイリストID, 名前)]

  // 再生対象と再生順
  List<int> _queue = []; // 曲をタップした時点の表示一覧
  List<int> _order = []; // 再生順（シャッフル時はその並び）
  int? _orderPos;
  bool shuffle = false;
  RepeatSetting repeat = RepeatSetting.off;

  // 再生状態
  PlayerState playerState = PlayerState.stopped;
  Duration duration = Duration.zero;
  final ValueNotifier<Duration> position = ValueNotifier(Duration.zero);

  Track? get current => _orderPos == null ? null : tracks[_order[_orderPos!]];
  bool get isPlaying => playerState == PlayerState.playing;

  /// 再生中または一時停止中（＝曲が読み込まれている）か
  bool get isActive =>
      playerState == PlayerState.playing || playerState == PlayerState.paused;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    position.dispose();
    super.dispose();
  }

  // ---------- ライブラリ ----------

  Future<void> init() async {
    await library.init();
    _applySettings(await library.loadSettings());
    await _loadPlaylists();
    await reloadTracks();
  }

  // ---------- 前回の状態の保存・復元 ----------

  Future<void> _saving = Future<void>.value();

  /// 前回終了時の設定を反映する（読み込んだ曲一覧の並べ替えより前に呼ぶ）
  void _applySettings(Map<String, dynamic> s) {
    sortKey = SortKey.values.asNameMap()[s['sortKey']] ?? sortKey;
    groupBy = GroupBy.values.asNameMap()[s['groupBy']] ?? groupBy;
    repeat = RepeatSetting.values.asNameMap()[s['repeat']] ?? repeat;
    visualizerStyle =
        VisualizerStyle.values.asNameMap()[s['visualizerStyle']] ?? visualizerStyle;
    if (s['ascending'] case final bool v) ascending = v;
    if (s['groupAscending'] case final bool v) groupAscending = v;
    if (s['shuffle'] case final bool v) shuffle = v;
    if (s['selectedKey'] case final String v) selectedKey = v;
    // もう一方のモードに切り替えたときに戻す値
    final songGroup = GroupBy.values.asNameMap()[s['songGroupBy']];
    if (songGroup != null && songGroup != GroupBy.playlist) _songGroupBy = songGroup;
    if (s['songSelectedKey'] case final String v) _songSelectedKey = v;
    if (s['playlistSelectedKey'] case final String v) _playlistSelectedKey = v;
    if (groupBy != GroupBy.playlist) _songGroupBy = groupBy;
  }

  /// 設定をファイルに保存する（失敗しても動作には影響しない）
  void _saveSettings() {
    final data = <String, dynamic>{
      'sortKey': sortKey.name,
      'ascending': ascending,
      'groupBy': groupBy.name,
      'groupAscending': groupAscending,
      'selectedKey': selectedKey,
      'songGroupBy': (viewMode == ViewMode.songs ? groupBy : _songGroupBy).name,
      'songSelectedKey': viewMode == ViewMode.songs ? selectedKey : _songSelectedKey,
      'playlistSelectedKey':
          viewMode == ViewMode.playlists ? selectedKey : _playlistSelectedKey,
      'shuffle': shuffle,
      'repeat': repeat.name,
      'visualizerStyle': visualizerStyle.name,
    };
    _saving = _saving.then((_) => library.saveSettings(data)).catchError((_) {});
  }

  Future<void> reloadTracks() async {
    final currentPath = current?.path;
    final sw = Stopwatch()..start();
    final loaded = await library.loadTracks();
    debugPrint('loadTracks: ${loaded.length}曲 ${sw.elapsedMilliseconds}ms');
    if (_disposed) return;
    tracks = loaded..sort(_compareTracks);
    // 曲を追加した後は、再生対象を全曲に戻す
    _queue = List<int>.generate(tracks.length, (i) => i);
    _rebuildOrder(currentPath);
    _rebuildGroups();
    _applyFilter();
    notifyListeners();
  }

  Future<ImportResult?> addFiles() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['mp3'],
    );
    final paths = files.map((f) => f.path).whereType<String>().toList();
    if (paths.isEmpty) return null;
    return _runImport(() => library.importFiles(paths));
  }

  Future<ImportResult?> addFolder() async {
    final dir = await FilePicker.getDirectoryPath();
    if (dir == null) return null;
    return _runImport(() => library.importFolder(dir));
  }

  Future<ImportResult> _runImport(Future<ImportResult> Function() job) async {
    busy = true;
    notifyListeners();
    try {
      final result = await job();
      await reloadTracks();
      return result;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  // ---------- 曲の削除 ----------

  /// 曲をライブラリから削除する。アプリ内にコピーしたファイルを消すだけで、
  /// 取り込み元の元のファイルは消えない。プレイリストからも外す。
  /// 削除できた曲数と、削除できなかったファイル名を返す。
  Future<({int deleted, List<String> failed})> deleteTracks(
    Iterable<Track> targets,
  ) async {
    final list = targets.toList();
    final cur = current;
    // 再生中の曲を消すときは、先に再生を止めてファイルを解放する
    // （Windowsは、使用中のファイルを削除できないため）
    if (cur != null && list.any((t) => t.path == cur.path)) {
      await _player.release();
      position.value = Duration.zero;
      duration = Duration.zero;
    }
    final deletedNames = <String>{};
    final failed = <String>[];
    for (final t in list) {
      try {
        await File(t.path).delete();
        deletedNames.add(t.fileName.toLowerCase());
      } catch (_) {
        failed.add(t.fileName);
      }
    }
    if (deletedNames.isNotEmpty) {
      for (final pl in playlists) {
        pl.files.removeWhere((f) => deletedNames.contains(f.toLowerCase()));
      }
      _rebuildPlaylistIndex();
      _savePlaylists();
    }
    await reloadTracks();
    return (deleted: deletedNames.length, failed: failed);
  }

  // ---------- プレイリスト ----------

  Future<void> _savingPlaylists = Future<void>.value();

  void _savePlaylists() {
    final data = {
      'playlists': [for (final pl in playlists) pl.toJson()],
    };
    _savingPlaylists = _savingPlaylists
        .then((_) => library.writeJson('playlists.json', data))
        .catchError((_) {});
  }

  Future<void> _loadPlaylists() async {
    final raw = await library.readJson('playlists.json');
    if (raw is Map && raw['playlists'] is List) {
      playlists = (raw['playlists'] as List)
          .map(Playlist.fromJson)
          .whereType<Playlist>()
          .toList();
    }
    _rebuildPlaylistIndex();
  }

  void _rebuildPlaylistIndex() {
    final index = <String, List<(String, String)>>{};
    for (final pl in playlists) {
      for (final f in pl.files) {
        (index[f.toLowerCase()] ??= []).add((pl.id, pl.name));
      }
    }
    _playlistIndex = index;
  }

  /// プレイリストを変更したあとの共通処理（索引・サイドバー・一覧を作り直して保存する）
  void _playlistsChanged() {
    _rebuildPlaylistIndex();
    _rebuildGroups();
    _applyFilter();
    _savePlaylists();
    _saveSettings();
    notifyListeners();
  }

  Playlist? _playlistById(String id) {
    for (final pl in playlists) {
      if (pl.id == id) return pl;
    }
    return null;
  }

  Map<String, Track> _tracksByLowerName() => {
        for (final t in tracks) t.fileName.toLowerCase(): t,
      };

  /// 名前が他のプレイリストと重なるときは「 (2)」のように番号を付ける
  String _uniquePlaylistName(String base, {String? exceptId}) {
    final taken = {
      for (final pl in playlists)
        if (pl.id != exceptId) pl.name.toLowerCase(),
    };
    if (!taken.contains(base.toLowerCase())) return base;
    var i = 2;
    while (taken.contains('$base ($i)'.toLowerCase())) {
      i++;
    }
    return '$base ($i)';
  }

  /// プレイリスト内に無い曲だけを追加する。追加した曲数を返す
  int _appendTracks(Playlist pl, Iterable<Track> add) {
    final have = {for (final f in pl.files) f.toLowerCase()};
    var added = 0;
    for (final t in add) {
      if (have.add(t.fileName.toLowerCase())) {
        pl.files.add(t.fileName);
        added++;
      }
    }
    return added;
  }

  Playlist createPlaylist(String name, {Iterable<Track> tracks = const []}) {
    final trimmed = name.trim();
    final pl = Playlist(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: _uniquePlaylistName(trimmed.isEmpty ? '新しいプレイリスト' : trimmed),
    );
    _appendTracks(pl, tracks);
    playlists.add(pl);
    _playlistsChanged();
    return pl;
  }

  int addTracksToPlaylist(String id, Iterable<Track> add) {
    final pl = _playlistById(id);
    if (pl == null) return 0;
    final added = _appendTracks(pl, add);
    if (added > 0) _playlistsChanged();
    return added;
  }

  void removeTracksFromPlaylist(String id, Iterable<Track> remove) {
    final pl = _playlistById(id);
    if (pl == null) return;
    final names = {for (final t in remove) t.fileName.toLowerCase()};
    pl.files.removeWhere((f) => names.contains(f.toLowerCase()));
    _playlistsChanged();
  }

  void renamePlaylist(String id, String name) {
    final pl = _playlistById(id);
    final trimmed = name.trim();
    if (pl == null || trimmed.isEmpty) return;
    pl.name = _uniquePlaylistName(trimmed, exceptId: id);
    _playlistsChanged();
  }

  void deletePlaylist(String id) {
    playlists.removeWhere((pl) => pl.id == id);
    _playlistsChanged();
  }

  /// プレイリストモードに切り替えて、指定のプレイリストを選ぶ
  void showPlaylist(String id) {
    _switchMode(ViewMode.playlists);
    _rebuildGroups();
    selectedKey = id;
    _applyFilter();
    _saveSettings();
    notifyListeners();
  }

  /// 曲モード／プレイリストモードを切り替える
  void setViewMode(ViewMode mode) {
    if (mode == viewMode) return;
    _switchMode(mode);
    _rebuildGroups();
    _applyFilter();
    _saveSettings();
    notifyListeners();
  }

  /// モードを切り替える（今のモードの選択状態を覚え、もう一方のモードの状態を戻す）
  void _switchMode(ViewMode mode) {
    if (mode == viewMode) return;
    if (mode == ViewMode.playlists) {
      _songGroupBy = groupBy;
      _songSelectedKey = selectedKey;
      groupBy = GroupBy.playlist;
      selectedKey = _playlistSelectedKey;
    } else {
      _playlistSelectedKey = selectedKey;
      groupBy = _songGroupBy;
      selectedKey = _songSelectedKey;
    }
  }

  /// M3U8 / M3U を選んでプレイリストとして読み込む。曲はファイル名でライブラリと照合する
  Future<PlaylistImportResult?> importPlaylist() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['m3u8', 'm3u'],
    );
    final path = picked?.path;
    if (path == null) return null;
    final text = utf8.decode(await File(path).readAsBytes(), allowMalformed: true);
    final names = parseM3uFileNames(text);
    final byName = _tracksByLowerName();
    final found = <Track>[];
    final missing = <String>[];
    for (final n in names) {
      final t = byName[n.toLowerCase()];
      if (t == null) {
        missing.add(n);
      } else {
        found.add(t);
      }
    }
    Playlist? pl;
    if (found.isNotEmpty) {
      pl = createPlaylist(pth.basenameWithoutExtension(path), tracks: found);
    }
    return PlaylistImportResult(
      playlist: pl,
      total: names.length,
      added: pl?.files.length ?? 0,
      missing: missing,
    );
  }

  /// プレイリストをM3U8として書き出す。保存したパスを返す（キャンセル時はnull）
  Future<String?> exportPlaylist(String id) async {
    final pl = _playlistById(id);
    if (pl == null) return null;
    final text = buildM3u8(pl, _tracksByLowerName());
    final safeName = pl.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    // 最新版の saveFile は保存先を Uri で返す（キャンセル時は null）
    final saved = await FilePicker.saveFile(
      dialogTitle: 'プレイリストを書き出す',
      fileName: '$safeName.m3u8',
      bytes: Uint8List.fromList(utf8.encode(text)),
    );
    if (saved == null) return null;
    return saved.scheme == 'file' ? saved.toFilePath() : saved.toString();
  }

  // ---------- 並べ替え ----------

  /// 並べ替えキーごとの比較項目（先頭が第1キー、同値なら次のキーで比較）
  List<Object?> _sortFields(Track t) => switch (sortKey) {
        SortKey.title => [t.titleKey, t.artistSortKey, t.albumKey],
        SortKey.album => [t.albumKey, t.artistSortKey, t.trackNumber, t.titleKey],
        SortKey.year => [t.year, t.albumKey, t.trackNumber, t.titleKey],
        SortKey.duration => [t.duration?.inMilliseconds, t.titleKey],
      };

  int _compareTracks(Track a, Track b) {
    final fa = _sortFields(a);
    final fb = _sortFields(b);
    for (var i = 0; i < fa.length; i++) {
      // 降順は第1キーにだけ適用する。値が無い曲は常に後ろ
      final c = _compareValue(fa[i], fb[i], desc: i == 0 && !ascending);
      if (c != 0) return c;
    }
    return 0;
  }

  int _compareValue(Object? x, Object? y, {bool desc = false}) {
    if (x == null && y == null) return 0;
    if (x == null) return 1;
    if (y == null) return -1;
    final c = (x as Comparable).compareTo(y);
    return desc ? -c : c;
  }

  /// 並べ替えを変更する。再生中の曲と再生対象は維持し、並び順だけ新しくする
  void setSort({SortKey? key, bool? isAscending}) {
    sortKey = key ?? sortKey;
    ascending = isAscending ?? ascending;
    final currentPath = current?.path;
    final queuePaths = _queue.map((i) => tracks[i].path).toSet();
    tracks.sort(_compareTracks);
    _queue = [
      for (var i = 0; i < tracks.length; i++)
        if (queuePaths.contains(tracks[i].path)) i,
    ];
    _rebuildOrder(currentPath);
    _applyFilter();
    _saveSettings();
    notifyListeners();
  }

  String get sortLabel => '${sortKeyTitle(sortKey)}順${ascending ? '▲' : '▼'}';

  // ---------- ジャンプバー ----------

  /// 曲一覧の左のジャンプバー用。今の並び順での「区切り」と、その先頭の曲の位置を返す。
  /// タイトル順・アルバム順は あ行〜わ行・A〜Z、年代順は年（または年代）、長さ順は分ごとの区切り
  List<JumpEntry> get jumpEntries {
    final labelOf = _jumpLabeler();
    final seen = <String>{};
    final entries = <JumpEntry>[];
    for (var i = 0; i < visible.length; i++) {
      final label = labelOf(tracks[visible[i]]);
      if (seen.add(label)) entries.add(JumpEntry(label, i));
    }
    return entries;
  }

  String Function(Track) _jumpLabeler() {
    switch (sortKey) {
      case SortKey.title:
        return (t) => _kanaLabel(t.titleKey);
      case SortKey.album:
        return (t) => _kanaLabel(t.albumKey);
      case SortKey.year:
        // 年の種類が少なければ年ごと、多ければ年代（10年）ごとにする
        final yearCount = {
          for (final i in visible)
            if (tracks[i].year != null) tracks[i].year!,
        }.length;
        final perYear = yearCount <= 20;
        return (t) {
          final y = t.year;
          if (y == null) return '?';
          return perYear
              ? '’${(y % 100).toString().padLeft(2, '0')}'
              : '${(y ~/ 10) % 10}0s';
        };
      case SortKey.duration:
        return (t) {
          final d = t.duration;
          if (d == null) return '?';
          return d.inMinutes >= 10 ? '10+' : '${d.inMinutes}分';
        };
    }
  }

  // ---------- 検索 ----------

  void setQuery(String q) {
    query = q;
    _applyFilter();
    notifyListeners();
  }

  String get groupByLabel => groupByTitle(groupBy);

  /// 選択中のグループの表示名
  String get scopeLabel {
    if (groups.isEmpty) return '';
    return groups
        .firstWhere((g) => g.key == selectedKey, orElse: () => groups.first)
        .label;
  }

  void setGroupBy(GroupBy g) {
    if (g == groupBy || g == GroupBy.playlist) return; // プレイリストは別のモードで扱う
    groupBy = g;
    selectedKey = null;
    _rebuildGroups();
    _applyFilter();
    _saveSettings();
    notifyListeners();
  }

  /// サイドバー項目の並び順（昇順／降順）を切り替える。選択中の項目は維持される
  void toggleGroupOrder() {
    groupAscending = !groupAscending;
    _rebuildGroups();
    _saveSettings();
    notifyListeners();
  }

  /// サイドバーの項目を選ぶ（nullで「すべて」）
  void selectGroup(String? key) {
    selectedKey = key;
    _applyFilter();
    _saveSettings();
    notifyListeners();
  }

  /// 全曲から、サイドバー用のグループ一覧を作る。
  /// 曲モードは「すべて・不明・名前順」、プレイリストモードはプレイリストだけ
  void _rebuildGroups() {
    final isPlaylist = groupBy == GroupBy.playlist;
    final all = GroupEntry(key: null, label: 'すべての$groupByLabel')
      ..count = tracks.length;
    final unknown = GroupEntry(key: kUnknownGroup, label: '[不明]');
    final byKey = <String, GroupEntry>{};
    if (isPlaylist) {
      // まだ曲が入っていないプレイリストも、項目として出す
      for (final pl in playlists) {
        byKey[pl.id] = GroupEntry(
          key: pl.id,
          label: pl.name,
          sortKey: normalizeText(pl.name),
        );
      }
    }
    for (final t in tracks) {
      // 作曲者・編曲者・プレイリストは1曲に複数あることがあるので、該当するすべての項目に入れる
      final pairs = _groupPairsOf(t);
      final List<GroupEntry> targets = pairs.isEmpty
          ? (isPlaylist ? const [] : [unknown])
          : [
              for (final (key, label) in pairs)
                byKey.putIfAbsent(key, () => GroupEntry(key: key, label: label)),
            ];
      for (final entry in targets) {
        entry.count++;
        if (entry.coverPaths.length < 3) entry.coverPaths.add(t.path);
      }
    }
    final sorted = byKey.values.toList()
      ..sort((a, b) => groupAscending
          ? a.sortKey.compareTo(b.sortKey)
          : b.sortKey.compareTo(a.sortKey));
    groups = isPlaylist
        ? sorted
        : [all, if (unknown.count > 0) unknown, ...sorted];
    final exists = groups.any((g) => g.key == selectedKey);
    if (isPlaylist) {
      // プレイリストモードでは、必ずどれか1つのプレイリストを選んだ状態にする（無ければ先頭）
      if (!exists) selectedKey = groups.isEmpty ? null : groups.first.key;
    } else if (selectedKey != null && !exists) {
      // 曲やプレイリストの削除などで選択中のグループが無くなったら「すべて」に戻す
      selectedKey = null;
    }
  }

  /// 現在の分類での、曲が属する項目の（判定用キー, 表示名）の一覧。無ければ空
  List<(String, String)> _groupPairsOf(Track t) {
    List<(String, String)> single(String? key, String? label) =>
        key == null || label == null ? const [] : [(key, label)];
    List<(String, String)> many(List<String> keys, List<String> labels) =>
        [for (var i = 0; i < keys.length; i++) (keys[i], labels[i])];
    return switch (groupBy) {
      GroupBy.artist => many(t.artistKeys, t.artists),
      GroupBy.album => single(t.albumKey, t.album),
      GroupBy.composer => many(t.composerKeys, t.composers),
      GroupBy.arranger => many(t.arrangerKeys, t.arrangers),
      GroupBy.year => single(t.year?.toString(), t.year?.toString()),
      GroupBy.playlist => _playlistIndex[t.fileName.toLowerCase()] ?? const [],
    };
  }

  bool _inSelectedGroup(Track t) {
    final sel = selectedKey;
    // 曲モードの「すべて」は全曲。プレイリストモードで未選択なら、何も出さない
    if (sel == null) return groupBy != GroupBy.playlist;
    final pairs = _groupPairsOf(t);
    if (pairs.isEmpty) return sel == kUnknownGroup;
    return pairs.any((pair) => pair.$1 == sel);
  }

  /// サイドバーの選択 → 検索語（スペース区切り、すべてを含む曲だけ）の順で表示一覧を絞り込む
  void _applyFilter() {
    final words = normalizeText(query)
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    var scope = 0;
    final result = <int>[];
    for (var i = 0; i < tracks.length; i++) {
      final t = tracks[i];
      if (!_inSelectedGroup(t)) continue;
      scope++;
      if (words.every(t.searchKey.contains)) result.add(i);
    }
    visible = result;
    scopeCount = scope;
  }

  /// _queue から再生順を作り直す。再生中の曲があれば、その曲を現在位置として引き継ぐ
  void _rebuildOrder(String? currentPath) {
    final cur = currentPath == null
        ? -1
        : tracks.indexWhere((t) => t.path == currentPath);
    final order = List<int>.of(_queue);
    if (shuffle) {
      order.shuffle();
      if (cur >= 0 && order.remove(cur)) order.insert(0, cur);
    }
    _order = order;
    final pos = cur >= 0 ? order.indexOf(cur) : -1;
    _orderPos = pos >= 0 ? pos : null;
  }

  // ---------- 再生制御 ----------

  /// 一覧の曲を選んだとき：今表示されている一覧を再生対象にして再生する
  Future<void> playTrack(int trackIndex) async {
    _queue = List<int>.of(visible);
    _rebuildOrder(tracks[trackIndex].path);
    notifyListeners();
    final pos = _orderPos;
    if (pos != null) await _playAt(pos);
  }

  Future<void> _playAt(int pos) async {
    final track = tracks[_order[pos]];
    _orderPos = pos;
    position.value = Duration.zero;
    duration = Duration.zero;
    notifyListeners();
    await _player.stop();
    await _player.setSource(DeviceFileSource(track.path));
    await _player.resume();
  }

  /// 再生する（ロック画面の「再生」ボタンなど）
  Future<void> play() async {
    if (current == null) {
      if (visible.isNotEmpty) await playTrack(visible.first);
      return;
    }
    if (!isPlaying) await _player.resume();
  }

  /// 一時停止する（ロック画面の「一時停止」ボタンなど）
  Future<void> pause() async {
    if (isPlaying) await _player.pause();
  }

  Future<void> togglePlayPause() async {
    if (current == null) {
      if (visible.isNotEmpty) await playTrack(visible.first);
      return;
    }
    if (isPlaying) {
      await _player.pause();
    } else {
      await _player.resume();
    }
  }

  Future<void> stop() async {
    await _player.stop();
    position.value = Duration.zero;
  }

  Future<void> seek(Duration to) => _player.seek(to);

  /// 次の曲へ。auto=true は曲の終了による自動遷移
  Future<void> next({bool auto = false}) async {
    if (_order.isEmpty) return;
    final pos = _orderPos;
    if (pos == null) {
      await _playAt(0);
      return;
    }
    final isLast = pos + 1 >= _order.length;
    if (!isLast) {
      await _playAt(pos + 1);
    } else if (repeat == RepeatSetting.all || !auto) {
      await _playAt(0); // 手動の「次へ」は最後なら先頭に戻る
    } else {
      await stop(); // リピートなしで最後まで再生したら停止
    }
  }

  /// 3秒以上再生していれば曲の頭に戻り、それ以外は前の曲へ
  Future<void> previous() async {
    final pos = _orderPos;
    if (pos == null) return;
    if (position.value > const Duration(seconds: 3)) {
      await _player.seek(Duration.zero);
    } else if (pos > 0) {
      await _playAt(pos - 1);
    } else if (repeat == RepeatSetting.all) {
      await _playAt(_order.length - 1);
    } else {
      await _player.seek(Duration.zero);
    }
  }

  Future<void> _onComplete() async {
    if (repeat == RepeatSetting.one) {
      final pos = _orderPos;
      if (pos != null) await _playAt(pos);
      return;
    }
    await next(auto: true);
  }

  void toggleShuffle() {
    shuffle = !shuffle;
    _rebuildOrder(current?.path);
    _saveSettings();
    notifyListeners();
  }

  /// 再生画面のスペクトラムを、押すたびに 棒 → 波 → 円 → なし → 棒… と切り替える
  void cycleVisualizerStyle() {
    const order = [
      VisualizerStyle.bars,
      VisualizerStyle.wave,
      VisualizerStyle.circle,
      VisualizerStyle.none,
    ];
    visualizerStyle = order[(order.indexOf(visualizerStyle) + 1) % order.length];
    _saveSettings();
    notifyListeners();
  }

  void cycleRepeat() {
    repeat = RepeatSetting.values[(repeat.index + 1) % RepeatSetting.values.length];
    _saveSettings();
    notifyListeners();
  }
}
