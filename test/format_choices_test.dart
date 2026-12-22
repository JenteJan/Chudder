// The viewer's own word on a format, over what the app works out: judged as
// the server judges the question it ends up in.

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/profiles/cast_devices.dart';
import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/profiles/default_profile.dart';
import 'package:chudder/profiles/format_choices.dart';

import 'helpers/jellyfin_conditions.dart';

const _hdrFilm = VideoFile(codec: 'hevc', level: 153, width: 1920, height: 804, bitDepth: 10, rangeType: 'HDR10');
const _uhdFilm = VideoFile(codec: 'hevc', level: 153, width: 3840, height: 2160, bitDepth: 10, rangeType: 'HDR10');
const _sdrFilm = VideoFile(codec: 'hevc', level: 120, width: 1920, height: 1080, bitDepth: 8);
const _h264 = VideoFile(codec: 'h264', level: 40, width: 1920, height: 1080, bitDepth: 8);

DeviceProfile _mpv(FormatChoices choices) =>
    defaultProfile(PlayerOptions.libMPV, platform: TargetPlatform.windows).withFormatChoices(choices);

DeviceProfile _cast(String model, FormatChoices choices) =>
    chromecastCastProfile(model).deviceProfile(CastStreamStep.original).withFormatChoices(choices);

TranscodingProfile _target(DeviceProfile profile) =>
    profile.transcodingProfiles!.singleWhere((entry) => entry.type == DlnaProfileType.video);

void main() {
  test('nothing chosen changes nothing', () {
    final profile = defaultProfile(PlayerOptions.libMPV, platform: TargetPlatform.windows);
    expect(profile.withFormatChoices(const {}).toJson(), profile.toJson());
  });

  test('a player that takes everything still has a format converted', () {
    final profile = _mpv({PlaybackFormat.hevc: FormatChoice.convert, PlaybackFormat.dts: FormatChoice.convert});
    expect(profile.directPlayProfiles!.first.videoCodec, '-hevc,h265');
    expect(profile.directPlayProfiles!.first.audioCodec, '-dts');
    expect(profile.plays(PlaybackFormat.hevc), isFalse);
    expect(profile.plays(PlaybackFormat.av1), isTrue);
    expect(profile.plays(PlaybackFormat.dts), isFalse);
    expect(profile.plays(PlaybackFormat.trueHd), isTrue);
    // Nor is it what the server converts to.
    expect(_target(profile).videoCodec, 'h264');
    expect(_target(profile).audioCodec!.split(','), isNot(contains('dts')));
  });

  test('two sounds left out are both left out', () {
    final profile = _mpv({PlaybackFormat.dolby: FormatChoice.convert, PlaybackFormat.trueHd: FormatChoice.convert});
    expect(profile.directPlayProfiles!.first.audioCodec, '-ac3,eac3,truehd');
  });

  test('4K and HDR are turned down whatever the codec', () {
    final small = _mpv({PlaybackFormat.uhd: FormatChoice.convert});
    expect(playsDirectly(small, _uhdFilm), isFalse);
    expect(playsDirectly(small, _hdrFilm), isTrue);
    expect(small.plays(PlaybackFormat.uhd), isFalse);
    final sdr = _mpv({PlaybackFormat.hdr: FormatChoice.convert});
    expect(playsDirectly(sdr, _hdrFilm), isFalse);
    expect(playsDirectly(sdr, _sdrFilm), isTrue);
    expect(sdr.plays(PlaybackFormat.hdr), isFalse);
  });

  test('a device held to 1080p gets 4K when told to, and one without HEVC gets HEVC', () {
    expect(playsDirectly(_cast('Chromecast HD', const {}), _uhdFilm), isFalse);
    expect(playsDirectly(_cast('Chromecast HD', {PlaybackFormat.uhd: FormatChoice.original}), _uhdFilm), isTrue);
    expect(_cast('Chromecast HD', const {}).plays(PlaybackFormat.uhd), isFalse);

    expect(playsDirectly(_cast('Chromecast', const {}), _hdrFilm), isFalse);
    final told = _cast('Chromecast', {PlaybackFormat.hevc: FormatChoice.original});
    expect(playsDirectly(told, _hdrFilm), isTrue);
    expect(playsDirectly(told, _h264), isTrue);
  });

  test('"original" for a codec lifts what its decoder claims, not the size', () {
    final told = _cast('Chromecast HD', {PlaybackFormat.hevc: FormatChoice.original});
    const deep = VideoFile(codec: 'hevc', level: 186, width: 1920, height: 1080, bitDepth: 12);
    expect(playsDirectly(_cast('Chromecast HD', const {}), deep), isFalse);
    expect(playsDirectly(told, deep), isTrue);
    expect(playsDirectly(told, _uhdFilm), isFalse);
  });

  test('a conversion always has something to convert to', () {
    final none = _cast('Chromecast HD', {for (final format in PlaybackFormat.values) format: FormatChoice.convert});
    expect(_target(none).videoCodec, 'h264');
    expect(_target(none).audioCodec, 'aac,mp3');
    for (final format in PlaybackFormat.values) {
      expect(none.plays(format), isFalse, reason: format.name);
    }
    final all = _cast('Chromecast', {for (final format in PlaybackFormat.values) format: FormatChoice.original});
    for (final format in PlaybackFormat.values) {
      expect(all.plays(format), isTrue, reason: format.name);
    }
  });

  test('stored per device, automatic is not stored, and a newer version\'s word is kept', () {
    StoredFormatChoices stored = {
      'cast:a': {'vvc': 'original', 'hevc': 'convert', 'av1': 'someday'},
    };
    expect(stored.of('cast:a'), {PlaybackFormat.hevc: FormatChoice.convert});
    expect(stored.of('cast:b'), isEmpty);
    stored = stored.choosing('cast:a', PlaybackFormat.hevc, FormatChoice.automatic);
    expect(stored['cast:a'], {'vvc': 'original', 'av1': 'someday'});
    stored = stored.choosing('cast:b', PlaybackFormat.dolby, FormatChoice.original);
    expect(stored.of('cast:b'), {PlaybackFormat.dolby: FormatChoice.original});
    stored = stored.choosing('cast:b', PlaybackFormat.dolby, FormatChoice.automatic);
    expect(stored.keys, ['cast:a']);
  });
}
