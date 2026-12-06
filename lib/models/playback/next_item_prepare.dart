/// When the next item's playback is set up ahead of its turn (see
/// [PlaybackModelHelper.prepareNext]): in the last [window] of the item
/// playing, or from the start of its credits - where the next-up card shows -
/// and never in its first half, so a short item does not set up the next one
/// the moment it starts.
bool nextItemIsDue({
  required Duration position,
  required Duration duration,
  Duration? creditsStart,
  Duration window = const Duration(minutes: 2),
}) {
  if (duration <= Duration.zero || position <= Duration.zero) return false;
  if (position < duration ~/ 2) return false;
  if (creditsStart != null && creditsStart > Duration.zero && position >= creditsStart) {
    return true;
  }
  return duration - position <= window;
}

/// What a next item set up ahead was made for: the item playing, the one
/// after it, and the tracks playing - the next item's are picked from them.
/// Set up for anything else, it is not used.
typedef NextItemKey = ({
  String currentId,
  String nextId,
  int? audio,
  int? subtitle,
});

/// A next item's playback set up ahead of its turn.
class PreparedNextItem<T> {
  PreparedNextItem({required this.key, required this.model, DateTime? at})
    : at = at ?? DateTime.now();

  final NextItemKey key;
  final Future<T?> model;
  final DateTime at;

  /// How long one is good for: the server's view of the item - where it was
  /// left, its versions - may have moved on after that.
  static const maxAge = Duration(minutes: 15);

  /// This one, when it was made for [key] and is still fresh at [now].
  Future<T?>? takeFor(NextItemKey key, {DateTime? now}) {
    if (key != this.key) return null;
    if ((now ?? DateTime.now()).difference(at) > maxAge) return null;
    return model;
  }
}
