// "Sharper scaling" (Windows): off leaves mpv exactly as it was, Sharp is
// mpv's sharper filter, Best adds the film or animation shader - which ships
// with the app, with its licence - and an HDR film gets no shader. Animation
// is told from the genres, and the person can say otherwise for the film
// playing.

import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/wrappers/players/mpv_scaling.dart';

/// As on the system the tests run on: mpv's list separator there may not be in it.
final _dir = Platform.isWindows ? r'C:\Chudder\data\flutter_assets\assets\mpv_shaders' : '/opt/chudder/mpv_shaders';

Map<String, String> _options(
  VideoUpscaling tier, {
  bool animation = false,
  bool hdr = false,
}) => mpvScalingOptions(tier, animation: animation, hdr: hdr, shaderDir: _dir);

/// The shader paths mpv is given, one by one.
List<String> _shaders(Map<String, String> options) => options['glsl-shaders']!
    .split(Platform.isWindows ? ';' : ':')
    .where((path) => path.isNotEmpty)
    .toList();

void main() {
  group('the tiers', () {
    test(
      'off enlarges as mpv does by itself, and only makes a picture smaller properly',
      () {
        expect(_options(VideoUpscaling.off), {...mpvDefaultScaling, ...mpvDownscaling});
        expect(mpvScalingChanges(null, _options(VideoUpscaling.off)), mpvDownscaling);
        expect(mpvDownscaling.keys, everyElement(isIn(mpvDefaultScaling.keys)), reason: 'game mode sets them back');
      },
    );

    test(
      'off after another tier is the off a film starts with: media_kit\'s bilinear, not mpv\'s lanczos',
      () {
        expect(mpvDefaultScaling['scale'], 'bilinear');
        expect(mpvDefaultScaling['dscale'], 'bilinear');
        final sharp = _options(VideoUpscaling.sharp);
        expect(
          mpvScalingChanges(null, sharp).keys,
          unorderedEquals(['scale', 'cscale', ...mpvDownscaling.keys]),
        );
        expect(mpvScalingChanges(sharp, _options(VideoUpscaling.off)), {
          'scale': 'bilinear',
          'cscale': '',
        });
      },
    );

    test('Sharp: mpv\'s sharper filter for enlarging only, no shader', () {
      final options = _options(VideoUpscaling.sharp);
      expect(options['scale'], 'ewa_lanczossharp');
      expect(
        options['cscale'],
        'lanczos',
        reason:
            'what an unset cscale follows from the default scale: 4K chroma as before',
      );
      expect(
        options['dscale'],
        _options(VideoUpscaling.off)['dscale'],
        reason: 'a picture is made smaller the same at every tier',
      );
      expect(_shaders(options), isEmpty);
    });

    test('Best: FSRCNNX for film, Anime4K for animation', () {
      final film = _options(VideoUpscaling.best);
      expect(film['scale'], 'ewa_lanczossharp');
      expect(
        _shaders(film).map((path) => path.split(RegExp(r'[\\/]')).last),
        filmShaders,
      );
      expect(_shaders(film).first, startsWith(_dir));
      final animation = _options(VideoUpscaling.best, animation: true);
      expect(
        _shaders(animation).map((path) => path.split(RegExp(r'[\\/]')).last),
        animationShaders,
      );
      expect(filmShaders.single, contains('FSRCNNX'));
      expect(animationShaders.single, contains('Anime4K_Upscale'));
    });

    test(
      'an HDR film gets Sharp: the shaders left NaN specks in the HDR output',
      () {
        expect(
          _options(VideoUpscaling.best, hdr: true),
          _options(VideoUpscaling.sharp),
        );
        expect(
          _options(VideoUpscaling.best, animation: true, hdr: true),
          _options(VideoUpscaling.sharp),
        );
      },
    );

    test('a 4K video gets no shader, which nothing would enlarge anyway', () {
      expect(isLargeVideo(3840, 1608), isTrue);
      expect(isLargeVideo(3840, 2160), isTrue);
      expect(isLargeVideo(1920, 1080), isFalse);
      expect(isLargeVideo(2560, 1440), isFalse);
      final options = mpvScalingOptions(
        VideoUpscaling.best,
        animation: true,
        hdr: false,
        large: true,
        shaderDir: _dir,
      );
      expect(options, _options(VideoUpscaling.sharp));
    });

    test(
      'a change sets only what differs, and going back to off undoes it all',
      () {
        final best = _options(VideoUpscaling.best);
        expect(
          mpvScalingChanges(null, best).keys,
          unorderedEquals(['scale', 'cscale', 'glsl-shaders', ...mpvDownscaling.keys]),
        );
        expect(
          mpvScalingChanges(
            best,
            _options(VideoUpscaling.best, animation: true),
          ).keys,
          ['glsl-shaders'],
        );
        expect(mpvScalingChanges(best, _options(VideoUpscaling.off)), {
          'scale': mpvDefaultScaling['scale'],
          'cscale': '',
          'glsl-shaders': '',
        });
      },
    );
  });

  group('a poor file', () {
    bool poor(String codec, int width, int height, int? bitRate, {double frameRate = 24}) =>
        isPoorVideo(codec: codec, width: width, height: height, frameRate: frameRate, bitRate: bitRate);

    test('is one with few bits for its size, by codec', () {
      expect(poor('h264', 720, 540, 290000), isTrue);
      expect(poor('h264', 1280, 536, 2500000), isFalse);
      expect(poor('hevc', 1280, 536, 600000), isFalse, reason: 'HEVC does with half');
      expect(poor('h264', 1280, 536, 600000), isTrue);
      expect(poor('mpeg2video', 720, 576, 5000000, frameRate: 25), isFalse, reason: 'an ordinary DVD');
      expect(poor('mpeg2video', 720, 576, 1000000, frameRate: 25), isTrue);
    });

    test('is not told from an unknown bitrate, nor from a high frame rate', () {
      expect(poor('h264', 720, 540, null), isFalse);
      expect(poor('h264', 0, 0, 290000), isFalse);
      expect(poor('h264', 1920, 1080, 3500000, frameRate: 30), isFalse);
      expect(poor('h264', 1920, 1080, 3500000, frameRate: 60), isFalse);
    });

    test('gets Sharp at Best, unless the person says what it is', () {
      expect(
        mpvScalingOptions(VideoUpscaling.best, animation: false, hdr: false, poorFile: true, shaderDir: _dir),
        _options(VideoUpscaling.sharp),
      );
      const subject = UpscalingSubject(poorFile: true);
      expect(subject.poorFileCounts, isTrue);
      expect(subject.copyWith(choice: UpscalingContent.film).poorFileCounts, isFalse);
      expect(subject.copyWith(genresSayAnimation: true).poorFileCounts, isTrue);
    });
  });

  group('film or animation', () {
    test('the genres say animation in the languages metadata comes in', () {
      for (final genres in [
        ['Animation'],
        ['Action', 'Anime'],
        ['Animatie'],
        ['Animación'],
        ['Zeichentrick'],
      ]) {
        expect(genresSayAnimation(genres), isTrue, reason: '$genres');
      }
      expect(genresSayAnimation(['Drama', 'Science Fiction']), isFalse);
      expect(genresSayAnimation(const []), isFalse);
    });

    test(
      'the person\'s choice for the film playing goes before the genres',
      () {
        const fromGenres = UpscalingSubject(genresSayAnimation: true);
        expect(fromGenres.animation, isTrue);
        expect(
          fromGenres.copyWith(choice: UpscalingContent.film).animation,
          isFalse,
        );
        expect(
          const UpscalingSubject()
              .copyWith(choice: UpscalingContent.animation)
              .animation,
          isTrue,
        );
        expect(
          const UpscalingSubject().animation,
          isFalse,
          reason: 'film when nothing says otherwise',
        );
      },
    );
  });

  group('the shaders ship with the app', () {
    test('every shader is in the assets folder, which the app bundles', () {
      for (final name in [...filmShaders, ...animationShaders]) {
        final file = File('$mpvShaderAssetDir/$name');
        expect(file.existsSync(), isTrue, reason: name);
        expect(
          file.readAsStringSync(),
          contains('//!HOOK'),
          reason: '$name is an mpv user shader',
        );
      }
      expect(
        File('pubspec.yaml').readAsStringSync(),
        contains('- $mpvShaderAssetDir/'),
      );
    });

    test('with their licences', () {
      expect(
        File('$mpvShaderAssetDir/FSRCNNX_x2_8-0-4-1.glsl').readAsStringSync(),
        contains('GNU Lesser General Public'),
      );
      expect(
        File('$mpvShaderAssetDir/LICENSE-LGPL-3.0.txt').readAsStringSync(),
        contains('LESSER GENERAL PUBLIC LICENSE'),
      );
      for (final name in animationShaders) {
        expect(
          File('$mpvShaderAssetDir/$name').readAsStringSync(),
          contains('MIT License'),
          reason: name,
        );
      }
      expect(
        File('$mpvShaderAssetDir/LICENSE-Anime4K-MIT.txt').readAsStringSync(),
        contains('MIT License'),
      );
      final notice = File('$mpvShaderAssetDir/NOTICE.txt').readAsStringSync();
      for (final name in [...filmShaders, ...animationShaders]) {
        expect(notice, contains(name), reason: 'NOTICE names $name');
      }
    });
  });

  group('the setting', () {
    test(
      'Sharp by default, stored, and an unknown or missing value reads as Sharp',
      () {
        expect(VideoPlayerSettingsModel().upscaling, VideoUpscaling.sharp);
        final saved = VideoPlayerSettingsModel(
          upscaling: VideoUpscaling.best,
        ).toJson();
        expect(
          VideoPlayerSettingsModel.fromJson(saved).upscaling,
          VideoUpscaling.best,
        );
        expect(
          VideoPlayerSettingsModel.fromJson(
            Map.of(saved)..remove('upscalingQuality'),
          ).upscaling,
          VideoUpscaling.sharp,
        );
        expect(
          VideoPlayerSettingsModel.fromJson(
            Map.of(saved)..['upscalingQuality'] = 'ultra',
          ).upscaling,
          VideoUpscaling.sharp,
        );
      },
    );

    test('up to 0.17: a choice is kept, the old default takes the new one, and off can be chosen since', () {
      VideoUpscaling stored(Map<String, Object?> json) {
        final model = VideoPlayerSettingsModel().toJson()..remove('upscalingQuality');
        return VideoPlayerSettingsModel.fromJson({...model, ...json}).upscaling;
      }

      expect(stored({'upscaling': 'off'}), VideoUpscaling.sharp);
      expect(stored({'upscaling': 'sharp'}), VideoUpscaling.sharp);
      expect(stored({'upscaling': 'best'}), VideoUpscaling.best);
      expect(stored({'upscalingQuality': 'off'}), VideoUpscaling.off);
      expect(stored({'upscaling': 'best', 'upscalingQuality': 'off'}), VideoUpscaling.off);
    });

    test('this device\'s own, and only on Windows', () {
      expect(SettingFields.upscaling.staysHere, isTrue);
      expect(SettingFields.all, contains(SettingFields.upscaling));
      for (final platform in TargetPlatform.values) {
        debugDefaultTargetPlatformOverride = platform;
        expect(
          SettingFields.upscaling.appliesHere,
          platform == TargetPlatform.windows,
          reason: platform.name,
        );
      }
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
