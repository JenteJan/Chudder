// Tracks picked on a details page survive the page reading the item again,
// as it does when the player closes: the server's default subtitle (German on
// a film whose German track is flagged default) went back over the English
// picked before playing, on the chip and for Resume.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/items/media_streams_model.dart';

AudioStreamModel _audio(int index, String language) => AudioStreamModel(
  displayTitle: language,
  name: language,
  codec: 'aac',
  isDefault: false,
  isExternal: false,
  index: index,
  language: language,
  channelLayout: 'stereo',
  sampleRate: 48000,
  channels: 2,
  bitRate: null,
  bitDepth: null,
  profile: null,
  spatialFormat: null,
);

SubStreamModel _sub(int index, String language) => SubStreamModel(
  name: language,
  id: '$index',
  title: language,
  displayTitle: language,
  language: language,
  codec: 'srt',
  isDefault: false,
  isExternal: false,
  index: index,
);

/// The film as the server reads it: German subtitles by default.
MediaStreamsModel _fromServer({List<int> subs = const [3, 4]}) => MediaStreamsModel(
  defaultAudioStreamIndex: 1,
  defaultSubStreamIndex: 3,
  versionStreams: [
    VersionStreamModel(
      name: 'main',
      index: 0,
      defaultAudioStreamIndex: 1,
      defaultSubStreamIndex: 3,
      videoStreams: const [],
      audioStreams: [_audio(1, 'eng')],
      subStreams: [for (final index in subs) _sub(index, index == 3 ? 'ger' : 'eng')],
    ),
  ],
);

void main() {
  test('a subtitle picked by hand stays picked when the film is read again', () {
    final picked = _fromServer().copyWith(defaultSubStreamIndex: 4, pickedByHand: true);
    final again = _fromServer().keepingPickOf(picked);
    expect(again.currentSubStream?.language, 'eng');
    expect(again.pickedByHand, isTrue);
  });

  test('subtitles turned off by hand stay off', () {
    final picked = _fromServer().copyWith(defaultSubStreamIndex: -1, pickedByHand: true);
    expect(_fromServer().keepingPickOf(picked).defaultSubStreamIndex, -1);
  });

  test('nothing picked by hand: the server has its say', () {
    final shown = _fromServer().copyWith(defaultSubStreamIndex: 4);
    expect(_fromServer().keepingPickOf(shown).defaultSubStreamIndex, 3);
    expect(_fromServer().keepingPickOf(null).defaultSubStreamIndex, 3);
  });

  test('a picked track that has gone falls back to the server default', () {
    final picked = _fromServer().copyWith(defaultSubStreamIndex: 4, pickedByHand: true);
    expect(_fromServer(subs: const [3]).keepingPickOf(picked).defaultSubStreamIndex, 3);
  });
}
