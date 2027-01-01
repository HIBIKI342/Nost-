import 'dart:io';

import 'package:audio_service/audio_service.dart' show AudioService, AudioServiceConfig;
import 'package:audioplayers/audioplayers.dart'
    show
        AVAudioSessionCategory,
        AudioContext,
        AudioContextAndroid,
        AudioContextIOS,
        AudioPlayer;
import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'library.dart';
import 'library_widgets.dart';
import 'now_playing.dart';
import 'player_controller.dart';
import 'player_screen.dart';
import 'playlist_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isIOS) {
    // audioplayersの初期設定は「他のアプリの音と混ぜる」になっていて、
    // その状態だと、iOSはこのアプリを「再生中のアプリ」として扱わず、ロック画面に操作が出ない。
    // 混ぜない設定にする（他の音楽アプリが鳴っていたら、こちらが再生を始めた時点で止まる）。
    await AudioPlayer.global.setAudioContext(
      AudioContext(
        iOS: AudioContextIOS(
          category: AVAudioSessionCategory.playback,
          options: const {},
        ),
        android: AudioContextAndroid(),
      ),
    );
  }
  final controller = PlayerController();
  if (Platform.isIOS) {
    // ロック画面・コントロールセンターに、再生中の曲と操作ボタンを出す
    await AudioService.init(
      builder: () => NowPlayingHandler(controller),
      config: const AudioServiceConfig(),
    );
  }
  runApp(Mp3PlayerApp(controller: controller));
}

class Mp3PlayerApp extends StatefulWidget {
  const Mp3PlayerApp({super.key, required this.controller});

  final PlayerController controller;

  @override
  State<Mp3PlayerApp> createState() => _Mp3PlayerAppState();
}

class _Mp3PlayerAppState extends State<Mp3PlayerApp> {
  PlayerController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.init();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MP3 Player',
      theme: buildAppTheme(),
      home: LibraryPage(controller: _controller),
    );
  }
}

