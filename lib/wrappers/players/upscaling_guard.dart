/// Steps [VideoUpscaling] down for the film playing while the graphics card
/// cannot keep up with it.
library;

import 'package:flutter/foundation.dart';

import 'package:chudder/models/settings/video_player_settings.dart';

/// The tier the film playing is held at because the graphics card was too
/// slow for the one set; null while that one is used. The setting itself is
/// left as it is, and the next film starts with it again.
final upscalingHeldAt = ValueNotifier<VideoUpscaling?>(null);

/// Decides from one reading a second of the frames mpv dropped.
///
/// Dropped frames can have another cause (a slow processor, a disk): when
/// they go on just as much after stepping all the way down, the tier set
/// comes back, and the film is left alone.
class UpscalingGuard {
  UpscalingGuard({required this.tier}) : _at = tier;

  /// The tier set, which the film started with.
  final VideoUpscaling tier;

  /// The tier drawn with now.
  VideoUpscaling get at => _at;
  VideoUpscaling _at;

  /// The share of its frames a film can miss before it shows.
  static const _bad = 0.1;

  /// How many readings in a row must be bad.
  static const _readings = 4;

  /// How many are let go after the start, a seek or a step: the shaders are
  /// made and the output catches up.
  static const _settle = 2;

  int _skip = _settle;
  int _count = 0;
  double _sum = 0;
  double? _before;
  bool _done = false;

  double? _position;
  int? _drops;

  /// Whether nothing more can come of it for this film.
  bool get done => _done;

  /// The tier to draw with after a reading: [position] in the film in
  /// seconds, mpv's count of [drops] so far and the film's frames a second,
  /// a second after the last one.
  VideoUpscaling read({required double? position, required int? drops, required double? fps}) {
    final lastPosition = _position, lastDrops = _drops;
    _position = position;
    _drops = drops;
    if (_done) return _at;
    if (position == null || drops == null || fps == null || fps <= 0 || lastPosition == null || lastDrops == null) {
      return _restart();
    }
    // Paused, waiting for the network, jumped or played at another speed:
    // the frames missed then say nothing of the graphics card.
    final moved = position - lastPosition;
    if (moved < 0.7 || moved > 1.4 || drops < lastDrops) return _restart();
    if (_skip > 0) {
      _skip--;
      return _at;
    }
    final share = (drops - lastDrops) / (fps * moved);
    if (share < _bad) {
      _count = 0;
      _sum = 0;
      return _at;
    }
    _count++;
    _sum += share;
    if (_count < _readings) return _at;
    final average = _sum / _count;
    _before ??= average;
    if (_at == VideoUpscaling.off) {
      _done = true;
      // No better without: it was not the scaling.
      if (average > _before! * 0.7) _at = tier;
      return _at;
    }
    _at = VideoUpscaling.values[_at.index - 1];
    return _restart();
  }

  VideoUpscaling _restart() {
    _skip = _settle;
    _count = 0;
    _sum = 0;
    return _at;
  }
}
