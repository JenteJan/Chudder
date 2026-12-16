import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/remote_control/remote_commands.dart';
import 'package:chudder/providers/router_provider.dart';
import 'package:chudder/providers/track_selection.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';

final _log = Logger('RemoteControl');

/// How long a remote play's tracks wait for its item to start here.
const _tracksWait = Duration(seconds: 60);

/// Plays or queues what another Jellyfin app sent - as a play started here
/// would: the same loading, player and queue, a series standing for its
/// episodes - then switches to the tracks it asked for once the item plays.
Future<void> runRemotePlay(WidgetRef ref, RemotePlay play, {required bool queue}) async {
  final context = ref.read(routerProvider)?.navigatorKey.currentContext;
  if (context == null || !context.mounted) return;
  final items = await _itemsInOrder(ref, play.orderedIds);
  if (items.isEmpty) {
    _log.warning('Remote play: none of its ${play.itemIds.length} item(s) could be found');
    return;
  }

  if (queue) {
    final player = ref.read(videoPlayerProvider.notifier);
    await (play.mode == RemotePlayMode.next ? player.playNextInQueue(items) : player.addToTemporaryQueue(items));
    return;
  }

  if (play.audioStreamIndex != null || play.subtitleStreamIndex != null) {
    unawaited(
      _applyTracksOnceStarted(
        ProviderScope.containerOf(context, listen: false),
        items.first.id,
        audio: play.audioStreamIndex,
        subtitle: play.subtitleStreamIndex,
      ),
    );
  }
  if (!context.mounted) return;
  final shuffle = play.mode == RemotePlayMode.shuffle;
  // Each returns once the player is left again; nothing waits on that here.
  if (items.every((item) => item is AudioModel)) {
    unawaited(items.playMusicItems(context, ref, shuffle: shuffle));
  } else if (items.length == 1 && !shuffle) {
    unawaited(items.first.play(context, ref, startPosition: play.startPosition));
  } else {
    unawaited(items.playLibraryItems(context, ref, shuffle: shuffle, startPosition: play.startPosition));
  }
}

Future<List<ItemBaseModel>> _itemsInOrder(WidgetRef ref, List<String> ids) async {
  final api = ref.read(jellyApiProvider);
  try {
    if (ids.length == 1) {
      final item = (await api.usersUserIdItemsItemIdGet(itemId: ids.first)).body;
      return [?item];
    }
    final found = (await api.itemsGet(ids: ids, recursive: true)).body?.items ?? const <ItemBaseModel>[];
    final byId = {for (final item in found) item.id: item};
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
