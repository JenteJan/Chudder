import 'package:flutter/widgets.dart';

import 'package:flutter/painting.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/video_player/components/portrait_player_layout.dart';

import 'package:chudder/screens/video_player/video_player.dart';

void main() {
  test('portrait is always contain, whatever was saved', () {
    for (final saved in BoxFit.values) {
      for (final fill in [true, false]) {
        expect(playerFit(portrait: true, fillScreen: fill, saved: saved), BoxFit.contain, reason: '$saved fill=$fill');
      }
    }
  });

  test('landscape follows the saved fit, and fill screen covers', () {
    expect(playerFit(portrait: false, fillScreen: false, saved: BoxFit.contain), BoxFit.contain);
    // Upright, a film wider than the 16:9 band is letterboxed in it, and a
    // pinch fills the band.
    expect(playerFit(portrait: true, fillScreen: false, saved: BoxFit.contain, widerThanBand: true), BoxFit.contain);
    expect(playerFit(portrait: true, fillScreen: true, saved: BoxFit.contain, widerThanBand: true), BoxFit.cover);
    expect(playerFit(portrait: false, fillScreen: false, saved: BoxFit.fill), BoxFit.fill);
    expect(playerFit(portrait: false, fillScreen: true, saved: BoxFit.contain), BoxFit.cover);
  });

  test('the upright band is never shorter than 16:9', () {
    const area = Size(412, 900);
    // An ultrawide film: a 16:9 band, the film letterboxed in it.
    expect(portraitVideoHeight(area, 24, const Size(1920, 804)), closeTo(412 * 9 / 16, 0.01));
    // A 16:9 film fills it exactly; a 4:3 one takes its own, taller shape.
    expect(portraitVideoHeight(area, 24, const Size(1920, 1080)), closeTo(412 * 9 / 16, 0.01));
    expect(portraitVideoHeight(area, 24, const Size(1440, 1080)), closeTo(412 * 3 / 4, 0.01));
    // A vertical video is still capped, leaving the controls room.
    expect(portraitVideoHeight(area, 24, const Size(1080, 1920)), 900 * 0.5 - 24);
  });
}
