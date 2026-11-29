// Which cast the app joins by itself on opening: a Chromecast the server says
// plays something of this user's - never another user's, never an idle one,
// never this device's own session.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/cast_provider.dart';

SessionInfoDto _session({
  String client = 'Chromecast',
  String userId = 'me',
  String deviceId = 'tv',
  String? deviceName = 'TV Living Room',
  bool playing = true,
}) => SessionInfoDto(
  $Client: client,
  userId: userId,
  deviceId: deviceId,
  deviceName: deviceName,
  nowPlayingItem: playing ? const BaseItemDto(id: 'film') : null,
);

void main() {
  String? pick(List<SessionInfoDto> sessions) => runningCastOf(sessions, userId: 'me', ownDeviceId: 'phone')?.device;

  test('a Chromecast playing something of ours is joined', () {
    expect(pick([_session()]), 'TV Living Room');
  });

  test('what plays elsewhere, for someone else, or on nothing is left alone', () {
    expect(pick([_session(client: 'Jellyfin Web')]), isNull, reason: 'not a cast');
    expect(pick([_session(userId: 'someone else')]), isNull, reason: 'not ours');
    expect(pick([_session(playing: false)]), isNull, reason: 'idle');
    expect(pick([_session(deviceId: 'phone')]), isNull, reason: 'this device');
    expect(pick([_session(deviceName: null)]), isNull, reason: 'nothing to look for');
  });

  test('among sessions, the cast is found', () {
    expect(
      pick([_session(client: 'Chudder', deviceId: 'pc', deviceName: 'PC'), _session(deviceName: 'Bedroom TV')]),
      'Bedroom TV',
    );
  });

  test('it says what plays there, so a cast left playing is told apart from a new one', () {
    expect(runningCastOf([_session()], userId: 'me', ownDeviceId: 'phone')?.item, 'film');
  });
}
