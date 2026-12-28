import 'package:flutter/material.dart';

import 'library.dart';
import 'player_controller.dart';
import 'playlist_ui.dart';

/// 一覧用の小さなカバー画像（無ければ音符アイコン）
class CoverThumb extends StatelessWidget {
  const CoverThumb({
    super.key,
    required this.cache,
    required this.path,
    this.size = 44,
  });

  final CoverCache cache;
  final String path;
  final double size;

  @override
  Widget build(BuildContext context) {
    final bytes = cache.get(path);
    final placeholder = Container(
      width: size,
      height: size,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Icon(Icons.music_note, size: size * 0.5),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: bytes == null
          ? placeholder
          : Image.memory(
              bytes,
              width: size,
              height: size,
              fit: BoxFit.cover,
              // 表示サイズに合わせて小さくデコードし、メモリを節約する
              cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => placeholder,
            ),
    );
  }
}

/// サイドバー項目の画像。グループ内の曲のカバー画像（無ければアイコン）
class GroupCover extends StatelessWidget {
  const GroupCover({
    super.key,
    required this.cache,
    required this.entry,
    required this.groupBy,
    this.size = 48,
  });

  final CoverCache cache;
  final GroupEntry entry;
  final GroupBy groupBy;
  final double size;

  @override
  Widget build(BuildContext context) {
    for (final path in entry.coverPaths) {
      if (cache.get(path) != null) {
        return CoverThumb(cache: cache, path: path, size: size);
      }
    }
    final IconData icon;
    if (entry.key == null) {
      icon = Icons.library_music;
    } else if (entry.key == kUnknownGroup) {
      icon = Icons.help_outline;
    } else {
      icon = switch (groupBy) {
        GroupBy.artist => Icons.person,
        GroupBy.album => Icons.album,
        GroupBy.composer => Icons.history_edu,
        GroupBy.arranger => Icons.tune,
        GroupBy.year => Icons.calendar_today,
        GroupBy.playlist => Icons.queue_music,
      };
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: size,
        height: size,
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Icon(icon, size: size * 0.5),
      ),
    );
  }
}

/// サイドバー：アーティスト／アルバムの一覧。選ぶと右側の曲一覧がその項目の曲だけになる
class GroupSidebar extends StatelessWidget {
  const GroupSidebar({super.key, required this.controller, this.onSelected});

  final PlayerController controller;

  /// 項目を選んだあとに呼ばれる（ドロワーを閉じる用）
  final VoidCallback? onSelected;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final highlight = Theme.of(context).colorScheme.primaryContainer;
    return Column(
      children: [
        _buildHeader(context),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            itemExtent: 64,
            itemCount: c.groups.length,
            itemBuilder: (context, i) {
              final g = c.groups[i];
              return ListTile(
                dense: true,
                selected: g.key == c.selectedKey,
                selectedTileColor: highlight,
                leading: GroupCover(cache: c.covers, entry: g, groupBy: c.groupBy),
                title: Text(g.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('${g.count} トラック'),
                trailing: _isPlaylistItem(g) ? _playlistMenu(context, g) : null,
                onTap: () {
                  c.selectGroup(g.key);
                  onSelected?.call();
                },
              );
            },
          ),
        ),
      ],
    );
  }

  bool _isPlaylistItem(GroupEntry g) =>
      controller.groupBy == GroupBy.playlist &&
      g.key != null &&
      g.key != kUnknownGroup;

  Widget _playlistMenu(BuildContext context, GroupEntry g) {
    return PopupMenuButton<String>(
      tooltip: 'プレイリストの操作',
      onSelected: (v) => _onPlaylistAction(context, v, g),
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'rename', child: Text('名前を変更')),
        PopupMenuItem(value: 'export', child: Text('M3U8に書き出し')),
        PopupMenuItem(value: 'delete', child: Text('削除')),
      ],
    );
  }

  Future<void> _onPlaylistAction(
    BuildContext context,
    String action,
    GroupEntry g,
  ) async {
    final id = g.key!;
    switch (action) {
      case 'rename':
        final name = await promptPlaylistName(
          context,
          title: 'プレイリスト名を変更',
          initial: g.label,
        );
        if (name != null) controller.renamePlaylist(id, name);
      case 'export':
        await exportPlaylistFlow(context, controller, id);
      case 'delete':
        final ok = await confirmDialog(
          context,
          title: 'プレイリストを削除',
          message: '「${g.label}」を削除しますか？（曲そのものは削除されません）',
          okLabel: '削除',
        );
        if (ok) controller.deletePlaylist(id);
    }
  }

  Future<void> _createPlaylist(BuildContext context) async {
    final name = await promptPlaylistName(context, title: '新しいプレイリスト');
    if (name == null) return;
    final pl = controller.createPlaylist(name);
    controller.showPlaylist(pl.id);
  }

  /// 見出し。曲モードでは、タップで分類（アルバム／年代／…）を切り替える。
  /// プレイリストモードでは、プレイリストの作成・読み込みボタンを出す。右の矢印は昇順／降順の切り替え
  Widget _buildHeader(BuildContext context) {
    final isPlaylist = controller.groupBy == GroupBy.playlist;
    final title = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Row(
        children: [
          Text(
            controller.groupByLabel,
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          if (!isPlaylist) const Icon(Icons.arrow_drop_down),
        ],
      ),
    );
    return Row(
      children: [
        Expanded(
          child: isPlaylist
              ? title
              : PopupMenuButton<GroupBy>(
                  tooltip: '表示する項目を切り替え',
                  onSelected: controller.setGroupBy,
                  itemBuilder: (_) => [
                    for (final g in GroupBy.values)
                      if (g != GroupBy.playlist)
                        CheckedPopupMenuItem(
                          value: g,
                          checked: controller.groupBy == g,
                          child: Text(groupByTitle(g)),
                        ),
                  ],
                  child: title,
                ),
        ),
        if (isPlaylist) ...[
          IconButton(
            tooltip: '新しいプレイリストを作る',
            onPressed: () => _createPlaylist(context),
            icon: const Icon(Icons.playlist_add),
          ),
          IconButton(
            tooltip: 'プレイリスト（M3U8）を読み込む',
            onPressed: () => importPlaylistFlow(context, controller),
            icon: const Icon(Icons.file_open),
          ),
        ],
        IconButton(
          tooltip: controller.groupAscending
              ? '昇順（押すと降順に切り替え）'
              : '降順（押すと昇順に切り替え）',
          onPressed: controller.toggleGroupOrder,
          icon: Icon(
            controller.groupAscending ? Icons.arrow_upward : Icons.arrow_downward,
          ),
        ),
      ],
    );
  }
}
