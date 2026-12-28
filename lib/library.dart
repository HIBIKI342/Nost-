import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 検索・並べ替え用に文字を正規化する
/// （全角英数→半角、全角スペース→半角、カタカナ→ひらがな、大文字→小文字）
String normalizeText(String s) {
  final buf = StringBuffer();
  for (final r in s.runes) {
    var c = r;
    if (c >= 0xFF01 && c <= 0xFF5E) {
      c -= 0xFEE0;
    } else if (c == 0x3000) {
      c = 0x20;
    } else if (c >= 0x30A1 && c <= 0x30F6) {
      c -= 0x60;
    }
    buf.writeCharCode(c);
  }
  return buf.toString().toLowerCase();
}

/// 複数の名前が1つの文字列に入っている場合に分割する。
/// 区切りは「\」と、ID3の複数値の区切り（NUL文字）。
/// UTF-16の区切りが文字化けして現れる U+FFFD・BOM(U+FEFF) も区切りとして扱う。
/// 日本語環境で「\」と入力すると「¥」(U+00A5)・「￥」(U+FFE5)・「＼」(U+FF3C) になるため、これらも区切りとして扱う。
/// 重複（全角半角・大文字小文字の違いだけ）は1つにまとめる。
List<String> splitNames(String? raw) {
  if (raw == null) return const [];
  final seen = <String>{};
  final names = <String>[];
  for (final part in raw.split(RegExp(r'[\\\u0000\uFFFD\uFEFF\u00A5\uFFE5\uFF3C]+'))) {
    final name = part.trim();
    if (name.isEmpty) continue;
    if (seen.add(normalizeText(name))) names.add(name);
  }
  return names;
}

/// ライブラリ内の1曲
class Track {
  Track({
    required this.path,
    required this.title,
    this.artists = const [],
    this.album,
    this.trackNumber,
    this.composers = const [],
    this.arrangers = const [],
    this.year,
    this.duration,
  })  : titleKey = normalizeText(title),
        artistKeys = artists.map(normalizeText).toList(),
        albumKey = album == null ? null : normalizeText(album),
        composerKeys = composers.map(normalizeText).toList(),
        arrangerKeys = arrangers.map(normalizeText).toList(),
        searchKey = [title, ...artists, album, ...composers, ...arrangers]
            .whereType<String>()
            .map(normalizeText)
            .join(' ');

  final String path;
  final String title;
  final List<String> artists; // アーティスト（複数いれば分割済み）
  final String? album;
  final int? trackNumber;
  final List<String> composers; // 作曲者（複数いれば分割済み）
  final List<String> arrangers; // 編曲者（独自タグ・複数いれば分割済み）
  final int? year; // 年
  final Duration? duration; // 曲の長さ

  // 並べ替え用（正規化済み）
  final String titleKey;
  final List<String> artistKeys;
  final String? albumKey;
  final List<String> composerKeys;
  final List<String> arrangerKeys;

  /// 検索用（タイトル・アーティスト・アルバムを正規化してつなげたもの）
  final String searchKey;

  /// アーティストの表示用文字列（複数いれば「 / 」でつなぐ。無ければnull）
  String? get artist => artists.isEmpty ? null : artists.join(' / ');

  /// アーティスト順の並べ替え用（先頭のアーティスト）
  String? get artistSortKey => artistKeys.isEmpty ? null : artistKeys.first;

  /// ライブラリ内でのファイル名（プレイリストで曲を指すのに使う）
  String get fileName => p.basename(path);

  /// 「アルバム ・ アーティスト」の表示用文字列（どちらも無ければnull）
  String? get subtitle {
    final parts = [album, artist].whereType<String>().toList();
    return parts.isEmpty ? null : parts.join(' ・ ');
  }
}

/// カバー画像のキャッシュ（最近使ったものを最大 maxEntries 件だけメモリに保持）
class CoverCache {
  CoverCache({this.maxEntries = 200});

