// Where an episode starts when it is taken from inside the player: picked by
// hand (the episodes panel, the queue, next and previous) it goes on where it
// was left, as a play anywhere else does; going on by itself after the end of
// the one before starts it from the top.
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/models/video_stream_model.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/duration_extensions.dart';

const _resumePoint = Duration(minutes: 12);

EpisodeModel _episode(int number, {String show = 'show', UserData userData = const UserData()}) => EpisodeModel(
  seriesName: 'Show',
  season: 1,
  episode: number,
  episodeEnd: null,
  name: 'Episode $number',
  id: '$show-1-$number',
  overview: const OverviewModel(),
  parentId: show,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: userData,
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: null,
  canDelete: null,
);

UserData _halfWatched() => UserData(playbackPositionTicks: _resumePoint.toRuntimeTicks, progress: 50);

/// The player's loads, without a player.
class _Player extends VideoPlayerNotifier {
  _Player(super.ref);

  final starts = <String, Duration>{};

  @override
  Future<bool> loadPlaybackItem(
    PlaybackModel model,
    Duration startPosition, {
    bool waitForSyncPlayCommand = true,
    bool openFullScreen = false,
    void Function()? onOpened,
    bool goesOn = false,
    bool previousFinished = false,
    bool recovering = false,
  }) async {
    starts[model.item.id] = startPosition;
    return true;
  }
}

/// The server, as far as building a playback model goes: the item comes back
/// with [fresh] user data, as the full item fetched for the play does, and as
/// a transcode when [transcode] says so.
class _Helper extends PlaybackModelHelper {
  _Helper(Ref ref, this.fresh, {this.transcode = false}) : super(ref: ref);

  final Map<String, UserData> fresh;
  final bool transcode;
  final builds = <({String id, Duration? startPosition})>[];

  @override
  Future<PlaybackModel?> createPlaybackModel(
    BuildContext? context,
    ItemBaseModel? item, {
    PlaybackModel? oldModel,
    List<ItemBaseModel>? libraryQueue,
    PlaybackQueueSource? queueSource,
    bool showPlaybackOptions = false,
    PlaybackType? forcedPlaybackType,
    Duration? startPosition,
    bool itemIsFresh = false,
    bool startAheadOfFullItem = false,
    bool preferDownloaded = false,
    bool openLiveStream = true,
  }) async {
    if (item == null) return null;
    builds.add((id: item.id, startPosition: startPosition));
    final full = item.copyWith(userData: fresh[item.id] ?? item.userData);
    return transcode
        ? TranscodePlaybackModel(
            item: full,
            media: Media(url: full.id),
            playbackInfo: null,
            playbackQueue: oldModel?.playbackQueue,
          )
        : DirectPlaybackModel(
            item: full,
            media: Media(url: full.id),
            playbackQueue: oldModel?.playbackQueue,
          );
  }
}

late SharedPreferences _preferences;

({ProviderContainer container, _Helper helper, _Player player}) _setUp(
  Map<String, UserData> fresh, {
  bool transcode = false,
  String show = 'show',
}) {
  late _Helper helper;
  late _Player player;
  final container = ProviderContainer(
    overrides: <Override>[
      sharedPreferencesProvider.overrideWithValue(_preferences),
      isSyncPlayActiveProvider.overrideWithValue(false),
      offlineStateProvider.overrideWithValue(false),
      videoPlayerProvider.overrideWith((ref) => player = _Player(ref)),
      playbackModelHelper.overrideWith((ref) => helper = _Helper(ref, fresh, transcode: transcode)),
    ],
  );
  addTearDown(container.dispose);
  container.read(videoPlayerProvider);
  container.read(playbackModelHelper);
  final queue = [_episode(1, show: show), _episode(2, show: show), _episode(3, show: show)];
  container.read(playBackModel.notifier).state = DirectPlaybackModel(
    item: queue.first,
    media: Media(url: queue.first.id),
    queue: queue,
  );
  return (container: container, helper: helper, player: player);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    _preferences = await SharedPreferences.getInstance();
  });

  test('a half-watched episode picked by hand goes on where it was left', () async {
    final run = _setUp({'show-1-3': _halfWatched()});
    // The list's own entry knows nothing of it: the place comes from the item
    // fetched for the play.
    await run.helper.loadNewVideo(_episode(3));
    expect(run.player.starts['show-1-3'], _resumePoint);
  });

  test('a played episode picked by hand starts from the top', () async {
    final run = _setUp({
      'show-1-3': UserData(playbackPositionTicks: _resumePoint.toRuntimeTicks, played: true, playCount: 1),
    });
    await run.helper.loadNewVideo(_episode(3));
    expect(run.player.starts['show-1-3'], Duration.zero);
  });

  test('the next episode by the next button goes on where it was left', () async {
    final run = _setUp({'show-1-2': _halfWatched()});
    await run.helper.loadNewVideo(_episode(2));
    expect(run.player.starts['show-1-2'], _resumePoint);
  });

  test('going on by itself after the end starts the next episode from the top', () async {
    final run = _setUp({'show-1-2': _halfWatched()});
    await run.helper.loadNewVideo(_episode(2), finishedCurrent: true);
    expect(run.player.starts['show-1-2'], Duration.zero);
    // A transcode is asked for from the top as well.
    expect(run.helper.builds.single.startPosition, Duration.zero);
  });

  test('a transcode set up ahead from the resume point is set up again for a start from the top', () async {
    final run = _setUp({'show-1-2': _halfWatched()}, transcode: true);
    run.helper.prepareNext(run.container.read(playBackModel)!);
    await Future<void>.delayed(Duration.zero);
    expect(run.helper.builds, hasLength(1));

    await run.helper.loadNewVideo(_episode(2), finishedCurrent: true);
    expect(run.helper.builds, hasLength(2));
    expect(run.helper.builds.last.startPosition, Duration.zero);
    expect(run.player.starts['show-1-2'], Duration.zero);
  });

  test('a transcode set up ahead is taken as it is for a resume', () async {
    // Another show: what is set up ahead is kept between plays.
    final run = _setUp({'other-1-2': _halfWatched()}, transcode: true, show: 'other');
    run.helper.prepareNext(run.container.read(playBackModel)!);
    await Future<void>.delayed(Duration.zero);
    expect(run.helper.builds, hasLength(1));

    await run.helper.loadNewVideo(_episode(2, show: 'other'));
    expect(run.helper.builds, hasLength(1));
    expect(run.player.starts['other-1-2'], _resumePoint);
  });
}
