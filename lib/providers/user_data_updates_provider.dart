import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket_provider.dart';
import 'package:chudder/providers/websocket/websocket_log.dart';

/// One batch of what the server has just been told about what you have
/// watched, by item id.
///
/// A batch rather than a single item because that is how the server sends it:
/// finishing an episode moves the episode, its season and its series in one
/// message.
class UserDataUpdate {
  final Map<String, UserData> byId;

  const UserDataUpdate(this.byId);

  UserData? operator [](String id) => byId[id];

  UserData of(ItemBaseModel item) => this[item.id] ?? item.userData;

  /// [items] with what this says of them; the same list when that is nothing.
  List<E> over<E extends ItemBaseModel>(List<E> items) => items.any((item) => this[item.id] != null)
      ? [for (final item in items) this[item.id] == null ? item : item.copyWith(userData: this[item.id]) as E]
      : items;
}

/// Calls [apply] with every update, for as long as the provider of [ref] is
/// there.
///
/// On the notifier itself rather than through [Ref.listen]: a page covered by
/// the player is paused, and Riverpod hands what a paused provider listens to
/// only the last of what it missed. Three episodes played on after each other
/// came back as the third one watched.
void listenToUserData(Ref ref, void Function(UserDataUpdate update) apply) {
  ref.onDispose(
    ref.read(userDataUpdatesProvider.notifier).addListener((update) {
      if (update != null) apply(update);
    }, fireImmediately: false),
  );
}

/// What a page has been told while its own requests were out.
///
/// An answer asked for before a mark still says what the item was before it.
/// Nothing asks again after a mark, so such an answer landing late would take
/// the tick off again and leave it off.
class HeardUserData {
  final Map<String, (int, UserData)> _byId = {};
  int _heard = 0;

  /// This moment, for [since]: taken as a request goes out.
  int get now => _heard;

  void add(UserDataUpdate update) {
    _heard++;
    for (final entry in update.byId.entries) {
      _byId[entry.key] = (_heard, entry.value);
    }
  }

  /// Everything heard after [moment].
  UserDataUpdate since(int moment) => UserDataUpdate({
        for (final entry in _byId.entries)
          if (entry.value.$1 > moment) entry.key: entry.value.$2,
      });
}

/// What the server pushes about your own watch state, as it arrives.
///
/// Jellyfin sends a UserDataChanged message whenever anything is played,
/// marked or favourited - by this client or any other. Every one of them was
/// decoded, re-broadcast and thrown away: the only listener on that socket is
/// SyncPlay, which drops everything that is not a SyncPlay message. So the way
/// a page learned that the film it is showing had been watched was to fetch the
/// whole film again when the player closed.
///
/// Anything holding items listens here instead and folds the new state into
/// what it already has. Nothing about *which* items belong in a row comes from
/// this - next-up, the unplayed counts on a season and the order of the
/// dashboard are the server's to work out - only what the items themselves say
/// about having been watched.
final userDataUpdatesProvider = StateNotifierProvider<UserDataUpdatesNotifier, UserDataUpdate?>(
  (ref) => UserDataUpdatesNotifier(ref),
);

class UserDataUpdatesNotifier extends StateNotifier<UserDataUpdate?> {
  UserDataUpdatesNotifier(this.ref) : super(null) {
    // The re-broadcast stream, not the socket itself, so an account switch or
    // a socket rebuild is invisible here.
    _subscription = ref.read(jellyfinWebSocketControllerProvider.notifier).messages.listen(_onMessage);
  }

  final Ref ref;
  StreamSubscription<Map<String, dynamic>>? _subscription;

  void _onMessage(Map<String, dynamic> message) {
    if (message['MessageType'] != 'UserDataChanged') return;

    final Map<String, UserData> byId = {};
    try {
      final changed = UserDataChangedMessage.fromJson(message).data?.userDataList ?? const [];
      for (final entry in changed) {
        final id = entry.itemId;
        if (id == null || id.isEmpty) continue;
        byId[id] = UserData.fromDto(entry);
      }
    } catch (e) {
      // A message we cannot read is worth saying so about once, and nothing
      // more: the page is no worse off than before this existed.
      log('UserDataChanged: could not be read: $e');
      return;
    }

    if (byId.isEmpty) return;
    // A new object each time, so a second message saying the same thing still
    // reaches whoever is listening.
    state = UserDataUpdate(byId);
  }

  /// What this app itself has just told the server, said straight away.
  ///
  /// The server's own message about it comes over a socket that Jellyfin 12
  /// no longer has, so a film just stopped kept its old place in Continue
  /// watching until the rows were fetched again.
  void note(String id, UserData data) => state = UserDataUpdate({id: data});

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

/// Something this app played has just stopped: [item], and [reported], which
/// completes once the server has the stop report (or failed to get it).
///
/// [userDataUpdatesProvider] already says what the item itself now looks like.
/// This is for what only the server can work out from it - which episode is
/// next up, what belongs in Continue watching - and for the pages that should
/// move on to it.
class PlaybackStopped {
  final ItemBaseModel item;
  final Future<void> reported;

  const PlaybackStopped(this.item, this.reported);
}

final playbackStoppedProvider = StateProvider<PlaybackStopped?>((ref) => null);