  final int maxEntries;
  final LinkedHashMap<String, Uint8List?> _entries = LinkedHashMap();

  /// カバー画像のバイト列を返す（無ければnull）。初回だけファイルから読む
  Uint8List? get(String path) {
    if (_entries.containsKey(path)) {
      final cached = _entries.remove(path);
      _entries[path] = cached; // 最近使った順に並べ直す
      return cached;
    }
    Uint8List? cover;
    try {
      final meta = readMetadata(File(path), getImage: true);
      if (meta.pictures.isNotEmpty) cover = meta.pictures.first.bytes;
    } catch (_) {}
    _entries[path] = cover;
    if (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
    return cover;
  }
}

/// 取り込み結果
class ImportResult {
  const ImportResult({this.added = 0, this.skipped = 0, this.failed = 0});

  final int added;
  final int skipped;
  final int failed;

  String get summary {
    final parts = <String>['$added曲を追加しました'];
    if (skipped > 0) parts.add('$skipped曲は取り込み済みのためスキップ');
    if (failed > 0) parts.add('$failed曲は失敗');
    return parts.join('（') + (parts.length > 1 ? '）' : '');
  }
}

/// アプリ専用の領域にMP3をコピーして保持するライブラリ
class MusicLibrary {
  late final Directory _dir;
  late final File _settingsFile;
  late final String _basePath;

  /// 保存先フォルダのパス（init後に使う）
  String get location => _dir.path;

  Future<void> init() async {
    final base = await getApplicationSupportDirectory();
    if (Platform.isIOS) {
      // iOSでは、PCの「Appleデバイス」アプリやファイルアプリから曲を直接入れられるよう、
      // ファイル共有できる Documents フォルダをそのままライブラリにする
      _dir = await getApplicationDocumentsDirectory();
    } else {
      _dir = Directory(p.join(base.path, 'music'));
    }
    _settingsFile = File(p.join(base.path, 'settings.json'));
    _basePath = base.path;
    if (!await _dir.exists()) {
      await _dir.create(recursive: true);
    }
  }

  /// アプリの保存フォルダにあるJSONファイルを読む。無い・壊れている場合はnull
  Future<Object?> readJson(String fileName) async {
    try {
      final file = File(p.join(_basePath, fileName));
      if (!await file.exists()) return null;
      return jsonDecode(await file.readAsString());
    } catch (_) {
      return null;
    }
  }

  /// JSONファイルを書く。途中で失敗して壊れないよう、一時ファイルに書いてから置き換える
  Future<void> writeJson(String fileName, Object data) async {
    final target = File(p.join(_basePath, fileName));
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(jsonEncode(data), flush: true);
    await tmp.rename(target.path);
  }

  /// 前回終了時の設定（並べ替え・サイドバーの状態など）を読む。無い・壊れている場合は空
  Future<Map<String, dynamic>> loadSettings() async {
    try {
      if (!await _settingsFile.exists()) return {};
      final decoded = jsonDecode(await _settingsFile.readAsString());
      return decoded is Map<String, dynamic> ? decoded : {};
    } catch (_) {
      return {};
    }
  }

  Future<void> saveSettings(Map<String, dynamic> data) async {
    await _settingsFile.writeAsString(jsonEncode(data));
  }

  bool _isMp3(String path) => path.toLowerCase().endsWith('.mp3');

  /// 保存済みの曲を読み込む（並べ替えは画面側で行う）
  Future<List<Track>> loadTracks() async {
    final tracks = <Track>[];
    // iOSでは、PCからフォルダごとコピーされることがあるので、サブフォルダの中も探す
    final entities = _dir
        .list(recursive: Platform.isIOS, followLinks: false)
        .handleError((_) {});
    await for (final entity in entities) {
      if (entity is File && _isMp3(entity.path)) {
        tracks.add(await _readTrack(entity));
      }
    }
    return tracks;
  }

