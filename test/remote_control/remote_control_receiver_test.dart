// This app tells the server it can be played on and controlled - on every
// socket connect, and again (as not controllable) when incognito goes on or
// "Let other apps control this device" goes off - and a command the server
// passes on reaches the dispatcher, unless the device is not controllable.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_json_converter.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/incognito_mode_provider.dart';
import 'package:chudder/providers/remote_control/remote_control_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket_provider.dart';
import 'package:chudder/screens/login/lock_screen.dart';
import 'package:chudder/util/item_base_model/starting_play.dart';
import 'package:chudder/util/media_keys.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

final _requests = <http.Request>[];
var _inFlight = 0;
var _mostInFlight = 0;
var _slowAnswers = false;

class _Api extends JellyApi {
  @override
  JellyService build() => JellyService(
    ref,
    JellyfinOpenApi.create(
      baseUrl: Uri.parse('http://server'),
      httpClient: MockClient((request) async {
        _requests.add(request);
        _inFlight++;
        if (_inFlight > _mostInFlight) _mostInFlight = _inFlight;
        try {
          if (_slowAnswers) await Future<void>.delayed(const Duration(milliseconds: 60));
          return http.Response('', 204);
        } finally {
          _inFlight--;
        }
      }),
      converter: const FladderJsonConverter(),
    ),
  );
}

class _Socket extends JellyfinWebSocketController {
  final _states = StreamController<WebSocketConnectionState>.broadcast();
  final _messages = StreamController<Map<String, dynamic>>.broadcast();
  WebSocketConnectionState _current = WebSocketConnectionState.disconnected;

  @override
  WebSocketConnectionState build() => WebSocketConnectionState.disconnected;
  @override
  Stream<WebSocketConnectionState> get connectionState => _states.stream;
  @override
  Stream<Map<String, dynamic>> get messages => _messages.stream;
  @override
  WebSocketConnectionState get currentState => _current;

  void connect() {
    _current = WebSocketConnectionState.connected;
    _states.add(_current);
  }

  void deliver(Map<String, dynamic> frame) => _messages.add(frame);
}

class _Playing implements PlaybackModel {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Counts the reports asked for, with the volume each would carry.
class _Player extends VideoPlayerNotifier {
  _Player(super.ref);

  final reported = <double>[];
  final pressed = <MediaCommand>[];

  @override
  Future<void> mediaCommand(MediaCommand command, MediaCommandSource source) async => pressed.add(command);

  @override
  void reportNow() => reported.add(ref.read(videoPlayerSettingsProvider).internalVolume);
}

/// What the player says of its volume.
final _control = StateProvider<RemoteVolumeControl>((ref) => RemoteVolumeControl.adjustable);

const _volumeCommands = ['SetVolume', 'VolumeUp', 'VolumeDown', 'Mute', 'Unmute', 'ToggleMute'];

List<String> _volumeOffered() => [
  for (final command in _capabilityPosts.last['SupportedCommands'] as List)
    if (_volumeCommands.contains(command)) '$command',
];

final _incognito = StateProvider<bool>((ref) => false);

List<Map<String, dynamic>> get _capabilityPosts => [
  for (final request in _requests)
    if (request.url.path.endsWith('/Sessions/Capabilities/Full')) jsonDecode(request.body) as Map<String, dynamic>,
];

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  late ProviderContainer container;
  late _Socket socket;
  late _Player player;

