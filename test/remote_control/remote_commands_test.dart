// What the server passes on from another Jellyfin app, read as commands; the
// messages are the ones a Jellyfin 12 server sent (measured 2026-12-16 with
// chudder-lab/tools/remote_probe).

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/remote_control/remote_commands.dart';
import 'package:chudder/wrappers/players/jellyfin_session_target.dart';

void main() {
  group('reading', () {
    test('a Play, with where to start and the tracks', () {
      final command = parseRemoteCommand({
        'MessageType': 'Play',
        'Data': {
          'ItemIds': ['7a3a', 'b2c1'],
          'StartPositionTicks': 600000000,
          'PlayCommand': 'PlayNow',
          'ControllingUserId': 'c51b',
          'SubtitleStreamIndex': -1,
          'AudioStreamIndex': 1,
          'StartIndex': 1,
        },
      });
      expect(command, isA<RemotePlay>());
      final play = command as RemotePlay;
      expect(play.mode, RemotePlayMode.now);
      expect(play.orderedIds, ['b2c1']);
      expect(play.startPosition, const Duration(minutes: 1));
      expect(play.audioStreamIndex, 1);
      expect(play.subtitleStreamIndex, -1);
      expect(play.queues, isFalse);
    });

    test('a Play from the beginning says so, and one without a position leaves it to this app', () {
      final fromStart =
          parseRemoteCommand({
                'MessageType': 'Play',
                'Data': {
                  'ItemIds': ['a'],
                  'StartPositionTicks': 0,
                  'PlayCommand': 'PlayNow',
                },
              })
              as RemotePlay;
      expect(fromStart.startPosition, Duration.zero);

      final noPosition =
          parseRemoteCommand({
                'MessageType': 'Play',
                'Data': {
                  'ItemIds': ['a'],
                  'PlayCommand': 'PlayNow',
                },
              })
              as RemotePlay;
      expect(noPosition.startPosition, isNull);
    });

    test('PlayNext and PlayLast queue, PlayShuffle mixes', () {
      RemotePlayMode mode(String command) =>
          (parseRemoteCommand({
                    'MessageType': 'Play',
                    'Data': {
                      'ItemIds': ['a'],
                      'PlayCommand': command,
                    },
                  })
                  as RemotePlay)
              .mode;
      expect(mode('PlayNext'), RemotePlayMode.next);
      expect(mode('PlayLast'), RemotePlayMode.last);
      expect(mode('PlayShuffle'), RemotePlayMode.shuffle);
      expect(mode('PlayInstantMix'), RemotePlayMode.now);
    });

    test('a Playstate, and a Seek with its position', () {
      final pause =
          parseRemoteCommand({
                'MessageType': 'Playstate',
                'Data': {'Command': 'Pause', 'ControllingUserId': 'c51b'},
              })
              as RemotePlaystateCommand;
      expect(pause.command, RemotePlaystate.pause);

      final seek =
          parseRemoteCommand({
                'MessageType': 'Playstate',
                'Data': {'Command': 'Seek', 'SeekPositionTicks': 1200000000},
              })
              as RemotePlaystateCommand;
      expect(seek.command, RemotePlaystate.seek);
      expect(seek.seekTo, const Duration(minutes: 2));

      expect(
        parseRemoteCommand({
          'MessageType': 'Playstate',
          'Data': {'Command': 'Seek'},
        }),
        isNull,
        reason: 'a seek to nowhere',
      );
    });

    test('a GeneralCommand, its arguments as the strings the server sends', () {
      final volume =
          parseRemoteCommand({
                'MessageType': 'GeneralCommand',
                'Data': {
                  'Name': 'SetVolume',
                  'Arguments': {'Volume': '40'},
                },
              })
              as RemoteGeneralCommand;
      expect(volume.name, GeneralCommandType.setvolume);
      expect(volume.intArgument('Volume'), 40);

      final message =
          parseRemoteCommand({
                'MessageType': 'GeneralCommand',
                'Data': {
                  'Name': 'DisplayMessage',
                  'Arguments': {'Header': 'Hi', 'Text': 'From B', 'TimeoutMs': '3000'},
                },
              })
              as RemoteGeneralCommand;
      expect(message.name, GeneralCommandType.displaymessage);
      expect(message.arguments, {'Header': 'Hi', 'Text': 'From B', 'TimeoutMs': '3000'});
    });

    test('anything else is not a command', () {
      expect(parseRemoteCommand({'MessageType': 'UserDataChanged', 'Data': {}}), isNull);
      expect(parseRemoteCommand({'MessageType': 'Sessions', 'Data': []}), isNull);
      expect(
        parseRemoteCommand({
          'MessageType': 'Play',
          'Data': {'ItemIds': []},
        }),
        isNull,
      );
      expect(
        parseRemoteCommand({
          'MessageType': 'GeneralCommand',
          'Data': {'Name': 'NoSuchCommand'},
        }),
        isNull,
      );
    });
  });

  group('capabilities', () {
    test('controllable: plays video and audio, takes media control and the commands it carries out', () {
      final json = chudderCapabilities(controllable: true).toJson();
      expect(json['PlayableMediaTypes'], ['Video', 'Audio']);
      expect(json['SupportsMediaControl'], isTrue);
      expect(
        json['SupportedCommands'],
        containsAll(['DisplayMessage', 'SetVolume', 'Mute', 'Unmute', 'SetAudioStreamIndex', 'SetSubtitleStreamIndex']),
      );
    });

    test('incognito: nothing, so no other app offers it', () {
      final json = chudderCapabilities(controllable: false).toJson();
      expect(json['SupportsMediaControl'], isFalse);
      expect(json['PlayableMediaTypes'], isEmpty);
      expect(json['SupportedCommands'], isEmpty);
    });
  });

  group('the apps to play on', () {
    SessionInfoDto session(
      String device, {
      String client = 'Chudder',
      bool remote = true,
      List<MediaType> media = const [MediaType.video],
    }) => SessionInfoDto(
      id: 'session-$device',
      deviceId: device,
      deviceName: device,
      $Client: client,
      supportsRemoteControl: remote,
      playableMediaTypes: media,
      supportedCommands: const [GeneralCommandType.setvolume],
      nowPlayingItem: device == 'tv' ? const BaseItemDto(name: 'Sintel') : null,
    );

    test('other apps that take remote control - not this one, not a Chromecast receiver, not the uncontrollable', () {
      final targets = controllableSessionTargets(
        [
          session('me'),
          session('pc'),
          session('tv', client: 'Android TV'),
          session('cast', client: 'Chromecast'),
          session('old', remote: false),
          session('radio', media: const [MediaType.audio]),
          session('pc'),
        ],
        ownDeviceId: 'me',
        audio: false,
      );
      expect(targets.map((target) => target.deviceId), ['pc', 'tv']);
      expect(targets.last.nowPlaying, 'Sintel');
      expect(targets.first.supports(GeneralCommandType.setvolume), isTrue);
      expect(targets.first.supports(GeneralCommandType.setaudiostreamindex), isFalse);
    });

    test('for music, the ones that play audio', () {
      final targets = controllableSessionTargets(
        [
          session('pc'),
          session('radio', media: const [MediaType.audio]),
        ],
        ownDeviceId: 'me',
        audio: true,
      );
      expect(targets.map((target) => target.deviceId), ['radio']);
    });
  });
}
