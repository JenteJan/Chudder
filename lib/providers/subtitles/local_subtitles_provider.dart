import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' show CultureDto;
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/providers/shared_provider.dart';

/// Subtitle stream numbers at or below this are files on this device, not
/// streams the server lists. Far from any number the server hands out, and
/// from -1, which is "off".
const int kLocalSubtitleIndexBase = -1000;

/// [index] as the server may be told it: a file on this device is nothing
/// the server knows, so it hears "off" - asked to play stream -1001 it could
/// start a transcode for a subtitle it has never seen.
int? serverSubtitleIndex(int? index) => index != null && index <= kLocalSubtitleIndexBase ? -1 : index;

extension LocalSubStream on SubStreamModel {
  /// A subtitle file kept on this device rather than on the server.
  bool get isLocalFile => index <= kLocalSubtitleIndexBase;
}

/// A subtitle file kept on this device for one video: one added by hand, or
/// a fixed copy made where this account may not change the server's.
class LocalSubtitle {
  const LocalSubtitle({
    required this.number,
    required this.sourceId,
    required this.path,
    required this.format,
    required this.label,
    this.language = '',
    this.forced = false,
    this.hearingImpaired = false,
  });

  /// Unique on this device; the stream's index comes from it.
  final int number;

  /// The media source (the video file) it belongs to.
  final String sourceId;
  final String path;

  /// srt, vtt or ass.
  final String format;
  final String label;

  /// Three letters, as the server lists languages; empty when unknown.
  final String language;
  final bool forced;
  final bool hearingImpaired;

  int get index => kLocalSubtitleIndexBase - number;

  SubStreamModel toStream() => SubStreamModel(
    name: label,
    id: 'local-$number',
    title: label,
    displayTitle: label,
    language: language,
    url: path,
    path: path,
    codec: format,
    isDefault: false,
    isExternal: true,
    index: index,
    supportsExternalStream: true,
  );

  Map<String, dynamic> toJson() => {
    'number': number,
    'sourceId': sourceId,
    'path': path,
    'format': format,
    'label': label,
    'language': language,
    'forced': forced,
    'hearingImpaired': hearingImpaired,
  };

  static LocalSubtitle? fromJson(Object? json) {
    if (json is! Map) return null;
    final number = json['number'], sourceId = json['sourceId'], path = json['path'];
    if (number is! int || sourceId is! String || path is! String) return null;
    return LocalSubtitle(
      number: number,
      sourceId: sourceId,
      path: path,
      format: json['format'] as String? ?? 'srt',
      label: json['label'] as String? ?? p.basename(path),
      language: json['language'] as String? ?? '',
      forced: json['forced'] == true,
      hearingImpaired: json['hearingImpaired'] == true,
    );
  }
}

final localSubtitlesProvider = StateNotifierProvider<LocalSubtitlesNotifier, List<LocalSubtitle>>(
  (ref) => LocalSubtitlesNotifier(ref),
);

/// The subtitle files kept on this device, remembered across starts. The
/// files themselves live in the app's own folder, copied there, so a file
/// moved or deleted where it was picked from goes on playing.
class LocalSubtitlesNotifier extends StateNotifier<List<LocalSubtitle>> {
  LocalSubtitlesNotifier(this.ref) : super(const []) {
    state = _load();
  }

  final Ref ref;

  static const _key = 'localSubtitles';

  /// Where the copies go; overridable for tests.
  static Future<Directory> Function() folder = () async =>
      Directory(p.join((await getApplicationSupportDirectory()).path, 'local_subtitles'));

  List<LocalSubtitle> _load() {
    try {
      final raw = ref.read(sharedPreferencesProvider).getString(_key);
      if (raw == null) return const [];
      return (jsonDecode(raw) as List).map(LocalSubtitle.fromJson).nonNulls.toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _save() async =>
      ref.read(sharedPreferencesProvider).setString(_key, jsonEncode(state.map((s) => s.toJson()).toList()));

  List<LocalSubtitle> forSource(String? sourceId) =>
      sourceId == null ? const [] : state.where((s) => s.sourceId == sourceId).toList();

  /// Keeps [text] as a subtitle of [sourceId]. With [replacing] - a fixed
  /// copy of a file already kept here - that one is rewritten instead.
  Future<LocalSubtitle> add({
    required String sourceId,
    required String text,
    required String format,
    required String label,
    String language = '',
    bool forced = false,
    bool hearingImpaired = false,
    LocalSubtitle? replacing,
  }) async {
    if (replacing != null) {
      await File(replacing.path).writeAsString(text);
      final updated = LocalSubtitle(
        number: replacing.number,
        sourceId: replacing.sourceId,
        path: replacing.path,
        format: replacing.format,
        label: label,
        language: language,
        forced: forced,
        hearingImpaired: hearingImpaired,
      );
      state = [for (final s in state) s.number == replacing.number ? updated : s];
      await _save();
      return updated;
    }
    final number = state.fold<int>(0, (high, s) => s.number > high ? s.number : high) + 1;
    final dir = Directory(p.join((await folder()).path, _safe(sourceId)));
    await dir.create(recursive: true);
    // The number in the name: the player keeps loaded files by name, and a
    // new copy must not be taken for the one before it.
    final file = File(p.join(dir.path, '$number.${language.isEmpty ? 'und' : language}.$format'));
    await file.writeAsString(text);
    final added = LocalSubtitle(
      number: number,
      sourceId: sourceId,
      path: file.path,
      format: format,
      label: label,
      language: language,
      forced: forced,
      hearingImpaired: hearingImpaired,
    );
    state = [...state, added];
    await _save();
    return added;
  }

  Future<void> remove(LocalSubtitle subtitle) async {
    state = state.where((s) => s.number != subtitle.number).toList();
    await _save();
    try {
      await File(subtitle.path).delete();
    } catch (_) {
      // Gone already.
    }
  }

  LocalSubtitle? byIndex(int index) => state.where((s) => s.index == index).firstOrNull;

  static String _safe(String value) => value.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
}

/// The language in a subtitle file's name - `Film.2010.nl.srt`,
/// `Film.eng.forced.srt` - as the three letters the server uses, or empty.
String guessSubtitleLanguage(String fileName, List<CultureDto> cultures) {
  final parts = p.basenameWithoutExtension(fileName).toLowerCase().split(RegExp(r'[._ -]'));
  for (final part in parts.reversed) {
    if (part.length != 2 && part.length != 3) continue;
    for (final culture in cultures) {
      final three = culture.threeLetterISOLanguageName?.toLowerCase();
      if (three == null) continue;
      if (part == culture.twoLetterISOLanguageName?.toLowerCase() ||
          part == three ||
          (culture.threeLetterISOLanguageNames ?? const []).any((n) => n.toLowerCase() == part)) {
        return three;
      }
    }
  }
  return '';
}