  setUp(() async {
    _requests.clear();
    _mostInFlight = 0;
    _slowAnswers = false;
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        jellyApiProvider.overrideWith(_Api.new),
        jellyfinWebSocketControllerProvider.overrideWith(() => socket = _Socket()),
        videoPlayerProvider.overrideWith((ref) => player = _Player(ref)),
        incognitoProvider.overrideWith((ref) => ref.watch(_incognito)),
        volumeControlProvider.overrideWith((ref) => ref.watch(_control)),
      ],
    );
    container.read(jellyfinWebSocketControllerProvider);
    // Watched, as the app's root watches it.
    container.listen(remoteControlProvider, (_, _) {});
  });

  tearDown(() => container.dispose());

  test('each socket connect says the app is controllable; incognito says it is not', () async {
    expect(_capabilityPosts, isEmpty, reason: 'nothing before the socket is up');
    socket.connect();
    await _settle();
    expect(_capabilityPosts, hasLength(1));
    expect(_capabilityPosts.single['SupportsMediaControl'], isTrue);
    expect(_capabilityPosts.single['PlayableMediaTypes'], ['Video', 'Audio']);

    container.read(_incognito.notifier).state = true;
    await _settle();
    expect(_capabilityPosts, hasLength(2));
    expect(_capabilityPosts.last['SupportsMediaControl'], isFalse);

    socket.connect();
    await _settle();
    expect(_capabilityPosts.last['SupportsMediaControl'], isFalse, reason: 'a reconnect keeps incognito');
  });

  test('switched back and forth while a post is on its way: one post at a time, the last says how it is now', () async {
    socket.connect();
    await _settle();
    _slowAnswers = true;
    final settings = container.read(videoPlayerSettingsProvider.notifier);
    settings.setAllowRemoteControl(false);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    settings.setAllowRemoteControl(true);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    settings.setAllowRemoteControl(false);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(_mostInFlight, 1, reason: 'a later post could otherwise land before an earlier one');
    expect(_capabilityPosts.last['SupportsMediaControl'], isFalse);
    expect(_capabilityPosts, hasLength(3), reason: 'the connect, the first switch, and one for the rest');
  });

  test('a Play from the server reaches the app; held while locked, it starts on unlock', () async {
    final runs = <String>[];
    container.read(remoteControlProvider).attachRunner((play, {required queue, start}) async {
      runs.add('${queue ? 'queue' : 'play'} ${play.itemIds.join(',')}');
    });
    container.read(lockScreenActiveProvider.notifier).state = true;
    socket.deliver({
      'MessageType': 'Play',
      'Data': {
        'ItemIds': ['film'],
        'PlayCommand': 'PlayNow',
      },
    });
    await _settle();
    expect(runs, isEmpty);

    container.read(lockScreenActiveProvider.notifier).state = false;
    await _settle();
    expect(runs, ['play film']);
  });

  test('the pause button of another app pauses or plays, and is no media key', () async {
    Future<void> press() async {
      socket.deliver({
        'MessageType': 'Playstate',
        'Data': {'Command': 'PlayPause'},
      });
      await _settle();
    }

    container.read(playBackModel.notifier).state = _Playing();
    final state = container.read(mediaPlaybackProvider.notifier);
    state.state = state.state.copyWith(playing: true);
    await press();
    state.state = state.state.copyWith(playing: false);
    await press();
    expect(player.pressed, [MediaCommand.pause, MediaCommand.play]);
  });

  test('a stop while a play is still being fetched calls it off', () async {
    StartingPlay? starting;
    container.read(remoteControlProvider).attachRunner((play, {required queue, start}) async => starting = start);
    socket.deliver({
      'MessageType': 'Play',
      'Data': {
        'ItemIds': ['film'],
        'PlayCommand': 'PlayNow',
      },
    });
    await _settle();
    expect(starting!.calledOff, isFalse);
    socket.deliver({
      'MessageType': 'Playstate',
      'Data': {'Command': 'Stop'},
    });
    await _settle();
    expect(starting!.calledOff, isTrue);
  });

  test('a volume set from another app is reported back at once, once for a whole drag', () async {
    container.read(remoteControlProvider);
    container.read(videoPlayerProvider);
    for (final level in ['80', '60', '45']) {
      socket.deliver({
        'MessageType': 'GeneralCommand',
        'Data': {
          'Name': 'SetVolume',
          'Arguments': {'Volume': level},
        },
      });
      await _settle();
    }
    expect(container.read(videoPlayerSettingsProvider).internalVolume, 45);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(player.reported, [45], reason: "the other app's slider goes by what is reported");
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    final android = platform == TargetPlatform.android;
    test('surround sound going out as it is on ${platform.name}: ${android ? 'only up and down, which go to '
        'the system' : 'no volume'} offered, and all of it again after', () async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final asked = <String>[];
      final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(const MethodChannel('uk.jentejan.chudder/volume_keys'), (call) async {
        asked.add('${call.method} ${call.arguments}');
        return null;
      });
      Future<void> command(String name, [Map<String, String> arguments = const {}]) async {
        socket.deliver({
          'MessageType': 'GeneralCommand',
          'Data': {'Name': name, 'Arguments': arguments},
        });
        await _settle();
      }

      socket.connect();
      await _settle();
      expect(_volumeOffered(), unorderedEquals(_volumeCommands));

      container.read(_control.notifier).state = RemoteVolumeControl.fixed;
      await _settle();
      expect(_capabilityPosts, hasLength(2), reason: 'said the moment it changes');
      expect(_volumeOffered(), android ? ['VolumeUp', 'VolumeDown'] : isEmpty);
      expect(_capabilityPosts.last['SupportedCommands'], contains('SetAudioStreamIndex'));
      await command('VolumeUp');
      await command('VolumeDown');
      expect(asked, android ? ['step true', 'step false'] : isEmpty);

      container.read(_control.notifier).state = RemoteVolumeControl.adjustable;
      await _settle();
      expect(_capabilityPosts, hasLength(3));
      expect(_volumeOffered(), unorderedEquals(_volumeCommands));
      asked.clear();
      await command('SetVolume', {'Volume': '50'});
      await command('VolumeDown');
      expect(asked, isEmpty);
      expect(container.read(videoPlayerSettingsProvider).internalVolume, 45);
    });
  }

  test('"Let other apps control this device" off: nothing offered at once, and no command taken', () async {
    final runs = <String>[];
    container.read(remoteControlProvider).attachRunner((play, {required queue, start}) async => runs.add('play'));
    socket.connect();
    await _settle();
    expect(_capabilityPosts.last['SupportsMediaControl'], isTrue, reason: 'on by default');

    container.read(videoPlayerSettingsProvider.notifier).setAllowRemoteControl(false);
    await _settle();
    expect(_capabilityPosts, hasLength(2), reason: 're-posted the moment it is switched');
    expect(_capabilityPosts.last['SupportsMediaControl'], isFalse);
    expect(_capabilityPosts.last['PlayableMediaTypes'], isEmpty);
    expect(_capabilityPosts.last['SupportedCommands'], isEmpty);

    socket.deliver({
      'MessageType': 'Play',
      'Data': {
        'ItemIds': ['film'],
        'PlayCommand': 'PlayNow',
      },
    });
    await _settle();
    expect(runs, isEmpty, reason: 'a play sent before the server caught up is still refused');

    container.read(videoPlayerSettingsProvider.notifier).setAllowRemoteControl(true);
    await _settle();
    expect(_capabilityPosts, hasLength(3));
    expect(_capabilityPosts.last['SupportsMediaControl'], isTrue);
  });
}
