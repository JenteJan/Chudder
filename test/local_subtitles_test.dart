// Subtitles kept on this device: added by hand, or a fixed copy made where
// the account may not change the server's files.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' show CultureDto;
import 'package:chudder/models/subtitles/subtitle_text_tools.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/subtitles/local_subtitles_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';

const _srt = '1\n00:00:01,000 --> 00:00:02,000\nHello\n\n';

void main() {
  late Directory dir;
  late SharedPreferences preferences;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('local_subs');
    LocalSubtitlesNotifier.folder = () async => dir;
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });
  tearDown(() => dir.delete(recursive: true));

  ProviderContainer make() {
    final container = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(preferences)]);
    addTearDown(container.dispose);
    return container;
  }

  test('a kept subtitle is a stream of its video, remembered across starts, and gone when removed', () async {
    final container = make();
    final store = container.read(localSubtitlesProvider.notifier);
    final kept = await store.add(sourceId: 'film', text: _srt, format: 'srt', label: 'Film.nl', language: 'dut');
    expect(File(kept.path).readAsStringSync(), _srt);
    final stream = kept.toStream();
    expect(stream.index, lessThanOrEqualTo(kLocalSubtitleIndexBase));
    expect(stream.isLocalFile, isTrue);
    expect(stream.isExternal, isTrue);
    expect(stream.url, kept.path);
    expect(store.forSource('film').single.number, kept.number);
    expect(store.forSource('other'), isEmpty);

    final again = make().read(localSubtitlesProvider.notifier);
    expect(again.forSource('film').single.path, kept.path, reason: 'not remembered');

    await again.remove(again.forSource('film').single);
    expect(again.forSource('film'), isEmpty);
    expect(File(kept.path).existsSync(), isFalse);
  });

  test('the server never hears of a file on this device', () {
    expect(serverSubtitleIndex(kLocalSubtitleIndexBase - 3), -1);
    expect(serverSubtitleIndex(4), 4);
    expect(serverSubtitleIndex(-1), -1);
    expect(serverSubtitleIndex(null), isNull);
  });

  test('a fix with no leave to change the server keeps a copy here; on a copy here, rewrites it', () async {
    final container = make();
    final store = container.read(localSubtitlesProvider.notifier);
    final kept = await store.add(sourceId: 'film', text: _srt, format: 'srt', label: 'Film', language: 'eng');
    final file = SubtitleFileRef(
      itemId: 'film',
      mediaSourceId: 'film',
      index: kept.index,
      path: kept.path,
      codec: 'srt',
      language: 'eng',
    );
    final plan = SubtitleFixPlan(file: file);
    expect(plan.keepsLocal, isTrue);
    expect(plan.supports(const ShiftFix(Duration(seconds: 2))), isTrue);
    expect(plan.leavesCopy(const ShiftFix(Duration(seconds: 2))), isFalse);

    final result = await container.read(subtitleFixServiceProvider).apply(plan, const ShiftFix(Duration(seconds: 2)));
    expect(result.local, isTrue);
    expect(result.inPlace, isTrue);
    expect(store.state, hasLength(1), reason: 'a second copy where the one here should have been rewritten');
    expect(File(kept.path).readAsStringSync(), contains('00:00:03,000 --> 00:00:04,000'));

    // A server subtitle, for an account that may not upload: the copy goes here.
    const server = SubtitleFileRef(itemId: 'film', index: 3, path: '/media/film.en.srt', codec: 'srt');
    expect(const SubtitleFixPlan(file: server).keepsLocal, isTrue);
    expect(const SubtitleFixPlan(file: server, canUpload: true).keepsLocal, isFalse);
    expect(
      const SubtitleFixPlan(
        file: SubtitleFileRef(itemId: 'film', index: 3, codec: 'pgssub'),
      ).keepsLocal,
      isFalse,
      reason: 'a picture subtitle cannot be rewritten',
    );
  });

  test('the language in a file name, as the server spells it', () {
    final cultures = [
      const CultureDto(
        name: 'Dutch',
        displayName: 'Dutch',
        twoLetterISOLanguageName: 'nl',
        threeLetterISOLanguageName: 'dut',
      ),
      const CultureDto(
        name: 'English',
        displayName: 'English',
        twoLetterISOLanguageName: 'en',
        threeLetterISOLanguageName: 'eng',
      ),
    ];
    expect(guessSubtitleLanguage('Film.2010.1080p.nl.srt', cultures), 'dut');
    expect(guessSubtitleLanguage('Film.eng.forced.srt', cultures), 'eng');
    expect(guessSubtitleLanguage('Film.srt', cultures), '');
  });

  test('an older file in Latin-1 reads, and a BOM does not end up in the text', () {
    expect(decodeSubtitleBytes(latin1.encode('café')), 'café');
    expect(decodeSubtitleBytes([0xEF, 0xBB, 0xBF, ...utf8.encode('één')]), 'één');
    expect(subtitleTextFormatOf('.ssa'), SubtitleTextFormat.ass);
  });
}
