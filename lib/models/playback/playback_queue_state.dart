import 'dart:math' show Random, max;

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/util/list_extensions.dart';

enum AudioQueueSection {
  nextUp,
  existing,
}

class PlaybackQueueState {
  final List<ItemBaseModel> queue;
  final List<ItemBaseModel> originalQueue;
  final List<ItemBaseModel> nextUpQueue;
  final bool shuffleEnabled;
  final AudioRepeatMode repeatMode;
  final String? mainQueueCurrentId;
  final bool playingFromNextUp;

  /// Set while only the first of a long list is here and the rest is still
  /// being fetched, to whatever fetches it: only that may complete the queue,
  /// and not once something else plays, which has a queue without it.
  final Object? growing;

  const PlaybackQueueState({
    this.queue = const [],
    this.originalQueue = const [],
    this.nextUpQueue = const [],
    this.shuffleEnabled = false,
    this.repeatMode = AudioRepeatMode.off,
    this.mainQueueCurrentId,
    this.playingFromNextUp = false,
    this.growing,
  });

  factory PlaybackQueueState.fromQueue(
    List<ItemBaseModel> queue, {
    String? initialItemId,
    bool shuffleEnabled = false,
    AudioRepeatMode repeatMode = AudioRepeatMode.off,
    Random? random,
  }) {
    if (queue.isEmpty) {
      return PlaybackQueueState(shuffleEnabled: shuffleEnabled, repeatMode: repeatMode);
    }
    final original = List<ItemBaseModel>.unmodifiable(queue);
    final effective = shuffleEnabled ? _shuffled(queue, initialItemId, random ?? Random()) : original;
    return PlaybackQueueState(
      queue: effective,
      originalQueue: original,
      shuffleEnabled: shuffleEnabled,
      repeatMode: repeatMode,
      mainQueueCurrentId: initialItemId,
    );
  }

  static List<ItemBaseModel> _shuffled(
    List<ItemBaseModel> items,
    String? anchorId,
    Random random,
  ) {
    final anchorIdx = anchorId != null ? items.indexWhere((e) => e.id == anchorId) : -1;
    final anchor = anchorIdx >= 0 ? items[anchorIdx] : items.first;
    final rest = List<ItemBaseModel>.from(items)..remove(anchor);
    rest.shuffle(random);
    return [anchor, ...rest];
  }

  ItemBaseModel? _nextInQueue(String currentPlayingId) {
    if (queue.isEmpty) return null;
    final anchorId = mainQueueCurrentId ?? currentPlayingId;
    final idx = queue.indexWhere((e) => e.id == anchorId);
    if (idx < 0) return repeatMode == AudioRepeatMode.all ? queue.first : null;
    if (idx + 1 < queue.length) return queue[idx + 1];
    if (repeatMode == AudioRepeatMode.all) return queue.first;
    return null;
  }

  ItemBaseModel? nextItem(String currentPlayingId) {
    if (playingFromNextUp) {
      final nextUpIdx = nextUpQueue.indexWhere((e) => e.id == currentPlayingId);
      if (nextUpIdx >= 0 && nextUpIdx + 1 < nextUpQueue.length) {
        return nextUpQueue[nextUpIdx + 1];
      }
      return _nextInQueue(currentPlayingId);
    }
    if (nextUpQueue.isNotEmpty) return nextUpQueue.first;
    return _nextInQueue(currentPlayingId);
  }

  ItemBaseModel? previousItem(String currentPlayingId) {
    if (queue.isEmpty || playingFromNextUp) return null;
    final idx = queue.indexWhere((e) => e.id == currentPlayingId);
    if (idx > 0) return queue[idx - 1];
    if (repeatMode == AudioRepeatMode.all) return queue.last;
    return null;
  }

  List<ItemBaseModel> _remainingNextUpQueue() {
    if (!playingFromNextUp || nextUpQueue.isEmpty) return nextUpQueue;
    return nextUpQueue.sublist(1);
  }

  List<ItemBaseModel> _queueAfterMainAnchor() {
    final anchorId = mainQueueCurrentId;
    if (anchorId == null) return const [];
    final idx = queue.indexWhere((e) => e.id == anchorId);
    if (idx < 0) return const [];
    return queue.sublist(idx + 1);
  }

  ({ItemBaseModel item, PlaybackQueueState state})? nextTransition(String currentPlayingId) {
    final item = nextItem(currentPlayingId);
    if (item == null) return null;
    return (
      item: item,
      state: advanceTo(
        fromId: currentPlayingId,
        toId: item.id,
        fromNextUp: playingFromNextUp,
      ),
    );
  }

