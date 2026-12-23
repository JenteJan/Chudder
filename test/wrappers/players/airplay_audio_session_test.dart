import 'package:flutter/services.dart';

import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/airplay_output.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';

class _Session implements AudioSession {
  final List<bool> asked = [];

  @override
  Future<bool> setActive(
    bool active, {
    AVAudioSessionSetActiveOptions? avAudioSessionSetActiveOptions,
    AndroidAudioFocusGainType? androidAudioFocusGainType,
    AndroidAudioAttributes? androidAudioAttributes,
    bool? androidWillPauseWhenDucked,
    AudioSessionConfiguration fallbackConfiguration = const AudioSessionConfiguration.music(),
  }) async {
    asked.add(active);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('uk.jentejan.chudder/airplay');

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('The player of this device leaves the audio session alone while AirPlay has it', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => call.method == 'load' ? 0 : null);
    final session = _Session();
    final output = NativeAirPlayOutput();
    await LibMPV.releaseAudioSession(session);
    expect(session.asked, [false], reason: 'nothing on AirPlay yet');

    await output.load('https://example.com/master.m3u8');
    await LibMPV.releaseAudioSession(session);
    expect(session.asked, [false], reason: 'the television would lose the film');

    await output.dispose();
    await LibMPV.releaseAudioSession(session);
    expect(session.asked, [false, false]);
  });

  test('A session that cannot be stopped does not keep the audio session', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'stop') throw PlatformException(code: 'gone');
      return 0;
    });
    final output = NativeAirPlayOutput();
    await output.load('https://example.com/master.m3u8');
    await expectLater(output.dispose(), throwsA(isA<PlatformException>()));
    expect(airPlayHoldsAudio, isFalse);
  });
}
