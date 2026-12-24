// The picture size: how a film sits on the screen, whatever is shown on it -
// the setting, a pinch, a phone held upright - and what the old settings read
// as.

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/playback/picture_size.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/screens/video_player/components/portrait_player_layout.dart';

const _hd = Size(1920, 1080);
const _scope = Size(1920, 804);

/// A phone on its side: 20:9.
const _phone = Size(915, 412);

void main() {
  tearDown(() {
    leanBackMode = false;
    debugDefaultTargetPlatformOverride = null;
  });

  test('automatic fills where it cuts off at most 8%', () {
    const choice = PictureChoice(PictureSize.automatic);
    expect(pictureCutOff(_scope, _phone), closeTo(0.07, 0.005));
    expect(choice.fitFor(_scope, _phone), BoxFit.cover);
    expect(pictureCutOff(_hd, _phone), closeTo(0.2, 0.005));
    expect(choice.fitFor(_hd, _phone), BoxFit.contain);
    // The room beside the camera left out, the same film loses more.
    expect(choice.fitFor(_scope, const Size(860, 412)), BoxFit.contain);
    // Nothing known of the film: whole.
    expect(choice.fitFor(null, _phone), BoxFit.contain);
    expect(choice.fitFor(Size.zero, _phone), BoxFit.contain);
  });

  test('the others do what they say on any shape', () {
    for (final video in [_hd, _scope, const Size(1440, 1080)]) {
      expect(const PictureChoice(PictureSize.whole).fitFor(video, _phone), BoxFit.contain);
      expect(const PictureChoice(PictureSize.fill).fitFor(video, _phone), BoxFit.cover);
      expect(const PictureChoice(PictureSize.stretch).fitFor(video, _phone), BoxFit.fill);
    }
  });

  test('a pinch goes over the setting', () {
    for (final size in PictureSize.values) {
      expect(PictureChoice(size, filled: true).fitFor(_hd, _phone), BoxFit.cover);
      expect(PictureChoice(size, filled: false).fitFor(_hd, _phone), BoxFit.contain);
      expect(PictureChoice(size, filled: true).shownAs(_hd), PictureSize.fill);
    }
  });

  test('upright the picture is whole, and no choice is shown as taking', () {
    const upright = Size(412, 915);
    for (final size in PictureSize.values) {
      for (final filled in [null, true, false]) {
        final choice = PictureChoice(size, filled: filled, upright: true);
        expect(choice.fitFor(_scope, upright), BoxFit.contain, reason: '$size $filled');
        expect(choice.shownAs(_scope), isNot(anyOf(PictureSize.fill, PictureSize.stretch)));
      }
    }
  });

  test('in the upright band the choice counts for a film wider than it', () {
    const band = Size(412, 412 * 9 / 16);
    PictureChoice choice(PictureSize size) => PictureChoice(size, upright: true, inBand: true);
    expect(choice(PictureSize.fill).fitFor(_scope, band), BoxFit.cover);
    expect(choice(PictureSize.stretch).fitFor(_scope, band), BoxFit.fill);
    expect(choice(PictureSize.automatic).fitFor(_scope, band), BoxFit.contain, reason: 'a quarter would go');
    expect(choice(PictureSize.automatic).fitFor(const Size(1920, 1038), band), BoxFit.cover);
    expect(choice(PictureSize.fill).appliesTo(_hd), isFalse);
    expect(choice(PictureSize.fill).fitFor(const Size(1080, 1920), band), BoxFit.contain);
  });

  group('the settings of before', () {
    VideoPlayerSettingsModel read(Map<String, Object?> json) => VideoPlayerSettingsModel.fromJson({...json});

    test('on a phone', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      PictureSize? size(String fit) => read({'videoFit': fit, 'fillScreen': false}).pictureSize;
      expect(size('contain'), isNull, reason: 'the old default, no choice');
      expect(read({'videoFit': 'contain'}).wantedPictureSize, PictureSize.automatic);
      expect(size('cover'), PictureSize.fill);
      expect(size('fill'), PictureSize.stretch);
      expect(size('fitWidth'), PictureSize.fill);
      expect(size('fitHeight'), PictureSize.automatic);
      expect(size('none'), PictureSize.whole);
      expect(size('scaleDown'), PictureSize.whole);
      expect(read({'videoFit': 'cover', 'fillScreen': false}).usesCameraArea, isFalse);
      // The old switch went over whatever fit was picked.
      final filled = read({'videoFit': 'fill', 'fillScreen': true});
      expect(filled.pictureSize, PictureSize.fill);
      expect(filled.usesCameraArea, isTrue);
    });

    test('on a computer and a television', () {
      for (final television in [false, true]) {
        debugDefaultTargetPlatformOverride = television ? TargetPlatform.android : TargetPlatform.windows;
        leanBackMode = television;
        PictureSize? size(String fit) => read({'videoFit': fit, 'fillScreen': true}).pictureSize;
        expect(size('contain'), isNull, reason: 'a phone\'s switch, brought along by its profile');
        expect(read({}).wantedPictureSize, PictureSize.whole);
        expect(size('cover'), PictureSize.fill);
        expect(size('fill'), PictureSize.stretch);
        expect(size('fitWidth'), PictureSize.whole);
        expect(size('fitHeight'), PictureSize.fill);
        expect(read({'fillScreen': true}).usesCameraArea, isFalse);
      }
    });

    test('are read once: what is stored since goes over them', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final stored = {...VideoPlayerSettingsModel().toJson(), 'videoFit': 'cover', 'fillScreen': true};
      expect(read(stored).pictureSize, isNull);
      expect(read(stored).usesCameraArea, isFalse);
      expect(read({...stored, 'pictureSize': 'stretch'}).pictureSize, PictureSize.stretch);
      expect(read({...stored, 'pictureSize': 'of a later version'}).pictureSize, isNull);
    });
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