  ({ItemBaseModel item, PlaybackQueueState state})? previousTransition(String currentPlayingId) {
    final item = previousItem(currentPlayingId);
    if (item == null) return null;
    return (
      item: item,
      state: advanceTo(fromId: null, toId: item.id),
    );
  }

  PlaybackQueueState advanceFromCurrentTo(String currentPlayingId, String toId) {
    return advanceTo(
      fromId: currentPlayingId,
      toId: toId,
      fromNextUp: playingFromNextUp,
    );
  }

  PlaybackQueueState advanceTo({required String? fromId, required String toId, bool fromNextUp = false}) {
    var state = this;
    String? newMainQueueCurrentId = state.mainQueueCurrentId;

    if (fromId != null) {
      if (fromNextUp) {
        final fromNextUpIdx = state.nextUpQueue.indexWhere((e) => e.id == fromId);
        if (fromNextUpIdx >= 0) {
          state = state.copyWith(
            nextUpQueue: List.from(state.nextUpQueue)..removeAt(fromNextUpIdx),
          );
        }
      } else if (state.queue.any((e) => e.id == fromId)) {
        newMainQueueCurrentId = fromId;
      }
    }

    final goingToNextUp = state.nextUpQueue.isNotEmpty && state.nextUpQueue.first.id == toId;
    if (!goingToNextUp && state.queue.any((e) => e.id == toId)) {
      newMainQueueCurrentId = toId;
    }

    return state.copyWith(
      mainQueueCurrentId: newMainQueueCurrentId,
      playingFromNextUp: goingToNextUp,
    );
  }

  PlaybackQueueState addToNextUp(List<ItemBaseModel> items) {
    if (items.isEmpty) return this;
    return copyWith(nextUpQueue: [...nextUpQueue, ...items]);
  }

  /// Puts [items] at the front of "up next", to play straight after the
  /// current one - after it, when it is itself the first of "up next".
  PlaybackQueueState playNext(List<ItemBaseModel> items) {
    if (items.isEmpty) return this;
    final at = playingFromNextUp && nextUpQueue.isNotEmpty ? 1 : 0;
    return copyWith(nextUpQueue: [...nextUpQueue.take(at), ...items, ...nextUpQueue.skip(at)]);
  }

  /// A video's queue is one list, in the order it plays: [items] go at its
  /// end, after the rest of a season too. (Music keeps "up next", which plays
  /// before the rest of an album: [addToNextUp].) A film played on its own has
  /// no queue yet; it becomes the first item of one.
  PlaybackQueueState addToEnd(List<ItemBaseModel> items, ItemBaseModel current) =>
      _anchoredOn(current).appendToQueue(items);

  /// [items] straight after [current] in a video's one list. One already
  /// further on in it moves up instead of being there twice.
  PlaybackQueueState insertAfterCurrent(List<ItemBaseModel> items, ItemBaseModel current) {
    final seen = {current.id};
    final inserted = [
      for (final item in items)
        if (seen.add(item.id)) item,
    ];
    if (inserted.isEmpty) return this;
    final state = _anchoredOn(current);
    final movedIds = {for (final item in inserted) item.id};
    List<ItemBaseModel> placed(List<ItemBaseModel> list) {
      final rest = list.where((e) => !movedIds.contains(e.id)).toList();
      final at = rest.indexWhere((e) => e.id == current.id);
      return [...rest.take(at + 1), ...inserted, ...rest.skip(at + 1)];
    }

    return state.copyWith(
      queue: placed(state.queue),
      originalQueue: List<ItemBaseModel>.unmodifiable(placed(state.originalQueue)),
    );
  }

  /// The queue with [current] in it, as the item the rest counts from.
  PlaybackQueueState _anchoredOn(ItemBaseModel current) {
    if (queue.any((e) => e.id == current.id)) {
      return copyWith(mainQueueCurrentId: current.id, playingFromNextUp: false);
    }
    return copyWith(
      queue: [current, ...queue],
      originalQueue: List<ItemBaseModel>.unmodifiable([current, ...originalQueue]),
      mainQueueCurrentId: current.id,
      playingFromNextUp: false,
    );
  }

