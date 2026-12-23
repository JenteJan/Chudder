// Correcting a subtitle file while it plays, changing nothing on the server:
// the time map every renderer shares (Twelve Monkeys' numbers), mpv's own
// properties for it, the copy for players that cannot retime, the hint from
// a file's length; the correction remembered per file version, kept across
// a restart and dropped when the file changes; the timing notifier handing
// it to the player under the viewer's own delay and taking it off on another
// track; and the app's own drawing reading the file's time through it.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/subtitles/subtitle_cues.dart';
import 'package:chudder/models/subtitles/subtitle_text_tools.dart';
import 'package:chudder/models/subtitles/subtitle_time_map.dart';
import 'package:chudder/models/subtitles/subtitle_timing_fit.dart';
import 'package:chudder/models/subtitles/subtitle_timing_memory.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_corrected_copy.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_check.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_memory.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/subtitles/subtitle_timing_tile.dart';
import 'package:chudder/screens/video_player/components/subtitle_fixes.dart';
import 'package:chudder/screens/video_player/components/subtitle_clock.dart';
import 'package:chudder/util/background_work.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';

import 'helpers/fake_subtitle_servers.dart';

/// Twelve Monkeys: a 25 fps PAL .srt on the 23.976 fps Blu-ray, 72.05 s early.
const _pal = SubtitleRatePair(25, 23.976);
const _twelveMonkeys = SubtitleTimeMap(rate: _pal, offset: Duration(milliseconds: -72050));

Duration _s(double seconds) => Duration(microseconds: (seconds * 1e6).round());

/// A player that notes every subtitle timing it is handed, and moves
/// subtitles itself as mpv does.
class _TimingPlayer extends BasePlayer {
  final List<SubtitleTimeMap> timings = [];

  @override
  bool get supportsSubtitleDelay => true;

