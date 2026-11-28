import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/util/streams_selection.dart';

AudioStreamModel _audio(int index, String title, {String language = 'eng'}) => AudioStreamModel(
      displayTitle: title,
      name: '',
      codec: 'eac3',
      isDefault: false,
      isExternal: false,
      index: index,
      language: language,
      channelLayout: '5.1',
      sampleRate: 48000,
      channels: 6,
      bitRate: null,
      bitDepth: null,
      profile: null,
      spatialFormat: null,
    );

// The release that started this: the described track flagged as the default.
final _avatar = [
  _audio(2, 'English - Dolby Digital+ - 5.1'),
  _audio(3, 'Descriptive track - English - Dolby Digital+ - 5.1 - Default'),
];

void main() {
  test('described tracks are told apart by their names', () {
    expect(isDescribedAudio(_avatar[1]), isTrue);
    expect(isDescribedAudio(_audio(4, 'English - Audio Description - AAC')), isTrue);
    expect(isDescribedAudio(_audio(5, 'English - AD - Stereo')), isTrue);
    expect(isDescribedAudio(_avatar[0]), isFalse);
    expect(isDescribedAudio(_audio(6, 'Track 1 - HE-AAC - 5.1 - Default', language: 'und')), isFalse);
  });

  test('a file that makes the described track its default plays the plain one', () {
    expect(avoidDescribedAudio(_avatar, 3), 2);
  });

  test('a plain default is left alone', () {
    expect(avoidDescribedAudio(_avatar, 2), 2);
  });

  test('the plain track in the same language is preferred', () {
    final streams = [
      _audio(1, 'Japanese - AAC', language: 'jpn'),
      _audio(2, 'English - AAC'),
      _audio(3, 'English - Descriptive - AAC'),
    ];
    expect(avoidDescribedAudio(streams, 3), 2);
  });

  test('a plain track in another language is not a stand-in', () {
    final streams = [
      _audio(1, 'Japanese - AAC', language: 'jpn'),
      _audio(2, 'English - Descriptive - AAC'),
    ];
    expect(avoidDescribedAudio(streams, 2), 2);
  });

  test('a plain track that names no language may stand in', () {
    final streams = [
      _audio(1, 'Track 1 - AAC', language: 'und'),
      _audio(2, 'English - Descriptive - AAC'),
    ];
    expect(avoidDescribedAudio(streams, 2), 1);
  });

  test('a file with only a described track still plays it', () {
    expect(avoidDescribedAudio([_avatar[1]], 3), 3);
  });

  test('carrying over by name, the next episode would pick the described track again', () {
    // Why playback drops a described track that was not chosen by hand before
    // carrying the previous episode's track on: the match is by name.
    expect(selectAudioStream(true, _avatar[1], _avatar, 2), 3);
  });
}