/// ホーム画面：サイドバー（アーティスト／アルバム）と曲一覧（検索・並べ替え・曲の追加）
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key, required this.controller});

  final PlayerController controller;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final TextEditingController _searchCtl = TextEditingController();
  final ScrollController _listCtl = ScrollController();
  static const double _rowExtent = 68; // 曲の行の高さ（ジャンプで位置を計算するため固定する）
  bool _selectMode = false; // 複数の曲を選ぶモード
  final Set<String> _selected = {}; // 選んでいる曲（ファイルのパス）

  PlayerController get c => widget.controller;

  @override
  void dispose() {
    _searchCtl.dispose();
    _listCtl.dispose();
    super.dispose();
  }

  void _openPlayer() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(controller: c),
      ),
    );
  }

  /// 曲をタップ：再生画面を開いて再生する。再生中の曲なら続きから（再開しない）
  Future<void> _onTapTrack(int trackIndex) async {
    final alreadyCurrent = c.current?.path == c.tracks[trackIndex].path;
    _openPlayer();
    if (!(alreadyCurrent && c.isActive)) {
      await c.playTrack(trackIndex);
    }
  }

  Future<void> _runAdd(Future<ImportResult?> Function() add) async {
    final result = await add();
    if (result == null || !mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(result.summary)));
  }

  /// タグ情報を表示する（タグの保存場所を調べる用）
  void _showTagInfo(Track track) {
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: SelectableText(describeTags(track.path)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );
  }

  void _showLocation() {
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('保存場所'),
        content: SelectableText(c.library.location),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );
  }

  /// ジャンプバーから、曲一覧の指定の位置まで飛ぶ
  void _jumpTo(int index) {
    if (!_listCtl.hasClients) return;
    final max = _listCtl.position.maxScrollExtent;
    _listCtl.jumpTo((index * _rowExtent).clamp(0.0, max).toDouble());
  }

  // ---------- 複数選択・曲のメニュー ----------

  void _toggleSelect(Track t) {
    setState(() {
      if (!_selected.remove(t.path)) _selected.add(t.path);
    });
  }

  void _exitSelectMode() {
    setState(() {
      _selectMode = false;
      _selected.clear();
    });
  }

  List<Track> _selectedTracks() => [
        for (final t in c.tracks)
          if (_selected.contains(t.path)) t,
      ];

  /// 今、表示しているのが特定のプレイリストならそのID
  String? _currentPlaylistId() {
    final key = c.selectedKey;
    return c.groupBy == GroupBy.playlist && key != null && key != kUnknownGroup
        ? key
        : null;
  }

  /// 曲の右クリック／長押しで出すメニュー
  Future<void> _openTrackMenu(Offset position, Track track) async {
    // 選択モードで、選んでいる曲の上で開いたときは、選択中の曲すべてが対象
    final targets = _selectMode && _selected.contains(track.path)
        ? _selectedTracks()
        : [track];
    final playlistId = _currentPlaylistId();
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(position.dx, position.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: 'add',
          child: Text(
            targets.length > 1
                ? '選択中の${targets.length}曲をプレイリストに追加…'
                : 'プレイリストに追加…',
          ),
        ),
        if (playlistId != null)
          PopupMenuItem(
            value: 'remove',
            child: Text(
              targets.length > 1
                  ? '選択中の${targets.length}曲をこのプレイリストから外す'
                  : 'このプレイリストから外す',
            ),
          ),
        PopupMenuItem(
          value: 'select',
          child: Text(_selectMode ? '選択を切り替え' : '複数の曲を選ぶ'),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'tags', child: Text('タグ情報を表示')),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'delete',
          child: Text(
            targets.length > 1
                ? '選択中の${targets.length}曲をライブラリから削除…'
                : 'ライブラリから削除…',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'add':
        final added = await addTracksToPlaylistFlow(context, c, targets);
        if (added && mounted && _selectMode) _exitSelectMode();
      case 'remove':
        if (playlistId != null) c.removeTracksFromPlaylist(playlistId, targets);
        if (_selectMode) _exitSelectMode();
      case 'select':
        setState(() {
          _selectMode = true;
          if (!_selected.remove(track.path)) _selected.add(track.path);
        });
      case 'tags':
        _showTagInfo(track);
      case 'delete':
        final done = await _deleteTracksFlow(targets);
        if (done && mounted && _selectMode) _exitSelectMode();
    }
  }

  /// 確認してから、曲をライブラリから削除する。削除を実行したらtrue
  Future<bool> _deleteTracksFlow(List<Track> targets) async {
    if (targets.isEmpty) return false;
    final names = targets.take(5).map((t) => '・${t.title}').join('\n');
    final more = targets.length > 5 ? '\n…ほか${targets.length - 5}曲' : '';
    final ok = await confirmDialog(
      context,
      title: '${targets.length}曲をライブラリから削除',
      message: '$names$more\n\n'
          'アプリ内に取り込んだコピーを削除します。プレイリストからも外れます。\n'
          '取り込み元の元のファイルは削除されません。\n'
          'この操作は元に戻せません。',
      okLabel: '削除',
    );
    if (!ok || !mounted) return false;
    final result = await c.deleteTracks(targets);
    if (!mounted) return true;
    final failedNote = result.failed.isEmpty
        ? ''
        : '（${result.failed.length}曲は削除できませんでした：${result.failed.take(3).join('、')}'
            '${result.failed.length > 3 ? ' ほか' : ''}）';
    showSnack(context, '${result.deleted}曲を削除しました$failedNote');
    return true;
  }

  /// 選択モード中に、曲一覧の上に出る操作バー
  Widget _buildSelectionBar() {
    final playlistId = _currentPlaylistId();
    final selected = _selectedTracks();
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        runSpacing: 4,
        children: [
          IconButton(
            tooltip: '選択モードを終了',
            onPressed: _exitSelectMode,
            icon: const Icon(Icons.close),
          ),
          Text('${selected.length}曲を選択中'),
          TextButton(
            onPressed: () => setState(() {
              _selected
                ..clear()
                ..addAll([for (final i in c.visible) c.tracks[i].path]);
            }),
            child: const Text('すべて選択'),
          ),
          FilledButton.tonalIcon(
            onPressed: selected.isEmpty
                ? null
                : () async {
                    final added = await addTracksToPlaylistFlow(context, c, selected);
                    if (added && mounted) _exitSelectMode();
                  },
            icon: const Icon(Icons.playlist_add),
            label: const Text('プレイリストに追加'),
          ),
          if (playlistId != null)
            TextButton.icon(
              onPressed: selected.isEmpty
                  ? null
                  : () {
                      c.removeTracksFromPlaylist(playlistId, selected);
                      _exitSelectMode();
                    },
              icon: const Icon(Icons.remove_circle_outline),
              label: const Text('プレイリストから外す'),
            ),
          TextButton.icon(
            onPressed: selected.isEmpty
                ? null
                : () async {
                    final done = await _deleteTracksFlow(selected);
                    if (done && mounted) _exitSelectMode();
                  },
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            icon: const Icon(Icons.delete_outline),
            label: const Text('ライブラリから削除'),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: TextField(
        controller: _searchCtl,
        decoration: InputDecoration(
          isDense: true,
          border: const OutlineInputBorder(),
          prefixIcon: const Icon(Icons.search),
          hintText: '検索',
          suffixIcon: c.query.isEmpty
              ? null
              : IconButton(
                  tooltip: 'クリア',
                  icon: const Icon(Icons.clear),
                  onPressed: () {
                    _searchCtl.clear();
                    c.setQuery('');
                  },
                ),
        ),
        onChanged: c.setQuery,
      ),
    );
  }

  /// 今どの項目で絞り込んでいるかと件数。右側に並べ替えの種類と昇順/降順
  Widget _buildScopeLine() {
    final small = Theme.of(context).textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 8, 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${c.scopeLabel}　${c.visible.length}曲',
              style: small,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          PopupMenuButton<SortKey>(
            tooltip: '並べ替えの種類',
            onSelected: (k) => c.setSort(key: k),
            itemBuilder: (_) => [
              for (final k in SortKey.values)
                CheckedPopupMenuItem(
                  value: k,
                  checked: c.sortKey == k,
                  child: Text('${sortKeyTitle(k)}順'),
                ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${sortKeyTitle(c.sortKey)}順', style: small),
                  const Icon(Icons.arrow_drop_down, size: 20),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: c.ascending ? '昇順（押すと降順に切り替え）' : '降順（押すと昇順に切り替え）',
            onPressed: () => c.setSort(isAscending: !c.ascending),
            icon: Icon(c.ascending ? Icons.arrow_upward : Icons.arrow_downward),
          ),
          IconButton(
            tooltip: '複数の曲を選ぶ',
            onPressed: () => setState(() => _selectMode = true),
            icon: const Icon(Icons.checklist),
          ),
        ],
      ),
    );
  }

  Widget _buildTrackPane() {
    return Column(
      children: [
        if (c.busy) const LinearProgressIndicator(),
        _buildSearchBar(),
        _selectMode ? _buildSelectionBar() : _buildScopeLine(),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 左側のジャンプバー（並び順に合わせた見出しを押すと、その位置へ飛ぶ）
              JumpBar(entries: c.jumpEntries, onJump: _jumpTo),
              Expanded(child: _buildList()),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildList() {
    if (c.viewMode == ViewMode.playlists) {
      if (c.playlists.isEmpty) {
        return const Center(
          child: Text(
            'プレイリストがありません。\nサイドバー上部のボタンで作るか、M3U8を読み込んでください',
            textAlign: TextAlign.center,
          ),
        );
      }
      if (c.visible.isEmpty && c.query.isEmpty) {
        return const Center(
          child: Text(
            'このプレイリストには曲がありません。\n「曲」モードで曲を右クリックして追加してください',
            textAlign: TextAlign.center,
          ),
        );
      }
    }
    if (c.tracks.isEmpty) {
      return const Center(
        child: Text('曲がありません。右上の「＋」から追加してください'),
      );
    }
    if (c.visible.isEmpty) {
      return const Center(child: Text('該当する曲がありません'));
    }
    final highlight = Theme.of(context).colorScheme.primaryContainer;
    return ListView.builder(
      controller: _listCtl,
      itemExtent: _rowExtent,
      itemCount: c.visible.length,
      itemBuilder: (context, i) {
        final trackIndex = c.visible[i];
        final track = c.tracks[trackIndex];
        final isCurrent = c.current?.path == track.path;
        final isSelected = _selected.contains(track.path);
        final tile = ListTile(
          selected: isCurrent || isSelected,
          selectedTileColor: highlight,
          leading: _selectMode
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Checkbox(
                      value: isSelected,
                      onChanged: (_) => _toggleSelect(track),
                    ),
                    CoverThumb(cache: c.covers, path: track.path),
                  ],
                )
              : CoverThumb(cache: c.covers, path: track.path),
          title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: track.subtitle == null
              ? null
              : Text(track.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isCurrent) const Icon(Icons.graphic_eq, size: 18),
              if (isCurrent && track.duration != null) const SizedBox(width: 8),
              if (track.duration != null) Text(formatDuration(track.duration!)),
            ],
          ),
          onTap: _selectMode
              ? () => _toggleSelect(track)
              : () => _onTapTrack(trackIndex),
        );
        // 右クリック（デスクトップ）／長押し（タッチ）で、曲のメニューを開く
        return GestureDetector(
          onSecondaryTapUp: (d) => _openTrackMenu(d.globalPosition, track),
          onLongPressStart: (d) => _openTrackMenu(d.globalPosition, track),
          child: tile,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final isWide = MediaQuery.sizeOf(context).width >= 760;
        return Scaffold(
          drawer: isWide
              ? null
              : Drawer(
                  child: SafeArea(
                    child: GroupSidebar(
                      controller: c,
                      onSelected: () => Navigator.of(context).pop(),
                    ),
                  ),
                ),
          appBar: AppBar(
            title: Row(
              children: [
                if (isWide) ...[
                  const Text('MP3 Player'),
                  const SizedBox(width: 20),
                ],
                // 曲モード／プレイリストモードの切り替え
                SegmentedButton<ViewMode>(
                  showSelectedIcon: false,
                  style: const ButtonStyle(visualDensity: VisualDensity.compact),
                  segments: const [
                    ButtonSegment(
                      value: ViewMode.songs,
                      icon: Icon(Icons.music_note),
                      label: Text('曲'),
                    ),
                    ButtonSegment(
                      value: ViewMode.playlists,
                      icon: Icon(Icons.queue_music),
                      label: Text('プレイリスト'),
                    ),
                  ],
                  selected: {c.viewMode},
                  onSelectionChanged: (s) => c.setViewMode(s.first),
                ),
              ],
            ),
            actions: [
              PopupMenuButton<String>(
                icon: const Icon(Icons.add),
                tooltip: '曲を追加',
                onSelected: (v) {
                  switch (v) {
                    case 'files':
                      _runAdd(c.addFiles);
                    case 'folder':
                      _runAdd(c.addFolder);
                    case 'playlist':
                      importPlaylistFlow(context, c);
                    case 'reload':
                      c.reloadTracks();
                    case 'location':
                      _showLocation();
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'files', child: Text('ファイルを選んで追加')),
                  PopupMenuItem(value: 'folder', child: Text('フォルダを選んで追加')),
                  PopupMenuItem(value: 'playlist', child: Text('プレイリスト（M3U8）を読み込み')),
                  PopupMenuItem(value: 'reload', child: Text('曲を再読み込み')),
                  PopupMenuItem(value: 'location', child: Text('保存場所を表示')),
                ],
              ),
            ],
          ),
          body: isWide
              ? Row(
                  children: [
                    SizedBox(width: 300, child: GroupSidebar(controller: c)),
                    const VerticalDivider(width: 1),
                    Expanded(child: _buildTrackPane()),
                  ],
                )
              : _buildTrackPane(),
          bottomNavigationBar: _MiniPlayer(controller: c, onTap: _openPlayer),
        );
      },
    );
  }
}

