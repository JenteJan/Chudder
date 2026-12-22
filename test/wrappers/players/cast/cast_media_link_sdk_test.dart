import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/cast/cast_media_link.dart';
import 'package:chudder/wrappers/players/cast/cast_media_link_sdk.dart';

void main() {
  Map<Object?, Object?> event({String id = '2 url', int state = 2, int idle = 0, bool picture = true}) => {
    'contentId': id,
    'playerState': state,
    'idleReason': idle,
    'position': 3500,
    'duration': 0,
    'picture': picture,
  };

  CastMediaStatus? read(Map<Object?, Object?> event, {bool seen = true}) =>
      androidMediaStatus(event, contentId: '2 url', seen: seen);

  test('A status about the file before is not about this one', () {
    expect(read(event(id: '1 url')), isNull);
    expect(read({...event(), 'contentId': null}), isNull);
    expect(read(event())!.position, const Duration(milliseconds: 3500));
  });

  test('Sound over a black screen is told apart from a picture', () {
    expect(read(event())!.hasPicture, isTrue);
    expect(read(event(picture: false))!.hasPicture, isFalse);
  });

  test('An error of the receiver fails the load, one given up for it does not', () {
    final failed = read({'error': 104, 'type': 'LOAD_FAILED'}, seen: false)!;
    expect(failed.state, CastMediaState.failed);
    expect(failed.error, 104);
    expect(read({'error': 0, 'type': 'LOAD_CANCELLED'}), isNull);
  });

  test('Idle ends the file only once it was heard of', () {
    expect(read(event(state: 1, idle: 1), seen: false), isNull);
    expect(read(event(state: 1, idle: 1))!.state, CastMediaState.finished);
    expect(read(event(state: 1, idle: 2))!.state, CastMediaState.stopped);
    expect(read(event(state: 1, idle: 4), seen: false)!.state, CastMediaState.failed);
  });
}
