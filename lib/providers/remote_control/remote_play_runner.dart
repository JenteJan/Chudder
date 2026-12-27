import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/remote_control/remote_commands.dart';
import 'package:chudder/providers/router_provider.dart';
import 'package:chudder/providers/track_selection.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/item_base_model/starting_play.dart';
import 'package:chudder/util/list_extensions.dart';

final _log = Logger('RemoteControl');

/// How long a remote play's tracks wait for its item to start here.
const _tracksWait = Duration(seconds: 60);

/// Plays or queues what another Jellyfin app sent - as a play started here
/// would: the same loading, player and queue, a series standing for its
/// episodes - in the version and with the tracks it asked for. [start] is
/// called off by a stop that comes in before it plays.
Future<void> runRemotePlay(WidgetRef ref, RemotePlay play, {required bool queue, StartingPlay? start}) async {
  final context = ref.read(routerProvider)?.navigatorKey.currentContext;
  if (context == null || !context.mounted) return;
  // Queued, from where it says on; played, the whole list, so the items
  // before the one it starts at stay in the queue.
  final fetched = await remotePlayItems(
    ref.read(jellyApiProvider),
    queue ? play.orderedIds : play.itemIds,
    startId: queue ? null : play.startId,
  );
  if (start?.calledOff ?? false) return;
  if (fetched.isEmpty) {
    _log.warning('Remote play: none of its ${play.itemIds.length} item(s) could be found');
    return;
  }

  if (queue) {
    final player = ref.read(videoPlayerProvider.notifier);
    await (play.mode == RemotePlayMode.next ? player.playNextInQueue(fetched) : player.addToTemporaryQueue(fetched));
    return;
  }

  final startsAt = remotePlayStart(fetched, play);
  final items = startsAt.items;
  final first = items[startsAt.index];
  if (!startsAt.choiceApplied && (play.audioStreamIndex != null || play.subtitleStreamIndex != null)) {
    // An item that carries no versions to choose from: its tracks are
    // switched once it plays.
    unawaited(
      _applyTracksOnceStarted(
        ProviderScope.containerOf(context, listen: false),
        first.id,
        audio: play.audioStreamIndex,
        subtitle: play.subtitleStreamIndex,
      ),
    );
  }
  if (!context.mounted) return;
  final shuffle = play.mode == RemotePlayMode.shuffle;
  final at = play.startPosition;
  // Returns once the player is left again; nothing waits on that here.
  (start ?? StartingPlay()).begins(() {
    if (items.every((item) => item is AudioModel)) {
      return items.playMusicItems(context, ref, shuffle: shuffle, startId: first.id, startPosition: at);
    }
    if (items.length == 1 && !shuffle) return first.play(context, ref, startPosition: at);
    return items.playLibraryItems(context, ref, shuffle: shuffle, startPosition: at, startId: first.id);
  });
}

/// Where a remote [play] of [items] starts, with the version and tracks it
/// asked for set on that item the way the pickers on its page set them, so
/// the playback is made for that version and its track numbers mean that
/// version's tracks. [choiceApplied] is false when the item carries no
/// versions to set them on.
@visibleForTesting
({List<ItemBaseModel> items, int index, bool choiceApplied}) remotePlayStart(List<ItemBaseModel> items, RemotePlay play) {
  final startId = play.startId;
  final found = items.indexWhere((item) => item.id == startId);
  final index = found < 0 ? 0 : found;
  final chosen = _withChoice(items[index], play);
  if (chosen == null) return (items: items, index: index, choiceApplied: false);
  return (items: [...items]..[index] = chosen, index: index, choiceApplied: true);
}

/// [item] in the version and with the tracks [play] names, or null when it
/// has no versions to choose from (or no copy to carry the choice).
ItemBaseModel? _withChoice(ItemBaseModel item, RemotePlay play) {
  final streams = item.streamModel;
  if (streams == null || streams.versionStreams.isEmpty) return null;
  if (play.mediaSourceId == null && play.audioStreamIndex == null && play.subtitleStreamIndex == null) return item;
  var chosen = streams;
  final version = streams.versionStreams.firstWhereOrNull((version) => version.id == play.mediaSourceId);
  if (version != null) chosen = chosen.copyWith(versionStreamIndex: version.index);
  // Track numbers are the version's own: one it does not have is left to
  // the version's default.
  final audio = play.audioStreamIndex;
  final subtitle = play.subtitleStreamIndex;
  chosen = chosen.copyWith(
    defaultAudioStreamIndex: audio != null && chosen.audioStreams.any((stream) => stream.index == audio) ? audio : null,
    defaultSubStreamIndex:
        subtitle != null && (subtitle == -1 || chosen.subStreams.any((stream) => stream.index == subtitle))
        ? subtitle
        : null,
    pickedByHand: true,
  );
  return switch (item) {
    MovieModel movie => movie.copyWith(mediaStreams: chosen),
    EpisodeModel episode => episode.copyWith(mediaStreams: chosen),
    _ => null,
  };
}

/// The items with [ids]. A list of them comes without versions and tracks, so
/// the one at [startId] is asked for by itself as well.
@visibleForTesting
Future<List<ItemBaseModel>> remotePlayItems(JellyService api, List<String> ids, {String? startId}) async {
  try {
    if (ids.length == 1) return [?await api.itemOrNull(ids.first)];
    final starting = startId == null ? null : api.itemOrNull(startId);
    final answers =
        await ids.slices(idsPerRequest).mapConcurrent(3, (some) => api.itemsGet(ids: some, recursive: true));
    final byId = {
      for (final answer in answers) for (final item in answer.body?.items ?? const <ItemBaseModel>[]) item.id: item,
    };
    if (await starting case final full?) byId[full.id] = full;
    return ids.map((id) => byId[id]).nonNulls.toList();
  } catch (error) {
    _log.warning('Remote play: could not fetch its items: $error');
    return const [];
  }
}

/// Once [itemId] plays, switches to the [audio] and [subtitle] tracks the
/// remote asked for, where they differ from what it started with.
Future<void> _applyTracksOnceStarted(ProviderContainer container, String itemId, {int? audio, int? subtitle}) async {
  final started = Completer<void>();
  final subscription = container.listen(playBackModel.select((model) => model?.item.id), (_, id) {
    if (id == itemId && !started.isCompleted) started.complete();
  }, fireImmediately: false);
  try {
    await started.future.timeout(_tracksWait);
  } on TimeoutException {
    return;
  } finally {
    subscription.close();
  }
  final streams = container.read(playBackModel)?.mediaStreams;
  if (audio != null && streams?.defaultAudioStreamIndex != audio) {
    final track = audioTrackWithIndex(container.read, audio);
    if (track != null) await selectAudioTrack(container.read, track);
  }
  if (subtitle != null && (streams?.defaultSubStreamIndex ?? -1) != subtitle) {
    final track = subtitleTrackWithIndex(container.read, subtitle);
    if (track != null) await selectSubtitleTrack(container.read, track);
  }
}
