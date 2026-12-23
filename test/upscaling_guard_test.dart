// The scaling steps down for the film playing when the graphics card drops
// frames, and only then.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/wrappers/players/upscaling_guard.dart';

class _Film {
  _Film(VideoUpscaling tier) : guard = UpscalingGuard(tier: tier);

  final UpscalingGuard guard;
  double position = 0;
  int drops = 0;

  /// [seconds] of playing with [dropped] of 24 frames missed in each, by the
  /// tier in use.
  VideoUpscaling play(int seconds, int Function(VideoUpscaling at) dropped, {double speed = 1}) {
    var at = guard.read(position: position, drops: drops, fps: 24);
    for (var i = 0; i < seconds; i++) {
      position += speed;
      drops += dropped(at);
      at = guard.read(position: position, drops: drops, fps: 24);
    }
    return at;
  }
}

void main() {
  test('a film that keeps up stays as it is', () {
    expect(_Film(VideoUpscaling.best).play(600, (_) => 0), VideoUpscaling.best);
    expect(_Film(VideoUpscaling.best).play(600, (_) => 1), VideoUpscaling.best, reason: 'one in a while');
  });

  test('Best too heavy: Sharp within ten seconds, and it stays there', () {
    final film = _Film(VideoUpscaling.best);
    int load(VideoUpscaling at) => at == VideoUpscaling.best ? 12 : 0;
    expect(film.play(4, load), VideoUpscaling.best, reason: 'not at once');
    expect(film.play(6, load), VideoUpscaling.sharp);
    expect(film.play(600, load), VideoUpscaling.sharp);
  });

  test('Sharp too heavy as well: off', () {
    final film = _Film(VideoUpscaling.best);
    expect(film.play(60, (at) => at == VideoUpscaling.off ? 0 : 12), VideoUpscaling.off);
  });

  test('no better without: not the scaling, so it comes back and stays', () {
    final film = _Film(VideoUpscaling.best);
    expect(film.play(60, (_) => 12), VideoUpscaling.best);
    expect(film.guard.done, isTrue);
    expect(film.play(60, (_) => 12), VideoUpscaling.best);
  });

  test('much better without, if not perfect: it stays off', () {
    expect(_Film(VideoUpscaling.sharp).play(60, (at) => at == VideoUpscaling.off ? 4 : 18), VideoUpscaling.off);
  });

  test('a hiccup, a pause, a jump and another speed do not count', () {
    final film = _Film(VideoUpscaling.best);
    film.play(10, (_) => 0);
    expect(film.play(3, (_) => 20), VideoUpscaling.best, reason: 'over before it counts');
    film.play(1, (_) => 0);
    expect(film.play(20, (_) => 12, speed: 0), VideoUpscaling.best, reason: 'standing still');
    expect(film.play(20, (_) => 12, speed: 30), VideoUpscaling.best, reason: 'jumping');
    expect(film.play(20, (_) => 12, speed: 2), VideoUpscaling.best, reason: 'at double speed');
  });
}