  /// 編曲者として扱うタグ名のキーワード（独自タグの名前に含まれていればよい）
  static const List<String> _arrangerKeywords = ['arranger', 'arrangement', '編曲'];

  Future<Track> _readTrack(File file) async {
    String? title, album;
    var artists = const <String>[];
    var composers = const <String>[];
    var arrangers = const <String>[];
    int? trackNumber, year;
    Duration? duration;
    try {
      final meta = readAllMetadata(file, getImage: false);
      if (meta is Mp3Metadata) {
        title = _clean(meta.songName);
        // ライブラリは複数値の先頭1つしか返さないため、アーティスト(TPE1)と
        // 作曲者(TCOM)は、ID3のフレームから複数値を含めて直接読む
        final raw = readId3TextFrames(file, const {'TPE1', 'TCOM'});
        artists = splitNames(raw['TPE1']?.join('\u0000') ?? meta.leadPerformer);
        album = _clean(meta.album);
        trackNumber = meta.trackNumber;
        composers = splitNames(raw['TCOM']?.join('\u0000') ?? meta.composer);
        arrangers = splitNames(_findArranger(meta.customMetadata));
        final y = meta.year;
        if (y != null && y > 0) year = y;
        duration = _validDuration(meta.duration);
      } else {
        final common = readMetadata(file, getImage: false);
        title = _clean(common.title);
        artists = splitNames(common.artist);
        album = _clean(common.album);
        trackNumber = common.trackNumber;
        year = common.year?.year;
        duration = _validDuration(common.duration);
      }
    } catch (_) {}
    return Track(
      path: file.path,
      title: title ?? p.basenameWithoutExtension(file.path),
      artists: artists,
      album: album,
      trackNumber: trackNumber,
      composers: composers,
      arrangers: arrangers,
      year: year,
      duration: duration,
    );
  }

  /// 独自タグ（ID3のユーザー定義テキスト）の中から編曲者らしい項目を探す
  String? _findArranger(Map<String, String> custom) {
    for (final entry in custom.entries) {
      final key = entry.key.toLowerCase();
      if (_arrangerKeywords.any(key.contains)) return _clean(entry.value);
    }
    return null;
  }

  Duration? _validDuration(Duration? d) =>
      (d == null || d <= Duration.zero) ? null : d;

  String? _clean(String? s) {
    final t = s?.trim();
    return (t == null || t.isEmpty) ? null : t;
  }

  /// ファイルをライブラリにコピーする
  Future<ImportResult> importFiles(Iterable<String> sources) async {
    var added = 0, skipped = 0, failed = 0;
    for (final src in sources) {
      try {
        final file = File(src);
        final name = p.basename(src);
        var dest = File(p.join(_dir.path, name));
        if (await dest.exists()) {
          // 同名かつ同サイズなら取り込み済みとみなしてスキップ
          if (await dest.length() == await file.length()) {
            skipped++;
            continue;
          }
          dest = await _uniqueFile(name);
        }
        await file.copy(dest.path);
        added++;
      } catch (_) {
        failed++;
      }
    }
    return ImportResult(added: added, skipped: skipped, failed: failed);
  }

  /// フォルダ内（サブフォルダ含む）のMP3をまとめてコピーする
  Future<ImportResult> importFolder(String folderPath) async {
    final paths = <String>[];
    final stream = Directory(folderPath)
        .list(recursive: true, followLinks: false)
        .handleError((_) {}); // 権限のないフォルダなどは無視
    await for (final entity in stream) {
      if (entity is File && _isMp3(entity.path)) paths.add(entity.path);
    }
    return importFiles(paths);
  }