  @override
  Future<void> setSubtitleTiming(SubtitleTimeMap map) async => timings.add(map);

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async => model?.index ?? -1;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Player extends VideoPlayerNotifier {
  _Player(super.ref, BasePlayer player) {
    state = MediaControlsWrapper(ref: ref)..debugPlayer = player;
  }
}

/// The film as the player has it, playing [sub] (a file of [servers]).
PlaybackModel _playing(FakeVideo film, List<SubStreamModel> subs, int current) {
  final streams = MediaStreamsModel(
    defaultAudioStreamIndex: -1,
    defaultSubStreamIndex: current,
    versionStreams: [
      VersionStreamModel(
        name: 'main',
        index: 0,
        id: film.sourceId,
        defaultAudioStreamIndex: -1,
        defaultSubStreamIndex: current,
        videoStreams: const [],
        audioStreams: const [],
        subStreams: subs,
      ),
    ],
  );
  return DirectPlaybackModel(
    item: MovieModel(
      originalTitle: film.title,
      premiereDate: DateTime(2008),
      sortName: film.title,
      status: '',
      name: film.title,
      id: film.itemId,
      overview: const OverviewModel(),
      userData: const UserData(),
      parentId: null,
      playlistId: null,
      images: null,
      childCount: null,
      primaryRatio: null,
      parentImages: null,
      mediaStreams: streams,
      canDownload: null,
      canDelete: null,
    ),
    media: const Media(url: 'film'),
    mediaStreams: streams,
  );
}

SubStreamModel _subOf(SubtitleFileRef file) => SubStreamModel(
  name: 'eng',
  id: '${file.index}',
  title: 'eng',
  displayTitle: 'ENG - SUBRIP - External',
  language: file.language ?? 'eng',
  codec: 'subrip',
  isDefault: false,
  isExternal: true,
  index: file.index,
  path: file.path,
);

typedef _Setup = ({FakeSubtitleServers servers, FakeVideo film, String path});

/// A film with an English text track inside it and an .en.srt beside it
/// timed `video = file * rate.scale + offset`.
_Setup _film({SubtitleRatePair rate = _pal, double offset = -72.05}) {
  final film = FakeVideo.movie(
    itemId: 'film',
    title: 'The Film',
    folder: '/media/movies/The Film (1995)',
    baseName: 'The Film (1995)',
    embedded: ['eng'],
  );
  final servers = FakeSubtitleServers([film]);
  final reference = filmLineStarts(lines: 600, from: 120);
  servers.embeddedText[film.itemId] = {0: srtAt(reference)};
  final file = [for (final t in reference) (t - offset) / rate.scale].where((t) => t >= 0);
  final path = servers.addSubtitle(film, 'en.srt', srtAt(file));
  return (servers: servers, film: film, path: path);
}

/// Runs [body] on fake time against [setup]'s servers, with [preferences]
/// as this device's storage.
T _run<T>(
  _Setup setup,
  SharedPreferences preferences,
  Future<T> Function(ProviderContainer container) body, {
  List<Override> extra = const [],
  bool admin = true,
}) {
  return fakeAsync((time) {
    final container = ProviderContainer(
      overrides: [
        ...setup.servers.overrides(admin: admin, manageSubtitles: admin),
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...extra,
      ],
    );
    T? result;
    Object? error;
    var done = false;
    setup.servers
        .run(() => body(container))
        .then<void>((value) => result = value, onError: (Object e) => error = e)
        .whenComplete(() => done = true);
    while (!done && time.elapsed < const Duration(minutes: 30)) {
      time.elapse(const Duration(milliseconds: 250));
    }
    container.dispose();
    expect(done, isTrue);
    if (error != null) throw error!;
    return result as T;
  });
}

Future<SharedPreferences> _preferences() async {
  SharedPreferences.setMockInitialValues({});
  return SharedPreferences.getInstance();
}

final _english = lookupAppLocalizations(const Locale('en'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => backgroundWorkInline = true);
  tearDown(() => backgroundWorkInline = false);

  group('the time map', () {
    test("Twelve Monkeys: a line of the 25 fps file lands where the Blu-ray says it, and back", () {
      expect(_twelveMonkeys.scale, closeTo(25 / 23.976, 1e-12));
      // 1000 s into the file: 1042.709 s at the film's speed, 72.05 s earlier.
      expect(_twelveMonkeys.toVideo(_s(1000)).inMicroseconds / 1e6, closeTo(970.659, 0.001));
      // An hour into the file, by the end of the film: 3 min 2 s further on.
      expect(_twelveMonkeys.toVideo(_s(3600)).inMicroseconds / 1e6, closeTo(3681.704, 0.001));
      for (final t in [0.0, 61.5, 1000.0, 5400.0]) {
        expect(_twelveMonkeys.toFile(_twelveMonkeys.toVideo(_s(t))).inMicroseconds / 1e6, closeTo(t, 1e-5));
      }
      // Two seconds on screen are 2.085 s of the film.
      expect(_twelveMonkeys.toVideoSpan(_s(2)).inMicroseconds / 1e6, closeTo(2.0854, 0.0001));
    });

    test('the same as the fit: disc = file * scale + offset', () {
      final map = SubtitleTimeMap.fromFit(const SubtitleTimingFit(_pal, -72.05, 821));
      expect(map, _twelveMonkeys);
      expect(SubtitleTimeMap.identity.isIdentity, isTrue);
      expect(_twelveMonkeys.isIdentity, isFalse);
    });

    test("the viewer's own delay goes on top, in the video's time", () {
      final moved = _twelveMonkeys.withDelay(const Duration(milliseconds: 500));
      expect(moved.offset, const Duration(milliseconds: -71550));
      expect(moved.rate, _pal);
      expect(moved.toVideo(_s(1000)) - _twelveMonkeys.toVideo(_s(1000)), const Duration(milliseconds: 500));
      expect(SubtitleTimeMap.identity.withDelay(const Duration(seconds: 2)).toVideo(_s(10)), _s(12));
    });

    test("mpv's properties: sub-speed is the scale, sub-delay the offset (video = file * speed + delay)", () {
      expect(mpvSubtitleTimingProperties(_twelveMonkeys), {'sub-speed': '1.042709376', 'sub-delay': '-72.050'});
      expect(mpvSubtitleTimingProperties(_twelveMonkeys.withDelay(const Duration(milliseconds: 250))), {
        'sub-speed': '1.042709376',
        'sub-delay': '-71.800',
      });
      expect(mpvSubtitleTimingProperties(SubtitleTimeMap.identity), {'sub-speed': '1.000000000', 'sub-delay': '0.000'});
    });

    test("a corrected copy: every time through the map, the rest of the file as it was", () {
      const srt = '1\n00:16:40,000 --> 00:16:42,000\n<i>Hello</i>\n';
      final copy = retimeSubtitle(srt, SubtitleTextFormat.srt, _twelveMonkeys);
      expect(copy, '1\n00:16:10,659 --> 00:16:12,744\n<i>Hello</i>\n');
      expect(retimeSubtitle(srt, SubtitleTextFormat.srt, SubtitleTimeMap.identity), srt);
      // The in-app fix makes the same file.
      expect(const SpeedAndShiftFix(_pal, Duration(milliseconds: -72050)).map, _twelveMonkeys);
    });

    test('a file running past the end of the video by a frame-rate stretch: a hint; one that ends early: none', () {
      const runtime = Duration(minutes: 100);
      // Made for 23.976, played at 25: about 4 % long.
      // 23.976 and 24 fps are a thousandth apart: either is the same hint.
      final hint = guessSubtitleRateFromRuntime(
        lastEnd: const Duration(minutes: 98) * (25 / 23.976),
        runtime: runtime,
      )!;
      expect(hint.to, 25);
      expect(hint.from, closeTo(24, 0.03));
      // A line over the last frames is ordinary.
      expect(guessSubtitleRateFromRuntime(lastEnd: runtime + const Duration(seconds: 10), runtime: runtime), isNull);
      // Ending early says nothing: the credits, or another speed.
      expect(guessSubtitleRateFromRuntime(lastEnd: const Duration(minutes: 90), runtime: runtime), isNull);
    });

    test('a fingerprint tells two versions of a file apart', () {
      expect(
        subtitleTextFingerprint('1\n00:00:01,000 --> 00:00:02,000\nA\n'),
        subtitleTextFingerprint('1\n00:00:01,000 --> 00:00:02,000\nA\n'),
      );
      expect(subtitleTextFingerprint('a'), isNot(subtitleTextFingerprint('b')));
    });
  });

  group('the memory of a file', () {
    test('changes in quick succession all count, here and on the other devices', () async {
      final preferences = await _preferences();
      final setup = _film();
      final file = setup.servers.fileRef(setup.film, setup.path);
      final stamps = _run(setup, preferences, (container) async {
        final memory = container.read(subtitleTimingMemoryProvider.notifier);
        final fingerprint = memory.noteText(file.fixKey, setup.servers.disk[setup.path]!);
        final stamps = <DateTime>[];
        for (var i = 0; i < 20; i++) {
          memory.markNoticed(file.fixKey, fingerprint);
          stamps.add(memory.entryFor(file.fixKey)!.at);
          memory.setCorrected(
            file.fixKey,
            fingerprint,
            corrected: i.isEven,
            verdict: const SubtitleTimingNote(SubtitleTimingNoteKind.off, map: _twelveMonkeys),
          );
          stamps.add(memory.entryFor(file.fixKey)!.at);
          expect(memory.entryFor(file.fixKey)!.corrected, i.isEven);
          expect(memory.entryFor(file.fixKey)!.noticed, isTrue);
        }
        return stamps;
      });
      for (var i = 1; i < stamps.length; i++) {
        expect(stamps[i].isAfter(stamps[i - 1]), isTrue, reason: 'each later than the one it replaces');
      }
    });

    test('a correction is kept across a restart, for that version of the file only', () async {
      final preferences = await _preferences();
      final setup = _film();
      final file = setup.servers.fileRef(setup.film, setup.path);
      _run(setup, preferences, (container) async {
        await container.read(subtitleTimingChecksProvider.notifier).start(file);
        await setSubtitleCorrection(container, _english, file: file, corrected: true);
        return null;
      });
      final stored = SubtitleTimingMemory.fromMap(
        (jsonDecode(preferences.getString(subtitleTimingMemoryKey)!) as List).single,
      )!;
      expect(stored.corrected, isTrue);
      expect(stored.userId, 'user');
      expect(stored.fileKey, file.fixKey);
      expect(stored.verdict!.kind, SubtitleTimingNoteKind.off);
      // A new start: read back, and the server's file is still that version.
      final correction = _run(setup, preferences, (container) async {
        return container.read(subtitleTimingMemoryProvider.notifier).correctionFor(file);
      });
      expect(correction!.rate, _pal);
      expect(correction.offset.inMilliseconds, closeTo(-72050, 20));

      // The file changed on the server: what was known of it is dropped.
      setup.servers.disk[setup.path] = '${setup.servers.disk[setup.path]}\n9999\n02:00:00,000 --> 02:00:01,000\nNew\n';
      final (after, entry) = _run(setup, preferences, (container) async {
        final memory = container.read(subtitleTimingMemoryProvider.notifier);
        return (await memory.correctionFor(file), memory.entryFor(file.fixKey));
      });
      expect(after, isNull);
      expect(entry, isNull);
    });

    test('checked once per account: a second device knows the verdict without reading the video', () async {
      final preferences = await _preferences();
      final setup = _film();
      final file = setup.servers.fileRef(setup.film, setup.path);
      _run(setup, preferences, (container) => container.read(subtitleTimingChecksProvider.notifier).start(file));
      expect(setup.servers.embeddedReads, 1);
      // The memories as the sync brings them: the same stored list.
      final check = _run(setup, preferences, (container) async {
        await container.read(subtitleTimingChecksProvider.notifier).start(file);
        return container.read(subtitleTimingChecksProvider)[file.fixKey]!;
      });
      expect(setup.servers.embeddedReads, 1, reason: 'the track inside the video is not read again');
      expect(check.verdict!.off, isTrue);
      expect(check.verdict!.best!.rate, _pal);
    });

    test('no track to compare with: a hint from the file running past the end, never a correction', () async {
      final preferences = await _preferences();
      final setup = _film(rate: const SubtitleRatePair(23.976, 25), offset: 0);
      setup.servers.embeddedText.clear();
      setup.film.embedded.clear();
      // The film ends a few seconds after its last line; the file, made
      // for 23.976 fps, runs some 4 % past that.
      setup.film.runtime = Duration(seconds: filmLineStarts(lines: 600, from: 120).last.round() + 5);
      final file = setup.servers.fileRef(setup.film, setup.path);
      final check = _run(setup, preferences, (container) async {
        await container.read(subtitleTimingChecksProvider.notifier).start(file);
        return container.read(subtitleTimingChecksProvider)[file.fixKey]!;
      });
      expect(check.phase, SubtitleTimingCheckPhase.noReference);
      expect(check.hint, isNotNull);
      expect(check.hint!.scale, lessThan(1));
      expect(check.verdict, isNull, reason: 'nothing to fix or correct from a guess');
    });
  });

  group('playing corrected', () {
    test(
      'put on: the player gets the correction; the viewer\'s delay goes on top; another track takes it off',
      () async {
        final preferences = await _preferences();
        final setup = _film();
        final file = setup.servers.fileRef(setup.film, setup.path);
        final other = SubStreamModel(
          name: 'eng',
          id: '1',
          title: 'eng',
          displayTitle: 'ENG - SUBRIP',
          language: 'eng',
          codec: 'subrip',
          isDefault: false,
          isExternal: false,
          index: 1,
        );
        final player = _TimingPlayer();
        final timings = _run(setup, preferences, (container) async {
          await container.read(subtitleTimingChecksProvider.notifier).start(file);
          await setSubtitleCorrection(container, _english, file: file, corrected: true);
          final timing = container.read(subtitleTimingProvider.notifier);
          // The film put on with the corrected file.
          container.read(playBackModel.notifier).state = _playing(setup.film, [other, _subOf(file)], file.index);
          await Future<void>.delayed(const Duration(seconds: 2));
          await timing.set(const Duration(milliseconds: 500));
          // Another track: as its file says.
          container.read(playBackModel.notifier).state = _playing(setup.film, [other, _subOf(file)], other.index);
          await Future<void>.delayed(const Duration(seconds: 2));
          return [...player.timings];
        }, extra: [videoPlayerProvider.overrideWith((ref) => _Player(ref, player))]);
        expect(timings, hasLength(3));
        expect(timings[0].rate, _pal);
        expect(timings[0].offset.inMilliseconds, closeTo(-72050, 20));
        expect(timings[1].offset - timings[0].offset, const Duration(milliseconds: 500));
        expect(timings[1].rate, _pal);
        expect(timings[2], SubtitleTimeMap.identity);
      },
    );

    test('undone: played as the file says again, and remembered so', () async {
      final preferences = await _preferences();
      final setup = _film();
      final file = setup.servers.fileRef(setup.film, setup.path);
      final player = _TimingPlayer();
      final (timings, corrected) = _run(setup, preferences, (container) async {
        await container.read(subtitleTimingChecksProvider.notifier).start(file);
        container.read(playBackModel.notifier).state = _playing(setup.film, [_subOf(file)], file.index);
        await setSubtitleCorrection(container, _english, file: file, corrected: true);
        await setSubtitleCorrection(container, _english, file: file, corrected: false);
        return ([...player.timings], container.read(subtitleFileCorrectedProvider(file.fixKey)));
      }, extra: [videoPlayerProvider.overrideWith((ref) => _Player(ref, player))]);
      expect(timings.first.rate, _pal);
      expect(timings.last, SubtitleTimeMap.identity);
      expect(corrected, isFalse);
    });

    test('nudged on top of the correction and kept: the file gets the speed change and offset with the nudge, '
        'and plays as the file says from then on', () async {
      final preferences = await _preferences();
      final setup = _film();
      final file = setup.servers.fileRef(setup.film, setup.path);
      final original = SubtitleCueList.parse(setup.servers.disk[setup.path]!).cues;
      final player = _TimingPlayer();
      final (fix, outcome, entry, timing) = _run(setup, preferences, (container) async {
        await container.read(subtitleTimingChecksProvider.notifier).start(file);
        container.read(playBackModel.notifier).state = _playing(setup.film, [_subOf(file)], file.index);
        await setSubtitleCorrection(container, _english, file: file, corrected: true);
        final timing = container.read(subtitleTimingProvider.notifier);
        await timing.set(const Duration(milliseconds: 300));
        final fix = keptSubtitleTimingFix(container.read(subtitleTimingProvider));
        final outcome = await runSubtitleFix(container, _english, file: file, fix: fix, bakesPlayerTiming: true);
        await Future<void>.delayed(const Duration(seconds: 5));
        return (
          fix,
          outcome,
          container.read(subtitleTimingMemoryProvider.notifier).entryFor(file.fixKey),
          container.read(subtitleTimingProvider),
        );
      }, extra: [videoPlayerProvider.overrideWith((ref) => _Player(ref, player))]);
      expect(fix, isA<SpeedAndShiftFix>());
      expect(outcome, SubtitleFixOutcome.fixed);
      final kept = setup.servers.disk.entries
          .where((e) => e.key.startsWith('${setup.film.folder}/') && e.key.endsWith('.srt'))
          .map((e) => SubtitleCueList.parse(e.value).cues)
          .single;
      final moved = _twelveMonkeys.withDelay(const Duration(milliseconds: 300));
      for (final i in [0, 100, 400]) {
        expect((kept[i].start - moved.toVideo(original[i].start)).inMilliseconds.abs(), lessThanOrEqualTo(40));
      }
      // The file is right now: no correction left to put on top of it.
      expect(entry?.corrected ?? false, isFalse);
      expect(timing.delay, Duration.zero);
      expect(timing.correction, SubtitleTimeMap.identity);
    });

    test('only nudged, no correction: kept as a plain shift', () {
      const timing = SubtitleTiming(delay: Duration(milliseconds: 300));
      final fix = keptSubtitleTimingFix(timing);
      expect(fix, isA<ShiftFix>().having((f) => f.offset, 'offset', const Duration(milliseconds: 300)));
    });

    test('a player that cannot retime gets a corrected copy; a stream begun later is timed from there', () async {
      final preferences = await _preferences();
      final setup = _film();
      final file = setup.servers.fileRef(setup.film, setup.path);
      final (plain, copy, later) = _run(setup, preferences, (container) async {
        await container.read(subtitleTimingChecksProvider.notifier).start(file);
        final ref = container.read(_refProvider);
        final plain = await correctedSubtitleText(ref, file);
        await setSubtitleCorrection(container, _english, file: file, corrected: true);
        return (
          plain,
          await correctedSubtitleText(ref, file),
          subtitleFrom((await correctedSubtitleText(ref, file))!, const Duration(minutes: 10)),
        );
      });
      expect(plain, isNull, reason: 'no correction chosen: the server\'s file as it is');
      final original = SubtitleCueList.parse(setup.servers.disk[setup.path]!).cues;
      final corrected = SubtitleCueList.parse(copy!).cues;
      for (final i in [0, 100, 400]) {
        expect(
          (corrected[i].start - _twelveMonkeys.toVideo(original[i].start)).inMilliseconds.abs(),
          lessThanOrEqualTo(40),
        );
      }
      final shifted = SubtitleCueList.parse(later).cues;
      expect(shifted.last.start, corrected.last.start - const Duration(minutes: 10));
    });
  });

  test('the copies for a player that cannot retime: last playback\'s go when the next starts, all at its end',
      () async {
    final temp = await Directory.systemTemp.createTemp('corrected-copies');
    addTearDown(() => temp.delete(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => temp.path,
    );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      ),
    );
    final folder = Directory('${temp.path}/corrected-subtitles')..createSync();
    final stale = File('${folder.path}/123.srt')..writeAsStringSync('left from before');
    final setup = _film();
    final container = ProviderContainer();
    addTearDown(container.dispose);
    // Another playback starts: what the last one left goes first.
    await correctedSubtitleFiles(container.read(_refProvider), _playing(setup.film, const [], -1));
    expect(stale.existsSync(), isFalse);
    File('${folder.path}/456.srt')
      ..createSync(recursive: true)
      ..writeAsStringSync('this playback');
    await clearCorrectedSubtitleCopies();
    expect(folder.existsSync(), isFalse);
  });

