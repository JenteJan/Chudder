import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';
import 'package:chudder/wrappers/players/mpv_start_tracks.dart';

AudioStreamModel _audio(int index) => AudioStreamModel(
  displayTitle: 'Audio $index',
  name: '',
  codec: 'aac',
  isDefault: false,
  isExternal: false,
  index: index,
  language: 'eng',
  channelLayout: 'stereo',
  sampleRate: 48000,
  channels: 2,
  bitRate: null,
  bitDepth: null,
  profile: null,
  spatialFormat: null,
);

SubStreamModel _sub(int index, {bool external = false}) => SubStreamModel(
  name: 'Sub $index',
  id: '$index',
  title: 'Sub $index',
  displayTitle: 'Sub $index',
  language: 'eng',
  codec: 'srt',
  isDefault: false,
  isExternal: external,
  index: index,
  url: external ? 'http://server/sub$index.srt' : null,
);

// The playback model's lists: an "off" entry first, then the server's
// streams. Video is stream 0; audio 1-3; subtitles 4-5 in the file, 6 a file
// next to it, listed first as the server does.
final _audioList = [AudioStreamModel.no(), _audio(1), _audio(2), _audio(3)];
final _subList = [
  SubStreamModel.no(),
  _sub(6, external: true),
  _sub(4),
  _sub(5),
];

MpvStartTracks _resolve({
  bool direct = true,
  AudioStreamModel? audio,
  SubStreamModel? sub,
}) => MpvStartTracks.resolve(
  originalFile: direct,
  audioStreams: _audioList,
  wantedAudio: audio,
  subStreams: _subList,
  wantedSub: sub,
);

void main() {
  group('MpvStartTracks', () {
    test(
      'a direct play opens on the picked audio track, counted among the file\'s own',
      () {
        expect(
          _resolve(audio: _audioList[2], sub: SubStreamModel.no()).aid,
          '2',
        );
        expect(
          _resolve(audio: _audioList[3], sub: SubStreamModel.no()).aid,
          '3',
        );
      },
    );

    test(
      'a subtitle inside the file is opened on, counted without the files next to it',
      () {
        expect(_resolve(audio: _audioList[1], sub: _subList[2]).sid, '1');
        expect(_resolve(audio: _audioList[1], sub: _subList[3]).sid, '2');
      },
    );

    test(
      'a subtitle file opens the stream on no subtitle; the file is added once it is open',
      () {
        expect(_resolve(audio: _audioList[1], sub: _subList[1]).sid, 'no');
      },
    );

    test('subtitles off and audio off are said as such', () {
      final tracks = _resolve(
        audio: AudioStreamModel.no(),
        sub: SubStreamModel.no(),
      );
      expect(tracks, const MpvStartTracks(aid: 'no', sid: 'no'));
    });

    test('a track the list does not hold leaves the audio to mpv', () {
      expect(_resolve(audio: _audio(9), sub: null).aid, 'auto');
      expect(_resolve(audio: null, sub: null).aid, 'auto');
    });

    test('a transcode leaves both to mpv: its tracks are not the file\'s', () {
      expect(
        _resolve(direct: false, audio: _audioList[2], sub: _subList[2]),
        MpvStartTracks.auto,
      );
    });
  });

  group('subtitleTrackIdByTitle', () {
    final trackList = {
      'track-list/count': '4',
      'track-list/0/type': 'video',
      'track-list/0/title': '',
      'track-list/0/id': '1',
      'track-list/1/type': 'sub',
      'track-list/1/title': 'chudder-sub-6-x-0',
      'track-list/1/id': '1',
      'track-list/2/type': 'audio',
      'track-list/2/title': 'chudder-sub-7-x-0',
      'track-list/2/id': '1',
      'track-list/3/type': 'sub',
      'track-list/3/title': 'chudder-sub-7-x-0',
      'track-list/3/id': '3',
    };
    Future<String> property(String name) async => trackList[name] ?? '';

    test(
      'finds the subtitle track with the tag, not another kind of track',
      () async {
        expect(
          await subtitleTrackIdByTitle(property, 'chudder-sub-7-x-0'),
          '3',
        );
        expect(
          await subtitleTrackIdByTitle(property, 'chudder-sub-6-x-0'),
          '1',
        );
      },
    );

    test('null for a tag nobody has', () async {
      expect(
        await subtitleTrackIdByTitle(property, 'chudder-sub-9-x-0'),
        isNull,
      );
    });
  });
}
