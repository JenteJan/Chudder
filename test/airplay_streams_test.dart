// What goes out over AirPlay: by what is on the network, for the system does
// not say which of it was chosen.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/profiles/cast_devices.dart';
import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/profiles/format_choices.dart';
import 'package:chudder/wrappers/players/cast/airplay_receiver.dart';

AirPlayReceiver? _found(String model, {String? maker, String? integrator, String? features}) =>
    AirPlayReceiver.fromTxt({'model': model, 'manufacturer': ?maker, 'integrator': ?integrator, 'features': ?features});

final _lg = _found('43UP77006LB', maker: 'LG Electronics', features: '0x7F8AD0,0x38BCB46')!;
final _appleTv = _found('AppleTV14,1', features: '0x4A7FDFD5,0xBC177FDE')!;
final _roku = _found('3810X', maker: 'Roku', integrator: 'Roku')!;

/// `container:video:audio:channels` of each target for films.
List<String> _targets(
  List<AirPlayReceiver> on, {
  CastStreamStep step = CastStreamStep.original,
  FormatChoices choices = const {},
  bool encodes = false,
}) => [
  for (final target in airplayCastProfile(
    on,
    choices: choices,
  ).deviceProfile(step, encodesVideo: encodes).transcodingProfiles!)
    if (target.type == DlnaProfileType.video)
      '${target.container}:${target.videoCodec}:${target.audioCodec}:${target.maxAudioChannels}',
];

const _basic = ['ts:h264:aac:2'];
const _television = ['mp4:hevc:aac:6', 'ts:h264:aac:6'];

void main() {
  test('a receiver is known by its record', () {
    AirPlayReceiverKind? kind(AirPlayReceiver? receiver) => receiver?.kind;
    expect(kind(_lg), AirPlayReceiverKind.television);
    expect(kind(_found('QE55S95D', maker: 'Samsung')), AirPlayReceiverKind.television);
    expect(kind(_appleTv), AirPlayReceiverKind.apple);
    expect(kind(_found('MacBookPro18,4', features: '0x4A7FCFD5,0x38174FDE')), AirPlayReceiverKind.apple);
    expect(kind(_found('Mac17,3')), AirPlayReceiverKind.apple);
    expect(kind(_roku), AirPlayReceiverKind.basic);
    expect(kind(_found('55A6', maker: 'Hisense', integrator: 'Roku')), AirPlayReceiverKind.basic);
    // Programs that imitate an old Apple TV.
    expect(kind(_found('AppleTV3,2')), AirPlayReceiverKind.basic);
    expect(kind(_found('')), AirPlayReceiverKind.basic);
    // A HomePod.
    expect(_found('AudioAccessory5,1', features: '0x4A7FCA00,0x3C356BD0'), isNull);
  });

  test('a television keeps the picture, HEVC in MP4 only', () {
    expect(_targets([_lg]), _television);
    expect(_targets([_lg], encodes: true), ['ts:h264:aac:6']);
    expect(_targets([_lg], step: CastStreamStep.safe), _basic);
  });

  test('an Apple TV keeps the sound too; refused, that goes first', () {
    expect(_targets([_appleTv]), ['mp4:hevc,h264:aac,eac3,ac3,flac:6', 'ts:h264:aac:6']);
    expect(_targets([_appleTv], step: CastStreamStep.keepVideo), ['mp4:hevc,h264:aac:6', 'ts:h264:aac:6']);
  });

  test('several get what they all play, and nothing known gets the least', () {
    expect(_targets([_appleTv, _lg]), _television);
    expect(_targets([_appleTv, _lg, _roku]), _basic);
    expect(_targets([]), _basic);
  });

  test('the viewer has the last word', () {
    const always = {PlaybackFormat.hevc: FormatChoice.original};
    const never = {PlaybackFormat.hevc: FormatChoice.convert};
    expect(_targets([_lg, _roku], choices: always), _television);
    expect(_targets([_lg], choices: never), ['ts:h264:aac:6']);
    expect(_targets([_lg], choices: {PlaybackFormat.dolby: FormatChoice.original}).first, 'mp4:hevc:aac,ac3,eac3:6');
  });

  test('a playlist, never the file; a subtitle is in the one or in the picture', () {
    PlaybackInfoDto ask({int? drawn, int? beside}) => CastStreamRequest(
      device: airplayCastProfile([_lg]),
      burnInSubtitle: drawn,
      playlistSubtitle: beside,
    ).playbackInfo();

    expect(ask().enableDirectPlay, isFalse);
    expect(ask().subtitleStreamIndex, -1);
    expect(
      ask().deviceProfile!.transcodingProfiles!
          .where((t) => t.type == DlnaProfileType.video)
          .map((t) => t.protocol)
          .toSet(),
      {MediaStreamProtocol.hls},
    );

    final beside = ask(beside: 4);
    expect((beside.subtitleStreamIndex, beside.alwaysBurnInSubtitleWhenTranscoding), (4, false));
    expect(beside.deviceProfile!.subtitleProfiles!.first.method, SubtitleDeliveryMethod.hls);

    final drawn = ask(drawn: 4);
    expect((drawn.subtitleStreamIndex, drawn.alwaysBurnInSubtitleWhenTranscoding), (4, true));
    expect(drawn.deviceProfile!.subtitleProfiles, isEmpty, reason: 'offered as well it shows twice');
  });

  test('only where the sound can still be changed is there a step for it', () async {
    Future<CastStreamStep?> step(List<AirPlayReceiver> on, CastStreamStep asked) async => (await resolveCastStream(
      CastStreamRequest(device: airplayCastProfile(on), step: asked, sourceVideoCodec: 'hevc', sourceVideoBitrate: 1),
      (_) async => const MediaSourceInfo(transcodingUrl: '/master.m3u8?TranscodeReasons=DirectPlayError'),
    ))?.step;
    expect(await step([_appleTv], CastStreamStep.original), CastStreamStep.original);
    expect(await step([_lg], CastStreamStep.original), CastStreamStep.keepVideo);
  });
}