  Future<File> _uniqueFile(String name) async {
    final base = p.basenameWithoutExtension(name);
    final ext = p.extension(name);
    var i = 1;
    while (true) {
      final candidate = File(p.join(_dir.path, '$base ($i)$ext'));
      if (!await candidate.exists()) return candidate;
      i++;
    }
  }
}

int _syncsafe(List<int> b, int o) =>
    ((b[o] & 0x7F) << 21) |
    ((b[o + 1] & 0x7F) << 14) |
    ((b[o + 2] & 0x7F) << 7) |
    (b[o + 3] & 0x7F);

int _bigEndian32(List<int> b, int o) =>
    (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];

/// unsynchronisation（FF 00 → FF）を元に戻す
Uint8List _removeUnsync(Uint8List b) {
  final out = <int>[];
  for (var i = 0; i < b.length; i++) {
    out.add(b[i]);
    if (b[i] == 0xFF && i + 1 < b.length && b[i + 1] == 0) i++;
  }
  return Uint8List.fromList(out);
}

/// テキストフレームの本体を、区切り（NUL）ごとの値のリストに分けて文字列にする
List<String> _decodeId3Text(int enc, Uint8List b) {
  final values = <String>[];
  if (enc == 0 || enc == 3) {
    // ISO-8859-1 / UTF-8：1バイトの 00 で区切る
    var start = 0;
    for (var i = 0; i <= b.length; i++) {
      if (i == b.length || b[i] == 0) {
        if (i > start) {
          final part = b.sublist(start, i);
          values.add(enc == 0 ? latin1.decode(part) : utf8.decode(part, allowMalformed: true));
        }
        start = i + 1;
      }
    }
    return values;
  }
  // UTF-16（enc 1: BOM付き / enc 2: BOMなしビッグエンディアン）：2バイト境界の 00 00 で区切る
  final segments = <Uint8List>[];
  var start = 0;
  for (var i = 0; i + 1 < b.length; i += 2) {
    if (b[i] == 0 && b[i + 1] == 0) {
      segments.add(b.sublist(start, i));
      start = i + 2;
    }
  }
  if (start < b.length) segments.add(b.sublist(start));
  var littleEndian = enc == 1;
  for (final seg in segments) {
    var data = seg;
    if (enc == 1 && data.length >= 2) {
      if (data[0] == 0xFF && data[1] == 0xFE) {
        littleEndian = true;
        data = data.sublist(2);
      } else if (data[0] == 0xFE && data[1] == 0xFF) {
        littleEndian = false;
        data = data.sublist(2);
      }
    }
    final units = <int>[];
    for (var j = 0; j + 1 < data.length; j += 2) {
      units.add(littleEndian ? data[j] | (data[j + 1] << 8) : (data[j] << 8) | data[j + 1]);
    }
    final text = String.fromCharCodes(units);
    if (text.isNotEmpty) values.add(text);
  }
  return values;
}

/// ID3v2.3 / v2.4 のタグから、指定したテキストフレーム（TPE1・TCOMなど）を
/// 複数値のまま取り出す。読めなかった場合は空のMapを返す（呼び出し側が代わりの値を使う）。
/// タグ全体を読み込まず、必要なフレームの位置だけを読むので高速。
Map<String, List<String>> readId3TextFrames(File file, Set<String> wanted) {
  final result = <String, List<String>>{};
  RandomAccessFile? raf;
  try {
    raf = file.openSync();
    final header = raf.readSync(10);
    if (header.length < 10 ||
        header[0] != 0x49 ||
        header[1] != 0x44 ||
        header[2] != 0x33) {
      return result; // ID3v2タグが無い
    }
    final version = header[3];
    if (version != 3 && version != 4) return result; // v2.3 / v2.4 のみ対応
    final flags = header[5];
    if (version == 3 && (flags & 0x80) != 0) return result; // タグ全体のunsyncは非対応
    final end = 10 + _syncsafe(header, 6);
    var pos = 10;
    if ((flags & 0x40) != 0) {
      // 拡張ヘッダーを読み飛ばす
      final ext = raf.readSync(4);
      if (ext.length < 4) return result;
      pos += version == 4 ? _syncsafe(ext, 0) : _bigEndian32(ext, 0) + 4;
    }
    while (pos + 10 <= end) {
      raf.setPositionSync(pos);
      final fh = raf.readSync(10);
      if (fh.length < 10 || fh[0] == 0) break; // パディングに到達
      final validId = fh
          .sublist(0, 4)
          .every((c) => (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A));
      if (!validId) break;
      final id = String.fromCharCodes(fh.sublist(0, 4));
      final size = version == 4 ? _syncsafe(fh, 4) : _bigEndian32(fh, 4);
      final bodyStart = pos + 10;
      if (size < 0 || bodyStart + size > end) break;
      if (wanted.contains(id) && size > 1 && size <= 65536) {
        final fmt = fh[9]; // フレームの形式フラグ
        final skip = version == 4 ? (fmt & 0x0C) != 0 : (fmt & 0xC0) != 0; // 圧縮・暗号化
        if (!skip) {
          raf.setPositionSync(bodyStart);
          var data = raf.readSync(size);
          if (version == 4 && (fmt & 0x02) != 0) data = _removeUnsync(data);
          var offset = 0;
          if (version == 4) {
            if ((fmt & 0x40) != 0) offset += 1; // グループ識別子
            if ((fmt & 0x01) != 0) offset += 4; // データ長インジケータ
          } else if ((fmt & 0x20) != 0) {
            offset += 1; // グループ識別子
          }
          if (data.length > offset + 1) {
            final values = _decodeId3Text(data[offset], data.sublist(offset + 1));
            result.putIfAbsent(id, () => []).addAll(values);
          }
        }
      }
      pos = bodyStart + size;
    }
  } catch (_) {
    // 読めなかった場合は、ある分だけを返す
  } finally {
    raf?.closeSync();
  }
  return result;
}

/// 区切り文字などの特殊な文字を <U+XXXX> の形で見えるようにする
String _visualize(String? s) {
  if (s == null) return '（なし）';
  final buf = StringBuffer();
  for (final r in s.runes) {
    final special = r < 0x20 ||
        r == 0x5C || // バックスラッシュ
        r == 0x2F || // スラッシュ
        r == 0x3B || // セミコロン
        r == 0xA5 || // ¥（半角の円記号）
        r == 0xFFE5 || // ￥（全角の円記号）
        r == 0xFF3C || // ＼（全角のバックスラッシュ）
        r == 0xFEFF ||
        r == 0xFFFD ||
        r == 0x200B;
    if (special) {
      buf.write('<U+${r.toRadixString(16).toUpperCase().padLeft(4, '0')}>');
    } else {
      buf.writeCharCode(r);
    }
  }
  return buf.toString();
}

/// 曲のタグ情報を文字列で返す（区切り文字などの保存状態を調べる用）
String describeTags(String path) {
  try {
    final meta = readAllMetadata(File(path), getImage: false);
    final buf = StringBuffer();
    if (meta is Mp3Metadata) {
      buf.writeln('【区切り文字の確認】（特殊な文字は <U+XXXX> で表示）');
      final raw = readId3TextFrames(File(path), const {'TPE1', 'TCOM'});
      for (final e in raw.entries) {
        buf.writeln(
          '生のID3 ${e.key}: ${e.value.map(_visualize).join(' | ')}（${e.value.length}個の値）',
        );
      }
      buf.writeln('アーティスト(TPE1): ${_visualize(meta.leadPerformer)}');
      buf.writeln('アルバムアーティスト(TPE2): ${_visualize(meta.bandOrOrchestra)}');
      buf.writeln('作曲者(TCOM): ${_visualize(meta.composer)}');
      for (final e in meta.customMetadata.entries) {
        buf.writeln('独自タグ ${e.key}: ${_visualize(e.value)}');
      }
      buf.writeln();
      buf.writeln('【全タグ】');
    }
    buf.write(meta.toString());
    final text = buf.toString();
    return text.length > 6000 ? '${text.substring(0, 6000)}\n…（以下省略）' : text;
  } catch (e) {
    return 'タグを読めませんでした: $e';
  }
}