  /// Moves one of the queue's items that are still to come, as the queue
  /// lists show them after [currentPlayingId]: from [oldIndex] to where it
  /// lands at [newIndex]. With [wrapAround] those are the rest of the queue
  /// and then its start again, and the queue is turned to begin at the
  /// current item so they keep that order.
  PlaybackQueueState reorderUpcoming(
    String? currentPlayingId,
    int oldIndex,
    int newIndex, {
    required bool wrapAround,
  }) {
    final anchorId = playingFromNextUp ? mainQueueCurrentId : (currentPlayingId ?? mainQueueCurrentId);
    final anchor = anchorId == null ? -1 : queue.indexWhere((e) => e.id == anchorId);
    final head = anchor >= 0 && !wrapAround ? queue.sublist(0, anchor + 1) : <ItemBaseModel>[];
    final upcoming = anchor < 0
        ? List<ItemBaseModel>.from(queue)
        : [...queue.sublist(anchor + 1), if (wrapAround) ...queue.sublist(0, anchor)];
    if (oldIndex < 0 || oldIndex >= upcoming.length || upcoming.length <= 1) return this;
    upcoming.moveInPlace(oldIndex, newIndex.clamp(0, upcoming.length - 1));
    final reordered = [
      ...head,
      if (wrapAround && anchor >= 0) queue[anchor],
      ...upcoming,
    ];
    return copyWith(
      queue: reordered,
      // The order the person made is the order to go back to when shuffle
      // goes off again.
      originalQueue: shuffleEnabled ? null : List<ItemBaseModel>.unmodifiable(reordered),
    );
  }

  PlaybackQueueState appendToQueue(List<ItemBaseModel> items, {Random? random}) {
    if (items.isEmpty) return this;

    final existingIds = {
      ...queue.map((item) => item.id),
      ...nextUpQueue.map((item) => item.id),
    };
    final uniqueItems = items.where((item) => !existingIds.contains(item.id)).toList();
    if (uniqueItems.isEmpty) return this;

    final updatedOriginalQueue = [...originalQueue, ...uniqueItems];
    final updatedQueue = shuffleEnabled
        ? [
            ...queue,
            ...uniqueItems..shuffle(),
          ]
        : [...queue, ...uniqueItems];

    return copyWith(
      queue: updatedQueue,
      originalQueue: updatedOriginalQueue,
    );
  }

  /// The queue once the [whole] list it was [started] from is in: what goes
  /// before and after put around it. What was added, moved or taken out in
  /// the meantime stays that way.
  PlaybackQueueState completedWith(List<ItemBaseModel> whole, {required Set<String> started}) {
    final byId = {for (final item in whole) item.id: item};
    final from = max(0, whole.indexWhere((item) => started.contains(item.id)));
    List<ItemBaseModel> around(List<ItemBaseModel> now) {
      final here = {for (final item in now) item.id};
      return [
        ...whole.take(from).where((item) => !here.contains(item.id)),
        for (final item in now) byId[item.id] ?? item,
        ...whole.skip(from).where((item) => !started.contains(item.id) && !here.contains(item.id)),
      ];
    }

    return PlaybackQueueState(
      queue: around(queue),
      originalQueue: List<ItemBaseModel>.unmodifiable(around(originalQueue)),
      nextUpQueue: nextUpQueue,
      shuffleEnabled: shuffleEnabled,
      repeatMode: repeatMode,
      mainQueueCurrentId: mainQueueCurrentId,
      playingFromNextUp: playingFromNextUp,
    );
  }

  PlaybackQueueState clearNextUp() {
    if (nextUpQueue.isEmpty) return this;
    return copyWith(nextUpQueue: const []);
  }

  PlaybackQueueState jumpToItem(String itemId) {
    final nextUpIdx = nextUpQueue.indexWhere((e) => e.id == itemId);
    if (nextUpIdx >= 0) {
      return copyWith(
        nextUpQueue: nextUpQueue.sublist(nextUpIdx),
        playingFromNextUp: true,
      );
    }

    return copyWith(
      nextUpQueue: _remainingNextUpQueue(),
      mainQueueCurrentId: itemId,
      playingFromNextUp: false,
    );
  }

  List<ItemBaseModel> queueAheadForPrefetch() {
    return [
      ..._remainingNextUpQueue(),
      ..._queueAfterMainAnchor(),
    ];
  }

  PlaybackQueueState withRepeatMode(AudioRepeatMode mode) => copyWith(repeatMode: mode);

  PlaybackQueueState withShuffleEnabled(bool enabled, {String? currentId, Random? random}) {
    if (shuffleEnabled == enabled) return this;
    if (!enabled) {
      return copyWith(shuffleEnabled: false, queue: originalQueue);
    }
    final base = originalQueue.isNotEmpty ? originalQueue : queue;
    return copyWith(
      shuffleEnabled: true,
      queue: _shuffled(base, currentId, random ?? Random()),
      originalQueue: List<ItemBaseModel>.unmodifiable(base),
    );
  }

