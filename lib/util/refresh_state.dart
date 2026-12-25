import 'package:flutter/material.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_stream_model.dart';

/// What a page does, instead of loading itself again, when all that changed
/// is what you have watched, marked or put in a list.
///
/// Only for a page that takes in the user data the app notes by itself, and on
/// which none of that changes what is listed or in what order. A page without
/// one - a playlist, a collection, the favourites - loads itself again.
class WatchedRefresh {
  const WatchedRefresh({required this.current, this.afterMark, this.afterPlaying});

  /// Whether the page is otherwise up to date. When not, it loads itself
  /// again after all.
  final bool Function() current;

  /// A single item was marked watched or not. Null when what it says of
  /// itself is all the page needs.
  final Future<void> Function(ItemBaseModel item)? afterMark;

  /// The player was left after playing on this device. Null for a page that
  /// loads itself again then.
  final Future<void> Function()? afterPlaying;
}

class RefreshState extends InheritedWidget {
  final GlobalKey<RefreshIndicatorState> refreshKey;
  final bool refreshAble;
  final WatchedRefresh? watched;

  /// Told as something on the page is opened over it; see
  /// [RefreshContextExtension.openingFromHere].
  final void Function()? onOpening;

  const RefreshState({
    super.key,
    required this.refreshKey,
    this.refreshAble = true,
    this.watched,
    this.onOpening,
    required super.child,
  });

  Future<void> refresh() async {
    if (refreshAble) return await refreshKey.currentState?.show();
    return;
  }

  /// After [item] was marked: watched or not when [playedChanged], otherwise a
  /// favourite, a resume point, a place in a collection or playlist.
  Future<void> refreshAfterMark(ItemBaseModel item, {required bool playedChanged}) async {
    final light = watched;
    // A whole season or show takes its episodes along, and the server's answer
    // speaks only of the season or the show.
    final alone = !playedChanged || item is ItemStreamModel;
    if (light == null || !alone || !light.current()) return refresh();
    if (playedChanged) await light.afterMark?.call(item);
  }

  /// After the player was left. [stopHeard] says that something played on this
  /// device stopped meanwhile, so the page knows what was played.
  Future<void> refreshAfterPlaying({required bool stopHeard}) async {
    final light = watched;
    final ask = light?.afterPlaying;
    if (light == null || ask == null || !stopHeard || !light.current()) return refresh();
    await ask();
  }

  static RefreshState? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<RefreshState>();
  }

  static RefreshState of(BuildContext context) {
    final RefreshState? result = maybeOf(context);
    return result!;
  }

  @override
  bool updateShouldNotify(RefreshState oldWidget) {
    return refreshKey != oldWidget.refreshKey;
  }
}

extension RefreshContextExtension on BuildContext {
  /// Called just before a card opens its page over this one: back on it, this
  /// page refreshes if anything changed meanwhile, and otherwise stays as it
  /// is.
  void openingFromHere() {
    if (!mounted) return;
    final state = getInheritedWidgetOfExactType<RefreshState>();
    if (state != null && state.refreshAble) state.onOpening?.call();
  }

  Future<void> refreshData() async {
    if (!mounted) return;
    await refreshSoon(RefreshState.maybeOf(this));
  }

  /// [refreshData] for when only what is noted of [item] changed; see
  /// [RefreshState.refreshAfterMark].
  Future<void> refreshAfterMark(ItemBaseModel item, {bool playedChanged = false}) async {
    if (!mounted) return;
    final state = RefreshState.maybeOf(this);
    await refreshSoon(state, () => state!.refreshAfterMark(item, playedChanged: playedChanged));
  }
}

/// Refreshes [state]'s page a moment from now: the server answers with what
/// it had before a change it has only just been told about. Nothing when the
/// page has gone in the meantime.
///
/// [refresh] does it instead of the page's whole refresh.
Future<void> refreshSoon(RefreshState? state, [Future<void> Function()? refresh]) async {
  if (state == null) return;
  await Future.delayed(const Duration(milliseconds: 250));
  await (refresh ?? state.refresh)();
}
