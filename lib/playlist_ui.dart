import 'package:flutter/material.dart';

import 'library.dart';
import 'player_controller.dart';

/// 名前の入力ダイアログ。キャンセルや空欄のときはnull
Future<String?> promptPlaylistName(
  BuildContext context, {
  required String title,
  String initial = '',
}) async {
  final result = await showDialog<String>(
    context: context,
    builder: (_) => _NameDialog(title: title, initial: initial),
  );
  final name = result?.trim();
  return (name == null || name.isEmpty) ? null : name;
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.initial});

  final String title;
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _ctl = TextEditingController(text: widget.initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.initial.length);

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 360,
        child: TextField(
          controller: _ctl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'プレイリスト名'),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctl.text),
          child: const Text('OK'),
        ),
      ],
    );
  }
}

/// 確認ダイアログ
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String okLabel = 'OK',
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(okLabel),
        ),
      ],
    ),
  );
  return ok ?? false;
}

void showSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

const String _newPlaylistChoice = '\u0000new';

/// 曲を追加するプレイリストを選ぶ（または新しく作る）ダイアログを出して、追加まで行う。
/// 追加した（または新規作成した）ときはtrue、キャンセルしたときはfalse
Future<bool> addTracksToPlaylistFlow(
  BuildContext context,
  PlayerController c,
  List<Track> tracks,
) async {
  if (tracks.isEmpty) return false;
  final choice = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('${tracks.length}曲をプレイリストに追加'),
      content: SizedBox(
        width: 360,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 400),
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                leading: const Icon(Icons.add),
                title: const Text('新しいプレイリストを作る…'),
                onTap: () => Navigator.of(ctx).pop(_newPlaylistChoice),
              ),
              const Divider(height: 1),
              for (final pl in c.playlists)
                ListTile(
                  leading: const Icon(Icons.queue_music),
                  title: Text(pl.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${pl.files.length}曲'),
                  onTap: () => Navigator.of(ctx).pop(pl.id),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('キャンセル'),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return false;

  if (choice == _newPlaylistChoice) {
    final name = await promptPlaylistName(context, title: '新しいプレイリスト');
    if (name == null || !context.mounted) return false;
    final pl = c.createPlaylist(name, tracks: tracks);
    showSnack(context, '「${pl.name}」を作成し、${pl.files.length}曲を追加しました');
    return true;
  }
  final pl = c.playlists.firstWhere((p) => p.id == choice);
  final added = c.addTracksToPlaylist(choice, tracks);
  final skipped = tracks.length - added;
  showSnack(
    context,
    '「${pl.name}」に$added曲を追加しました${skipped > 0 ? '（$skipped曲は追加済み）' : ''}',
  );
  return true;
}

/// M3U8ファイルを選んでプレイリストとして読み込む
Future<void> importPlaylistFlow(BuildContext context, PlayerController c) async {
  final result = await c.importPlaylist();
  if (result == null || !context.mounted) return;
  final pl = result.playlist;
  if (pl != null) c.showPlaylist(pl.id);

  if (pl != null && result.missing.isEmpty) {
    showSnack(context, '「${pl.name}」を読み込みました（${result.added}曲）');
    return;
  }
  final head = pl == null
      ? 'ライブラリに見つかる曲が1曲もなかったため、プレイリストは作成しませんでした。'
      : '「${pl.name}」を読み込みました。${result.added}曲を追加しました。';
  final shown = result.missing.take(30).toList();
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('読み込み結果'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: SelectableText(
            '$head\n\nライブラリに見つからなかった曲（${result.missing.length}曲）:\n'
            '${shown.join('\n')}'
            '${result.missing.length > shown.length ? '\n…ほか${result.missing.length - shown.length}曲' : ''}\n\n'
            '曲はファイル名で照合しています。先に、その曲をライブラリに取り込んでください。',
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('閉じる'),
        ),
      ],
    ),
  );
}

/// プレイリストをM3U8として書き出す
Future<void> exportPlaylistFlow(
  BuildContext context,
  PlayerController c,
  String playlistId,
) async {
  final path = await c.exportPlaylist(playlistId);
  if (path == null || !context.mounted) return;
  showSnack(context, '書き出しました: $path');
}
