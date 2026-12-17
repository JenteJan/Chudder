// The check while watching, on fake time against a fake Jellyfin and Bazarr:
// it waits for twenty undisturbed seconds of the film, checks the playing
// file once, says so in a notice - "fix the file" to who can, "correct while
// playing" to who cannot - once per file and account; a reminder to fix a
// file that is only corrected comes once a session; a picture track is not
// downloaded on mobile data.

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/subtitles/subtitle_time_map.dart';
import 'package:chudder/models/subtitles/subtitle_timing_fit.dart';
import 'package:chudder/models/subtitles/subtitle_timing_memory.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_memory.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_watch.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/background_work.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/base_player.dart';

import 'helpers/fake_subtitle_servers.dart';

const _pal = SubtitleRatePair(25, 23.976);

class _QuietPlayer extends BasePlayer {
  @override
  bool get supportsSubtitleDelay => true;

  @override
  Future<void> setSubtitleTiming(SubtitleTimeMap map) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Player extends VideoPlayerNotifier {
  _Player(super.ref) {
    state = MediaControlsWrapper(ref: ref)..debugPlayer = _QuietPlayer();
  }
}

class _Network extends ConnectivityStatus {
  _Network(this.connection);
  final ConnectionState connection;

  @override
  ConnectionState build() => connection;
}

typedef _Setup = ({FakeSubtitleServers servers, FakeVideo film, SubtitleFileRef file});

_Setup _film({bool pictures = false}) {
  final film = FakeVideo.movie(
    itemId: 'film',
    title: 'The Film',
    folder: '/media/movies/The Film (1995)',
    baseName: 'The Film (1995)',
    embedded: ['eng'],
  )..embeddedPictures = pictures;
  final servers = FakeSubtitleServers([film]);
  final reference = filmLineStarts(lines: 600, from: 120);
  servers.embeddedText[film.itemId] = {0: srtAt(reference)};
  if (pictures) servers.embeddedBytes[film.itemId] = {0: supAt(reference)};
  final path = servers.addSubtitle(film, 'en.srt', srtAt([for (final t in reference) (t + 72.05) / _pal.scale]));
  return (servers: servers, film: film, file: servers.fileRef(film, path));
}

PlaybackModel _playing(_Setup setup) {
  final sub = SubStreamModel(
    name: 'eng',
    id: '${setup.file.index}',
    title: 'eng',
    displayTitle: 'ENG - SUBRIP - External',
    language: 'eng',
    codec: 'subrip',
    isDefault: false,
    isExternal: true,
    index: setup.file.index,
    path: setup.file.path,
  );
  final streams = MediaStreamsModel(
    defaultAudioStreamIndex: -1,
    defaultSubStreamIndex: sub.index,
    versionStreams: [
      VersionStreamModel(
        name: 'main',
        index: 0,
        id: setup.film.sourceId,
        defaultAudioStreamIndex: -1,
        defaultSubStreamIndex: sub.index,
        videoStreams: const [],
        audioStreams: const [],
        subStreams: [sub],
      ),
    ],
  );
  return DirectPlaybackModel(
    item: MovieModel(
      originalTitle: 'The Film',
      premiereDate: DateTime(1995),
      sortName: 'The Film',
      status: '',
      name: 'The Film',
      id: setup.film.itemId,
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

/// What the watch said, second by second, while the film played for
/// [seconds] - with a seek at [seekAt], if given - and the notice at the end.
typedef _Watched = ({List<SubtitleTimingNotice?> notices, int readsAt19, SubtitleTimingNotice? noticeAt19});

_Watched _watch(
  _Setup setup,
  SharedPreferences preferences, {
  int seconds = 40,
  int? seekAt,
  bool canFix = true,
  ConnectionState network = ConnectionState.wifi,
  bool serverAtHome = true,
  void Function(ProviderContainer container)? before,
  void Function(ProviderContainer container, int second)? everySecond,
}) {
  return fakeAsync((time) {
    final container = ProviderContainer(
      overrides: [
        ...setup.servers.overrides(admin: canFix, manageSubtitles: canFix, bazarrConnected: canFix),
        sharedPreferencesProvider.overrideWithValue(preferences),
        videoPlayerProvider.overrideWith(_Player.new),
        connectivityStatusProvider.overrideWith(() => _Network(network)),
        serverOnLocalNetworkProvider.overrideWithValue(() async => serverAtHome && network.homeInternet),
      ],
    );
    final notices = <SubtitleTimingNotice?>[];
    var readsAt19 = -1;
    SubtitleTimingNotice? noticeAt19;
    setup.servers.run(() {
      container.listen(subtitleTimingWatchProvider, (_, _) {});
      before?.call(container);
      container.read(playBackModel.notifier).state = _playing(setup);
      var position = const Duration(minutes: 5);
      for (var tick = 0; tick < seconds * 4; tick++) {
        position += const Duration(milliseconds: 250);
        if (seekAt != null && tick == seekAt * 4) position += const Duration(minutes: 10);
        container.read(mediaPlaybackProvider.notifier).state = MediaPlaybackModel(position: position, playing: true);
        time.elapse(const Duration(milliseconds: 250));
        if (tick % 4 == 3) {
          notices.add(container.read(subtitleTimingWatchProvider));
          everySecond?.call(container, tick ~/ 4);
        }
        if (tick == 19 * 4) {
          readsAt19 = setup.servers.embeddedReads;
          noticeAt19 = container.read(subtitleTimingWatchProvider);
        }
      }
      time.elapse(const Duration(seconds: 1));
    });
    container.dispose();
    return (notices: notices, readsAt19: readsAt19, noticeAt19: noticeAt19);
  });
}

Future<SharedPreferences> _preferences() async {
  SharedPreferences.setMockInitialValues({});
  return SharedPreferences.getInstance();
}

void main() {
  setUp(() {
    backgroundWorkInline = true;
    SubtitleTimingWatch.resetSession();
  });
  tearDown(() => backgroundWorkInline = false);

  test('twenty undisturbed seconds, then one check and a notice to who can fix the file', () async {
    final setup = _film();
    final watched = _watch(setup, await _preferences(), seconds: 30);
    expect(watched.readsAt19, 0, reason: 'nothing read while the film settles');
    expect(watched.noticeAt19, isNull);
    final notice = watched.notices.whereType<SubtitleTimingNotice>().first;
    expect(notice.kind, SubtitleTimingNoticeKind.offCanFix);
    expect(notice.verdict.best!.rate, _pal);
    expect(notice.verdict.best!.offset, closeTo(-72.05, 0.02));
    expect(setup.servers.embeddedReads, 1);
  });

  test('a seek starts the wait again', () async {
    final setup = _film();
    final watched = _watch(setup, await _preferences(), seconds: 30, seekAt: 15);
    // 15 s, a seek, then 20 s more: nothing by 30 s.
    expect(watched.notices.whereType<SubtitleTimingNotice>(), isEmpty);
    expect(setup.servers.embeddedReads, 0);
  });

  test('who cannot fix it is offered the correction; the notice comes once per file and account', () async {
    final preferences = await _preferences();
    final setup = _film();
    final first = _watch(setup, preferences, canFix: false);
    final notice = first.notices.whereType<SubtitleTimingNotice>().first;
    expect(notice.kind, SubtitleTimingNoticeKind.offCannotFix);
    // It goes by itself.
    expect(first.notices.last, isNull);
    // Played again (on this device or, synced, another): the menu knows, the
    // notice keeps quiet - and the video's track is not read again.
    final again = _watch(setup, preferences, canFix: false);
    expect(again.notices.whereType<SubtitleTimingNotice>(), isEmpty);
    expect(setup.servers.embeddedReads, 1);
  });

  test('only corrected while playing: who could fix it is reminded once a session', () async {
    final preferences = await _preferences();
    final setup = _film();
    void corrected(ProviderContainer container) {
      // As the menu leaves it: checked, noticed, corrected.
      final memory = container.read(subtitleTimingMemoryProvider.notifier);
      final text = setup.servers.disk[setup.file.path]!;
      final fingerprint = memory.noteText(setup.file.fixKey, text);
      memory
        ..markNoticed(setup.file.fixKey, fingerprint)
        ..setCorrected(
          setup.file.fixKey,
          fingerprint,
          corrected: true,
          verdict: const SubtitleTimingNote(
            SubtitleTimingNoteKind.off,
            map: SubtitleTimeMap(rate: _pal, offset: Duration(milliseconds: -72050)),
          ),
        );
    }

    final first = _watch(setup, preferences, before: corrected);
    expect(first.notices.whereType<SubtitleTimingNotice>().first.kind, SubtitleTimingNoticeKind.correctedCanFix);
    final again = _watch(setup, preferences);
    expect(again.notices.whereType<SubtitleTimingNotice>(), isEmpty, reason: 'once a session');
  });

  test('found while the timing bar is up: held back, and not counted as told, until the bar closes', () async {
    final setup = _film();
    final preferences = await _preferences();
    var noticedWhileOpen = true;
    final watched = _watch(
      setup,
      preferences,
      seconds: 40,
      before: (container) => container.read(subtitleTimingProvider.notifier).show(),
      everySecond: (container, second) {
        if (second == 29) {
          final memory = container.read(subtitleTimingMemoryProvider.notifier);
          noticedWhileOpen = memory.entryFor(setup.file.fixKey)?.noticed ?? false;
          container.read(subtitleTimingProvider.notifier).close();
        }
      },
    );
    expect(watched.notices.take(30).whereType<SubtitleTimingNotice>(), isEmpty, reason: 'not over the bar');
    expect(noticedWhileOpen, isFalse);
    expect(watched.notices.skip(30).whereType<SubtitleTimingNotice>().first.kind, SubtitleTimingNoticeKind.offCanFix);
  });

  test('a picture track to compare with: not downloaded on mobile data, nor on wifi away from the server; with '
      'the server at home it is, read as it streams', () async {
    final mobile = _film(pictures: true);
    final onMobile = _watch(mobile, await _preferences(), network: ConnectionState.mobile);
    expect(mobile.servers.embeddedReads, 0);
    expect(onMobile.notices.whereType<SubtitleTimingNotice>(), isEmpty);

    final cafe = _film(pictures: true);
    final inCafe = _watch(cafe, await _preferences(), network: ConnectionState.wifi, serverAtHome: false);
    expect(cafe.servers.embeddedReads, 0);
    expect(inCafe.notices.whereType<SubtitleTimingNotice>(), isEmpty);

    final home = _film(pictures: true);
    final atHome = _watch(home, await _preferences(), network: ConnectionState.wifi);
    expect(home.servers.embeddedReads, 1);
    final notice = atHome.notices.whereType<SubtitleTimingNotice>().first;
    expect(notice.verdict.best!.rate, _pal);
    expect(notice.verdict.best!.offset, closeTo(-72.05, 0.05));
  });

  group('the server on the home network', () {
    Future<bool> ask(String url, ConnectionState network, {bool localAddressAnswers = false}) async {
      final container = ProviderContainer(
        overrides: [
          connectivityStatusProvider.overrideWith(() => _Network(network)),
          serverUrlProvider.overrideWith((ref) => url),
          localConnectionAvailableProvider.overrideWith((ref) => localAddressAnswers),
        ],
      );
      addTearDown(container.dispose);
      return container.read(serverOnLocalNetworkProvider)();
    }

    test('a private address on wifi or ethernet is home; a public one, or mobile data, is not', () async {
      expect(await ask('http://192.168.1.20:8096', ConnectionState.wifi), isTrue);
      expect(await ask('http://10.0.0.5:8096', ConnectionState.ethernet), isTrue);
      expect(await ask('http://8.8.8.8:8096', ConnectionState.wifi), isFalse);
      expect(await ask('http://192.168.1.20:8096', ConnectionState.mobile), isFalse);
      // The account's local address answering is home too.
      expect(await ask('http://8.8.8.8:8096', ConnectionState.wifi, localAddressAnswers: true), isTrue);
    });
  });
}