  testWidgets("the app's own drawing reads the file's time through the map", (tester) async {
    final seen = <Duration>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          subtitleTimingProvider.overrideWith((ref) => _Corrected(ref)),
          mediaPlaybackProvider.overrideWith((ref) => MediaPlaybackModel(position: _s(970.659))),
        ],
        child: _ClockProbe(seen),
      ),
    );
    expect(seen.last.inMicroseconds / 1e6, closeTo(1000, 0.001));
  });
}

final _refProvider = Provider<Ref>((ref) => ref);

/// The timing with Twelve Monkeys' correction on.
class _Corrected extends SubtitleTimingNotifier {
  _Corrected(super.ref) {
    state = const SubtitleTiming(correction: _twelveMonkeys);
  }
}

/// A subtitle drawer that draws nothing, only notes the file's time it is
/// asked to show.
class _ClockProbe extends ConsumerStatefulWidget {
  const _ClockProbe(this.seen);
  final List<Duration> seen;

  @override
  ConsumerState<_ClockProbe> createState() => _ClockProbeState();
}

class _ClockProbeState extends ConsumerState<_ClockProbe> with SubtitleClock {
  @override
  Duration get maxAhead => const Duration(seconds: 1);

  @override
  Duration? nextChangeAfter(Duration now) => null;

  @override
  void showAt(Duration now) => widget.seen.add(now);

  @override
  Widget build(BuildContext context) => const SizedBox();
}