  PlaybackQueueState removeItemById(String itemId) {
    final nextUpIdx = nextUpQueue.indexWhere((e) => e.id == itemId);
    if (nextUpIdx >= 0) {
      return copyWith(nextUpQueue: List.from(nextUpQueue)..removeAt(nextUpIdx));
    }
    final queueIdx = queue.indexWhere((e) => e.id == itemId);
    if (queueIdx < 0) return this;
    final newQueue = List<ItemBaseModel>.from(queue)..removeAt(queueIdx);
    final newOriginal = List<ItemBaseModel>.from(originalQueue)..removeWhere((e) => e.id == itemId);
    if (newQueue.isEmpty) {
      return copyWith(queue: const [], originalQueue: const []);
    }
    return copyWith(queue: newQueue, originalQueue: newOriginal);
  }

  /// [newIndex] is where the item lands, the way the queue lists report a
  /// drop ([ReorderableListView.onReorderItem]), not the slot before it was
  /// lifted out.
  PlaybackQueueState reorderSection(AudioQueueSection section, int oldIndex, int newIndex) {
    if (section != AudioQueueSection.nextUp || nextUpQueue.length <= 1) return this;
    final updated = List<ItemBaseModel>.from(nextUpQueue)..moveInPlace(oldIndex, newIndex);
    return copyWith(nextUpQueue: updated);
  }

  PlaybackQueueState removeSectionItem(AudioQueueSection section, int sectionIndex) {
    if (section == AudioQueueSection.nextUp) {
      if (sectionIndex < 0 || sectionIndex >= nextUpQueue.length) return this;
      return copyWith(nextUpQueue: List.from(nextUpQueue)..removeAt(sectionIndex));
    }
    if (sectionIndex < 0 || sectionIndex >= queue.length) return this;
    return removeItemById(queue[sectionIndex].id);
  }

  int? nextUpStartInDisplay(String? currentPlayingId) {
    final count = nextUpCountInDisplay(currentPlayingId);
    if (count == null || count == 0) return null;
    return 1;
  }

  int? nextUpCountInDisplay(String? currentPlayingId) {
    final remainingNextUpCount = _remainingNextUpQueue().length;
    return remainingNextUpCount == 0 ? null : remainingNextUpCount;
  }

  List<ItemBaseModel> queueForDisplay(String? currentPlayingId, {required bool wrapAround}) {
    if (queue.isEmpty && nextUpQueue.isEmpty) return const [];

    ItemBaseModel? currentItem;
    List<ItemBaseModel> remainingNextUp;
    int queueIdx = -1;

    if (currentPlayingId != null) {
      if (playingFromNextUp && nextUpQueue.isNotEmpty) {
        currentItem = nextUpQueue.first;
        remainingNextUp = _remainingNextUpQueue();
      } else {
        queueIdx = queue.indexWhere((e) => e.id == currentPlayingId);
        currentItem = queueIdx >= 0 ? queue[queueIdx] : null;
        remainingNextUp = nextUpQueue;
      }
    } else {
      remainingNextUp = nextUpQueue;
    }

    final queueAfter = queueIdx >= 0 ? queue.sublist(queueIdx + 1) : _queueAfterAnchor(currentPlayingId);
    final queueBefore = wrapAround && queueIdx > 0 ? queue.sublist(0, queueIdx) : const <ItemBaseModel>[];

    return [
      ?currentItem,
      ...remainingNextUp,
      ...queueAfter,
      ...queueBefore,
    ];
  }

  List<ItemBaseModel> _queueAfterAnchor(String? currentPlayingId) {
    if (currentPlayingId == null) return queue;
    return _queueAfterMainAnchor();
  }

  PlaybackQueueState copyWith({
    List<ItemBaseModel>? queue,
    List<ItemBaseModel>? originalQueue,
    List<ItemBaseModel>? nextUpQueue,
    bool? shuffleEnabled,
    AudioRepeatMode? repeatMode,
    String? mainQueueCurrentId,
    bool? playingFromNextUp,
    Object? growing,
  }) {
    return PlaybackQueueState(
      queue: queue ?? this.queue,
      originalQueue: originalQueue ?? this.originalQueue,
      nextUpQueue: nextUpQueue ?? this.nextUpQueue,
      shuffleEnabled: shuffleEnabled ?? this.shuffleEnabled,
      repeatMode: repeatMode ?? this.repeatMode,
      mainQueueCurrentId: mainQueueCurrentId ?? this.mainQueueCurrentId,
      playingFromNextUp: playingFromNextUp ?? this.playingFromNextUp,
      growing: growing ?? this.growing,
    );
  }
}