/// 一覧画面の下に出る、再生中の曲の簡易表示（タップで再生画面へ）
class _MiniPlayer extends StatelessWidget {
  const _MiniPlayer({required this.controller, required this.onTap});

  final PlayerController controller;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final track = controller.current;
    if (track == null) return const SizedBox.shrink();
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ValueListenableBuilder<Duration>(
              valueListenable: controller.position,
              builder: (context, pos, _) {
                final total = controller.duration.inMilliseconds;
                return LinearProgressIndicator(
                  minHeight: 2,
                  value: total > 0
                      ? (pos.inMilliseconds / total).clamp(0.0, 1.0)
                      : 0,
                );
              },
            ),
            ListTile(
              dense: true,
              onTap: onTap,
              leading: CoverThumb(
                cache: controller.covers,
                path: track.path,
                size: 40,
              ),
              title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: track.subtitle == null
                  ? null
                  : Text(track.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: controller.isPlaying ? '一時停止' : '再生',
                    onPressed: controller.togglePlayPause,
                    icon: Icon(
                      controller.isPlaying ? Icons.pause : Icons.play_arrow,
                    ),
                  ),
                  IconButton(
                    tooltip: '次の曲',
                    onPressed: () => controller.next(),
                    icon: const Icon(Icons.skip_next),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
