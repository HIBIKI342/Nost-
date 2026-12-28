import 'dart:convert';

import 'library.dart';

/// プレイリスト。曲はライブラリ内のファイル名で指す（保存場所のパスは覚えない）
class Playlist {
  Playlist({required this.id, required this.name, List<String>? files})
      : files = files ?? [];

  final String id;
  String name;

  /// ライブラリ内のファイル名（追加した順）
  final List<String> files;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'files': files};

  static Playlist? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    if (id is! String || name is! String) return null;
    final files = json['files'];
    return Playlist(
      id: id,
      name: name,
      files: files is List ? files.whereType<String>().toList() : [],
    );
  }
}

/// プレイリスト読み込みの結果
class PlaylistImportResult {
  const PlaylistImportResult({
    required this.playlist,
    required this.total,
    required this.added,
    required this.missing,
  });

  /// 作成したプレイリスト（1曲も見つからなかった場合はnull）
  final Playlist? playlist;

  /// M3U8に書かれていた曲数
  final int total;

  /// ライブラリで見つかって、プレイリストに入った曲数
  final int added;

  /// ライブラリに見つからなかったファイル名
  final List<String> missing;
}

String _oneLine(String s) => s.replaceAll(RegExp(r'[\r\n]+'), ' ');

/// M3U8（UTF-8）の本文を作る。曲はファイル名だけを書く
String buildM3u8(Playlist playlist, Map<String, Track> tracksByLowerName) {
  final buf = StringBuffer('#EXTM3U\n');
  for (final file in playlist.files) {
    final t = tracksByLowerName[file.toLowerCase()];
    if (t != null) {
      final seconds = t.duration?.inSeconds ?? -1;
      final artist = t.artist == null ? '' : '${_oneLine(t.artist!)} - ';
      buf.writeln('#EXTINF:$seconds,$artist${_oneLine(t.title)}');
    }
    buf.writeln(file);
  }
  return buf.toString();
}

/// M3U / M3U8 の本文から、曲のファイル名（パスの最後の部分）を順に取り出す
List<String> parseM3uFileNames(String text) {
  final names = <String>[];
  final body = text.replaceFirst('\uFEFF', ''); // BOMを取り除く
  for (final raw in const LineSplitter().convert(body)) {
    var line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.toLowerCase().startsWith('file:')) {
      line = Uri.decodeFull(line.replaceFirst(RegExp(r'^file:/*', caseSensitive: false), ''));
    }
    final name = line.split(RegExp(r'[\\/]')).last.trim();
    if (name.isNotEmpty) names.add(name);
  }
  return names;
}
