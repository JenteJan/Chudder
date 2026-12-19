import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/lib_mpv.dart';

void main() {
  group('Android output checks', () {
    const requested = ['ac3', 'truehd'];

    test('disabled passthrough does not query the route', () async {
      expect(await androidPassthroughFormats([], () => fail('unexpected query'), (e) => fail('$e')), isEmpty);
    });

    test('an unknown or failed route clears the previous HDMI formats and allows recovery', () async {
      final errors = <Object>[];
      for (final (result, expected) in [
        (requested, 'ac3,truehd'),
        (null, ''),
        (<String>[], ''),
        (StateError('route lost'), ''),
        (['truehd', 'dts'], 'truehd'),
      ]) {
        final formats = await androidPassthroughFormats(requested, () async {
          if (result is StateError) throw result;
          return result as List<String>?;
        }, errors.add);
        final options = mpvPassthroughOptions(formats, TargetPlatform.android);
        expect(options['audio-spdif'], expected);
      }
      expect(errors.single, isA<StateError>());
    });
  });

  group('mpvPassthroughOptions', () {
    test(
      'everything decoded keeps one audio output for every track and file',
      () {
        expect(mpvPassthroughOptions(const [], TargetPlatform.android), {
          'audio-spdif': '',
          'gapless-audio': 'yes',
        });
      },
    );

    // With gapless-audio=yes mpv converted a passed through AC3 track into
    // the decoded track's output, or the other way round, and could not:
    // "Cannot convert decoder/filter output", and no audio until the next
    // file (measured on libmpv 0.42, chudder-lab bench/audio_switch).
    for (final platform in TargetPlatform.values) {
      test(
        'passthrough reopens the output when the format changes on ${platform.name}',
        () {
          expect(
            mpvPassthroughOptions(const [
              'ac3',
              'eac3',
            ], platform)['gapless-audio'],
            'weak',
          );
        },
      );
    }

    // mpv takes the device by itself for a passed through track; with
    // audio-exclusive=yes a decoded stereo film took it too, and every other
    // app went silent (Windows, once TrueHD or DTS-HD was chosen).
    test('passes the formats on and leaves decoded sound shared', () {
      for (final platform in [TargetPlatform.windows, TargetPlatform.macOS]) {
        expect(mpvPassthroughOptions(const ['ac3', 'truehd', 'dts-hd'], platform), {
          'audio-spdif': 'ac3,truehd,dts-hd',
          'gapless-audio': 'weak',
          'audio-exclusive': 'no',
        }, reason: platform.name);
      }
      expect(mpvPassthroughOptions(const ['ac3'], TargetPlatform.android).containsKey('audio-exclusive'), isFalse);
    });
  });
}
