import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/wrappers/players/cast/cast_message_transport.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_cast_protocol.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_receiver_player.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

/// A receiver on the other end of a fake link: records what is sent, and
/// answers Stop the way the Jellyfin receiver does.
class _FakeTransport implements CastMessageTransport {
  final sent = <Map<String, dynamic>>[];
  final closes = <bool>[];
  final _messages = StreamController<String>.broadcast();
  final _links = StreamController<CastLinkEvent>.broadcast();

  /// What the receiver answers Identify with; null for an idle receiver.
  String? identifyReply;

  List<String> get commands => sent.map((message) => message['command'] as String).toList();

  void receive(String message) => _messages.add(message);

  void link(CastLinkEvent event) => _links.add(event);

  @override
  Stream<String> get messages => _messages.stream;

  @override
  Stream<CastLinkEvent> get linkEvents => _links.stream;

  @override
  Future<void> sendMessage(String json) async {
    final message = jsonDecode(json) as Map<String, dynamic>;
    sent.add(message);
    switch (message['command']) {
      case 'Identify':
        final reply = identifyReply;
        if (reply != null) scheduleMicrotask(() => receive(reply));
      case 'Stop':
        scheduleMicrotask(() => receive(_report('playbackstop', position: 600)));
    }
  }

  @override
  Future<void> setVolume(double level) async => volumes.add(level);
  final List<double> volumes = [];

  @override
  final ValueNotifier<RemoteVolumeControl> volumeControl = ValueNotifier(RemoteVolumeControl.unknown);

  @override
  Future<void> refreshVolumeControl() async {}

  @override
  Future<void> close({required bool stopReceiver}) async => closes.add(stopReceiver);
}

class _Player extends JellyfinReceiverPlayer {
  _Player(CastMessageTransport transport, JellyfinCastContext context, {required super.onSessionEnded})
      : super(transport, context, 'Living room');
}

String _report(String type,
        {required int position,
        bool paused = false,
        int runtime = 3600,
        String item = 'item-1',
        int? audio,
        int? subtitle,
        String? session}) =>
    jsonEncode({
      'type': type,
      'data': {
        'ItemId': item,
        'PlayState': {
          'IsPaused': paused,
          'PositionTicks': position * 10000000,
          'AudioStreamIndex': ?audio,
          'SubtitleStreamIndex': ?subtitle,
          'PlaySessionId': ?session,
        },
        'NowPlayingItem': {'Id': item, 'RunTimeTicks': runtime * 10000000},
      },
    });

Map<String, dynamic> _stub(String id, {String type = 'Episode'}) =>
    {'Id': id, 'Name': id, 'Type': type, 'MediaType': 'Video', 'IsFolder': false};

JellyfinCastContext _contextWith({List<Map<String, dynamic>> upcoming = const []}) => JellyfinCastContext(
      serverAddress: 'https://server',
      accessToken: 'token',
      userId: 'user',
      deviceId: 'device',
      serverId: 'server',
      serverVersion: '',
      itemStub: _stub('item-1'),
      startPosition: Duration.zero,
      upcoming: upcoming,
    );

final _context = _contextWith();

class _NoPlaybackModel extends Fake implements PlaybackModel {}

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  late _FakeTransport transport;
  late _Player player;
  late int sessionEnds;

  setUp(() {
    transport = _FakeTransport();
    sessionEnds = 0;
    player = _Player(transport, _context, onSessionEnded: () => sessionEnds++);
    player.stopReasonWait = const Duration(milliseconds: 5);
  });

  // Cancels the PlayNow retry timers of tests that loaded something.
  tearDown(() => player.leave());

  test('over while the link was down, it is over at the end of the film', () async {
    player.resumeAnswerWait = const Duration(milliseconds: 30);
    await player.init(VideoPlayerSettingsModel());
    await player.loadVideo('', true);
    transport.receive(_report('playbackprogress', position: 3580));
    await _settle();
    transport.link(CastLinkEvent.suspended);
    await _settle();
    transport.link(CastLinkEvent.resumed);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(player.lastState.completed, isTrue);
    expect(player.lastState.position, const Duration(hours: 1));
    expect(sessionEnds, 0);
  });

  test('a short loss of the link long ago does not make a stop in mid-film the end', () {
    fakeAsync((async) {
      player.init(VideoPlayerSettingsModel());
      player.loadVideo('', true);
      async.elapse(const Duration(seconds: 6));
      transport.receive(_report('playbackprogress', position: 60));
      async.elapse(const Duration(seconds: 1));
      transport.link(CastLinkEvent.suspended);
      async.elapse(const Duration(seconds: 2));
      transport.link(CastLinkEvent.resumed);
      async.elapse(const Duration(seconds: 1));
      transport.receive(_report('playbackprogress', position: 63));
      async.elapse(const Duration(minutes: 50));
      // Paused there for as long as the film lasts, and told so.
      transport.receive(_report('playstatechange', position: 1500, paused: true));
      async.elapse(const Duration(hours: 2));
      // The app is opened again and the receiver, stopped meanwhile, is silent.
      player.onConnectionResumed();
      async.elapse(const Duration(seconds: 20));
      expect(player.lastState.completed, isFalse);
      expect(sessionEnds, 1);
    });
  });

  group('the device cannot play the stream', () {
    String media(String state, {int session = 1, String? reason}) => jsonEncode({
          'type': 'MEDIA_STATUS',
          'requestId': 0,
          'status': [
            {'mediaSessionId': session, 'playerState': state, 'idleReason': ?reason, 'currentTime': 0},
          ],
        });
    int playNows() => transport.commands.where((command) => command == 'PlayNow').length;

    test('before it ever played: told at once, though the receiver says it plays', () async {
      final places = <Duration>[];
      player.onCannotPlay = places.add;
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true, startPosition: const Duration(minutes: 10));
      transport.receive(_report('playbackstart', position: 0));
      transport.receive(media('BUFFERING'));
      transport.receive(media('IDLE', reason: 'ERROR'));
      await _settle();
      expect(places, [const Duration(minutes: 10)]);
      expect(playNows(), 1);
      // The same again, and what the receiver believes, change nothing.
      transport.receive(media('IDLE', reason: 'ERROR'));
      transport.receive(_report('playbackstop', position: 0));
      await _settle();
      expect(places, hasLength(1));
      expect(sessionEnds, 0);
    });

    test('the receiver says it stopped before the device says why: no one stopped it', () async {
      final places = <Duration>[];
      player.onCannotPlay = places.add;
      player.stopReasonWait = const Duration(milliseconds: 100);
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true, startPosition: const Duration(minutes: 10));
      transport.receive(_report('playbackstart', position: 600));
      await _settle();
      player.debugExpireIdentifyWindow();
      transport.receive(_report('playbackstop', position: 600));
      await _settle();
      expect(sessionEnds, 0);
      transport.receive(media('IDLE', reason: 'ERROR'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(places, hasLength(1));
      expect(sessionEnds, 0);
    });

    test('nobody to tell: an error, and it stays one', () async {
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      transport.receive(media('IDLE', reason: 'ERROR'));
      transport.receive(_report('playbackprogress', position: 0));
      await _settle();
      expect(player.lastState.error, isTrue);
      expect(player.lastState.buffering, isFalse);
      expect(player.lastState.playing, isFalse);
    });

    test('an error of what was on before is not about this item', () async {
      final places = <Duration>[];
      player.onCannotPlay = places.add;
      await player.init(VideoPlayerSettingsModel());
      transport.receive(media('PLAYING', session: 4));
      await _settle();
      await player.loadVideo('', true);
      transport.receive(media('IDLE', session: 4, reason: 'ERROR'));
      await _settle();
      expect(places, isEmpty);
      transport.receive(media('IDLE', session: 5, reason: 'ERROR'));
      await _settle();
      expect(places, hasLength(1));
    });

    test('an answer that there is no media does not stop the item being sent again', () async {
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      transport.receive('{"type":"MEDIA_STATUS","requestId":1,"status":[]}');
      await _settle();
      // ignore: invalid_use_of_protected_member
      expect(player.acknowledged, isFalse);
    });
  });

  test('a converted film, which the receiver gives no length for, has the length the app knows', () async {
    await player.init(VideoPlayerSettingsModel());
    player.knownDuration = () => const Duration(minutes: 81);
    await player.loadVideo('', true);
    expect(player.lastState.duration, const Duration(minutes: 81));
    transport.receive(_report('playbackprogress', position: 100, runtime: 0));
    await _settle();
    expect(player.lastState.duration, const Duration(minutes: 81));
    transport.receive(_report('playbackprogress', position: 103, runtime: 4800));
    await _settle();
    expect(player.lastState.duration, const Duration(minutes: 80), reason: 'its own figure where it has one');
  });

  group('buffering on the television', () {
    String media(String state) => jsonEncode({
          'type': 'MEDIA_STATUS',
          'status': [
            {'playerState': state, 'currentTime': 0},
          ],
        });

    test('shows as buffering, and the clock waits, while reports say playing', () async {
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      transport.receive(_report('playbackprogress', position: 0));
      transport.receive(media('BUFFERING'));
      transport.receive(_report('playbackprogress', position: 0));
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(player.lastState.buffering, isTrue);
      expect(player.lastState.position, Duration.zero);

      transport.receive(media('PLAYING'));
      await _settle();
      expect(player.lastState.buffering, isFalse);
      expect(player.lastState.playing, isTrue);
    });

    test('shows as buffering when the receiver says playing before it has the media', () async {
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      transport.receive(media('IDLE'));
      transport.receive(_report('playbackprogress', position: 0));
      await _settle();
      expect(player.lastState.buffering, isTrue);
    });

    test('is over once the position moves, whatever the media state says', () async {
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      transport.receive(media('BUFFERING'));
      transport.receive(_report('playbackprogress', position: 100));
      transport.receive(_report('playbackprogress', position: 103));
      await _settle();
      expect(player.lastState.buffering, isFalse);
    });
  });

  group('the reply to Identify', () {
    test('is the receiver\'s state, not a stop — the cast carries on', () async {
      transport.identifyReply = _report('playbackstop', position: 600);
      await player.init(VideoPlayerSettingsModel());
      await _settle();

      expect(sessionEnds, 0);
      expect(player.lastState.playing, isTrue);
      expect(player.lastState.position, const Duration(seconds: 600));
    });

    test('after the app comes back to the foreground does not end the cast either', () async {
      await player.init(VideoPlayerSettingsModel());
      transport.identifyReply = _report('playbackstop', position: 900, paused: true);
      await player.onConnectionResumed();
      await _settle();

      expect(sessionEnds, 0);
      expect(player.lastState.playing, isFalse);
      expect(player.lastState.position, const Duration(seconds: 900));
    });

    test('names the item playing, for adopting a running cast', () async {
      transport.identifyReply = _report('playbackstop', position: 60);
      await player.init(VideoPlayerSettingsModel());

      expect(await player.waitForNowPlayingItem(const Duration(seconds: 1)), 'item-1');
    });
  });

  test('a stop nobody here asked for ends the cast, and the receiver is then only left', () async {
    await player.init(VideoPlayerSettingsModel());
    await Future<void>.delayed(const Duration(milliseconds: 50));
    // Outside the Identify window: someone stopped it on the TV.
    player.debugExpireIdentifyWindow();
    transport.receive(_report('playbackstop', position: 600));
    await _settle();

    expect(sessionEnds, 1);

    await player.dispose();
    expect(transport.closes, [false]);
    expect(transport.commands.where((command) => command == 'Stop'), isEmpty);
  });

  test('the stop that follows our own seek is the stream restarting, not someone taking over', () async {
    await player.init(VideoPlayerSettingsModel());
    player.debugExpireIdentifyWindow();
    await player.seek(const Duration(minutes: 50));
    transport.receive(_report('playbackstop', position: 0));
    await _settle();

    expect(sessionEnds, 0);
  });

  test('the stop at the end of an item carries no position, and still counts as the end', () async {
    await player.init(VideoPlayerSettingsModel());
    player.debugExpireIdentifyWindow();
    transport.receive(_report('playbackprogress', position: 3590));
    transport.receive(_report('playbackstop', position: 0));
    await _settle();

    expect(sessionEnds, 0);
    expect(player.lastState.completed, isTrue);
  });

  test('a stop near the end is the item finishing, not someone taking over', () async {
    await player.init(VideoPlayerSettingsModel());
    player.debugExpireIdentifyWindow();
    transport.receive(_report('playbackprogress', position: 3590));
    transport.receive(_report('playbackstop', position: 3590));
    await _settle();

    expect(sessionEnds, 0);
    expect(player.lastState.completed, isTrue);
  });

  test('stopping casting stops the receiver before closing the session', () async {
    await player.init(VideoPlayerSettingsModel());
    await player.dispose();

    expect(transport.commands.last, 'Stop');
    expect(transport.closes, [true]);
    expect(sessionEnds, 0);
  });

  test('leaving closes the session without stopping the TV, and sends nothing after', () async {
    await player.init(VideoPlayerSettingsModel());
    await player.leave();
    await player.stop();
    await player.dispose();

    expect(transport.commands, ['Identify']);
    expect(transport.closes, [false]);
  });

  test('the transport reporting the session over ends the cast', () async {
    await player.init(VideoPlayerSettingsModel());
    transport.link(CastLinkEvent.ended);
    await _settle();

    expect(sessionEnds, 1);
  });

  test('a dropped link is told apart from the TV stalling', () async {
    await player.init(VideoPlayerSettingsModel());
    expect(player.linkSuspended, isFalse);
    transport.link(CastLinkEvent.suspended);
    await _settle();
    expect(player.linkSuspended, isTrue);

    transport.receive(_report('playbackprogress', position: 10));
    await _settle();
    expect(player.linkSuspended, isFalse);
  });

  test('a receiver that never answers after the link is back ends the cast', () async {
    await player.init(VideoPlayerSettingsModel());
    player.resumeAnswerWait = const Duration(milliseconds: 60);
    transport.link(CastLinkEvent.suspended);
    transport.link(CastLinkEvent.resumed);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(sessionEnds, 1);
    expect(player.lastState.buffering, isFalse);
  });

  test('a receiver that answers after the link is back keeps the cast', () async {
    await player.init(VideoPlayerSettingsModel());
    player.resumeAnswerWait = const Duration(milliseconds: 120);
    transport.link(CastLinkEvent.suspended);
    transport.link(CastLinkEvent.resumed);
    await _settle();
    transport.receive(_report('playbackprogress', position: 30));
    await Future<void>.delayed(const Duration(milliseconds: 250));

    expect(sessionEnds, 0);
  });

  test('a suspended link shows buffering until the receiver answers again', () async {
    await player.init(VideoPlayerSettingsModel());
    transport.link(CastLinkEvent.suspended);
    await _settle();
    expect(player.lastState.buffering, isTrue);

    transport.identifyReply = _report('playbackstop', position: 700);
    transport.link(CastLinkEvent.resumed);
    await _settle();
    expect(player.lastState.buffering, isFalse);
    expect(sessionEnds, 0);
  });

  group('a receiver that has taken the item but not started it', () {
    // What the receiver sends as it takes a PlayNow: its volume, around a play
    // state that is empty - nothing loaded, position zero, not paused.
    String volumeOnly(int level) => jsonEncode({
          'type': 'volumechange',
          'data': {
            'PlayState': {'IsPaused': false, 'PositionTicks': 0, 'VolumeLevel': level},
            'NowPlayingItem': <String, dynamic>{},
          },
        });

    test('is not playing yet: its empty play state does not start the clock', () async {
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true, startPosition: const Duration(minutes: 20));
      transport.receive(volumeOnly(40));
      await _settle();

      expect(player.lastState.buffering, isTrue);
      expect(player.lastState.position, const Duration(minutes: 20));
      expect(player.remoteVolumeLevel, 40);

      transport.receive(_report('playbackstart', position: 1200));
      await _settle();
      expect(player.lastState.buffering, isFalse);
      expect(player.lastState.playing, isTrue);
      expect(player.lastState.position, const Duration(minutes: 20));
    });

    test('is given up on, as an error, when it never does', () async {
      player.startDeadline = const Duration(milliseconds: 150);
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      transport.receive(volumeOnly(40));
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(player.lastState.error, isTrue);
      expect(player.lastState.playing, isFalse);
      expect(player.lastState.buffering, isFalse);
      expect(sessionEnds, 0);
    });

    test('and drops the load of an earlier PlayNow has not stopped the item', () async {
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true, startPosition: const Duration(minutes: 1));
      player.debugExpireIdentifyWindow();
      // The second PlayNow reached a receiver still loading for the first.
      transport.receive(_report('playbackstop', position: 0));
      await _settle();

      expect(sessionEnds, 0);
      expect(player.lastState.buffering, isTrue);
      expect(player.lastState.position, const Duration(minutes: 1));

      transport.receive(_report('playbackstart', position: 60));
      await _settle();
      expect(player.lastState.playing, isTrue);
      expect(player.lastState.buffering, isFalse);
      expect(sessionEnds, 0);

      // Once it plays, a stop is a stop again.
      transport.receive(_report('playbackstop', position: 90));
      await _settle();
      expect(sessionEnds, 1);
    });

    test('that does start is not given up on', () async {
      player.startDeadline = const Duration(milliseconds: 150);
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      transport.receive(_report('playbackstart', position: 0));
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(player.lastState.error, isFalse);
      expect(player.lastState.playing, isTrue);
    });
  });

  test('the lowest volume is not the loudest', () async {
    for (final level in [50.0, 1.0, 0.5, 0.0]) {
      await player.setVolume(level);
    }
    expect(transport.volumes, [0.5, 0.01, 0.005, 0.0]);
  });

  test('PlayNow always says which subtitle, -1 for none', () async {
    await player.init(VideoPlayerSettingsModel());
    await player.loadVideo('', true);
    final playNow = transport.sent.firstWhere((message) => message['command'] == 'PlayNow');

    expect((playNow['options'] as Map)['subtitleStreamIndex'], -1);
    expect(playNow['receiverName'], 'Living room');
  });

  group('with subtitles off', () {
    Iterable<Map<String, dynamic>> subtitleCommands() =>
        transport.sent.where((message) => message['command'] == 'SetSubtitleStreamIndex');

    test('the TV is told again once the item plays, as its player picks a track by itself', () async {
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      await _settle();
      expect(subtitleCommands(), isEmpty, reason: 'nothing to clear before the item has started');

      transport.receive(_report('playbackstart', position: 0));
      await _settle();
      expect(subtitleCommands().map((message) => (message['options'] as Map)['index']), [-1]);

      transport.receive(_report('playbackprogress', position: 5));
      await _settle();
      expect(subtitleCommands(), hasLength(1), reason: 'once per load, not on every report');
    });

    test('the second telling still goes when the TV reports the track it picked', () async {
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      await _settle();
      // The receiver turned a track on by itself and says so: that is its
      // choice, not the app's, and subtitles are still meant to be off.
      transport.receive(_report('playbackstart', position: 0, audio: 1, subtitle: 3));
      await _settle();
      expect(subtitleCommands(), hasLength(1));

      await Future<void>.delayed(const Duration(milliseconds: 4200));
      expect(subtitleCommands().map((message) => (message['options'] as Map)['index']), [-1, -1]);
    });

    test('a chosen subtitle is left alone', () async {
      player = _Player(
        transport,
        JellyfinCastContext(
          serverAddress: 'https://server',
          accessToken: 'token',
          userId: 'user',
          deviceId: 'device',
          serverId: 'server',
          serverVersion: '',
          itemStub: _stub('item-1'),
          startPosition: Duration.zero,
          subtitleStreamIndex: 5,
        ),
        onSessionEnded: () => sessionEnds++,
      );
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      transport.receive(_report('playbackstart', position: 0));
      await _settle();

      expect(subtitleCommands(), isEmpty);
    });
  });

  group('starting part-way in', () {
    Future<void> startAt(int seconds) async {
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true, startPosition: Duration(seconds: seconds));
    }

    test('the receiver\'s 0:00 while it seeks there is not taken for the position', () async {
      await startAt(744);
      transport.receive(_report('playbackstart', position: 0));
      transport.receive(_report('playbackprogress', position: 1));
      await _settle();
      expect(player.lastState.position.inSeconds, inInclusiveRange(744, 745));

      transport.receive(_report('playbackprogress', position: 746));
      await _settle();
      expect(player.lastState.position.inSeconds, 746);
    });

    test('a track change keeps the place instead of restarting the episode', () async {
      await startAt(744);
      transport.receive(_report('playbackprogress', position: 750));
      await _settle();

      await player.setMaxBitrate(8000000);
      transport.receive(_report('playbackstart', position: 0));
      await _settle();
      await player.setMaxBitrate(4000000);

      final playNows = transport.sent.where((message) => message['command'] == 'PlayNow').toList();
      final lastStart = (playNows.last['options'] as Map)['startPositionTicks'] as int;
      expect(lastStart ~/ 10000000, inInclusiveRange(750, 765), reason: "where it was playing, not the receiver's 0:00");
    });

    test('a receiver that really is elsewhere is believed after a while', () async {
      player.startHoldLimit = const Duration(milliseconds: 50);
      await startAt(744);
      transport.receive(_report('playbackprogress', position: 300));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      transport.receive(_report('playbackprogress', position: 303));
      await _settle();
      expect(player.lastState.position.inSeconds, 303);
    });

    test('the next item in the queue starts at its own beginning', () async {
      await startAt(744);
      transport.receive(_report('playbackstart', position: 0, item: 'item-2'));
      await _settle();
      expect(player.lastState.position.inSeconds, 0);
    });
  });

  group('the queue', () {
    List<Map<String, dynamic>> playNowItems() => [
          for (final item in (transport.sent.firstWhere((m) => m['command'] == 'PlayNow')['options'] as Map)['items']
              as List)
            item as Map<String, dynamic>,
        ];

    test('goes to the receiver with the item, so it carries on when the app is gone', () async {
      player = _Player(transport, _contextWith(upcoming: [_stub('item-2'), _stub('item-3')]),
          onSessionEnded: () => sessionEnds++);
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);

      expect(playNowItems().map((item) => item['Id']), ['item-1', 'item-2', 'item-3']);
      expect(playNowItems().first['Type'], 'Episode');
    });

    test('a lone episode is sent as a video so the receiver builds no queue of its own', () async {
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);

      expect(playNowItems(), hasLength(1));
      expect(playNowItems().single['Type'], 'Video');
    });

    test('an ended item with more queued waits for the receiver instead of starting the next one', () async {
      player = _Player(transport, _contextWith(upcoming: [_stub('item-2')]), onSessionEnded: () => sessionEnds++);
      final followed = <String>[];
      player.onReceiverChangedItem = (id) async => followed.add(id);
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      player.debugExpireIdentifyWindow();

      transport.receive(_report('playbackprogress', position: 3590));
      transport.receive(_report('playbackstop', position: 3590));
      await _settle();
      expect(player.lastState.completed, isFalse);
      expect(sessionEnds, 0);

      transport.receive(_report('playbackstart', position: 1, item: 'item-2'));
      await _settle();
      expect(followed, ['item-2']);
      expect(player.lastState.completed, isFalse);
    });

    test('the app carries on from its own queue when the receiver does not move on', () async {
      player = _Player(transport, _contextWith(upcoming: [_stub('item-2')]), onSessionEnded: () => sessionEnds++)
        ..advanceWait = const Duration(milliseconds: 30);
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      player.debugExpireIdentifyWindow();

      transport.receive(_report('playbackprogress', position: 3590));
      transport.receive(_report('playbackstop', position: 3590));
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(player.lastState.completed, isTrue);
    });

    test('the last item ending completes at once', () async {
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      player.debugExpireIdentifyWindow();

      transport.receive(_report('playbackprogress', position: 3590));
      transport.receive(_report('playbackstop', position: 3590));
      await _settle();

      expect(player.lastState.completed, isTrue);
    });

    test('an item it goes on to by a queue changed here since is not followed', () async {
      player = _Player(transport, _contextWith(upcoming: [_stub('item-2'), _stub('item-3')]),
          onSessionEnded: () => sessionEnds++);
      final followed = <String>[];
      var goneOn = 0;
      player.onReceiverChangedItem = (id) async => followed.add(id);
      player.onQueueOutdated = () async {
        goneOn++;
      };
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      transport.receive(_report('playbackstart', position: 1));

      player.updateUpcoming([_stub('item-3')]);
      transport.receive(_report('playbackstart', position: 1, item: 'item-2'));
      await _settle();
      expect((followed.join(','), goneOn), ('', 1));
    });

    test('a skip with the TV remote is followed, once', () async {
      final followed = <String>[];
      player.onReceiverChangedItem = (id) async => followed.add(id);
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);

      transport.receive(_report('playbackstart', position: 1));
      transport.receive(_report('playbackprogress', position: 10, item: 'item-5'));
      transport.receive(_report('playbackprogress', position: 11, item: 'item-5'));
      await _settle();

      expect(followed, ['item-5']);
    });

    test('an item the receiver moved on to is played with the app tracks, not the ones it picked', () async {
      player.onReceiverChangedItem = (id) async {
        // What the app works out for the next episode: the plain track.
        player.updateItem(itemStub: _stub(id), audioStreamIndex: 2, subtitleStreamIndex: -1);
        player.checkReceiverTracks();
      };
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      transport.receive(_report('playbackstart', position: 1, audio: 2, subtitle: -1));
      await _settle();
      final before = transport.sent.where((message) => message['command'] == 'PlayNow').length;

      // The file flags its described track (3) as the default; the receiver took it.
      transport.receive(_report('playbackstart', position: 1, item: 'item-2', audio: 3, subtitle: -1));
      await Future<void>.delayed(const Duration(seconds: 6)); // the restart waits out its Stop, 5 s against this fake

      final playNows = transport.sent.where((message) => message['command'] == 'PlayNow').toList();
      expect(playNows.length, before + 1, reason: 'one restart to put it right');
      expect((playNows.last['options'] as Map)['audioStreamIndex'], 2);

      // Its report of the track it now plays asks for nothing more.
      transport.receive(_report('playbackprogress', position: 5, item: 'item-2', audio: 2, subtitle: -1));
      await _settle();
      expect(transport.sent.where((message) => message['command'] == 'PlayNow').length, before + 1);
    });

    test('the restart waits for the stop to reach the server, or the TV covers the new item with its idle screen',
        () async {
      // The receiver confirms the stop at once, but the server lists it as
      // playing for a while longer: its idle screen comes up only after that.
      var serverPlaying = true;
      final asked = <String>[];
      player.serverStillPlaying = (name) async {
        asked.add(name);
        return serverPlaying;
      };
      player.onReceiverChangedItem = (id) async {
        player.updateItem(itemStub: _stub(id), audioStreamIndex: 2, subtitleStreamIndex: -1);
        player.checkReceiverTracks();
      };
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      transport.receive(_report('playbackstart', position: 1, audio: 2, subtitle: -1));
      await _settle();
      final before = transport.sent.where((message) => message['command'] == 'PlayNow').length;

      player.serverStopWait = const Duration(seconds: 20);
      transport.receive(_report('playbackstart', position: 1, item: 'item-2', audio: 3, subtitle: -1));
      await Future<void>.delayed(const Duration(seconds: 7)); // past the Stop's own wait, 5 s against this fake
      expect(transport.commands, contains('Stop'));
      expect(transport.sent.where((message) => message['command'] == 'PlayNow').length, before,
          reason: 'the server still shows the TV playing');
      expect(asked, everyElement('Living room'));

      serverPlaying = false;
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(transport.sent.where((message) => message['command'] == 'PlayNow').length, before + 1);
    });

    test('a server that never takes the stop holds the restart up only for a while', () async {
      player.serverStillPlaying = (_) async => true;
      player.serverStopWait = const Duration(seconds: 1);
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      transport.receive(_report('playbackstart', position: 30));
      await _settle();
      final before = transport.sent.where((message) => message['command'] == 'PlayNow').length;

      await player.setMaxBitrate(4000000);
      expect(transport.sent.where((message) => message['command'] == 'PlayNow').length, before + 1);
    });

    test('an item the receiver moved on to with the right tracks is left alone', () async {
      player.onReceiverChangedItem = (id) async {
        player.updateItem(itemStub: _stub(id), audioStreamIndex: 2, subtitleStreamIndex: -1);
        player.checkReceiverTracks();
      };
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      transport.receive(_report('playbackstart', position: 1, audio: 2));
      await _settle();
      final before = transport.sent.where((message) => message['command'] == 'PlayNow').length;

      transport.receive(_report('playbackstart', position: 1, item: 'item-2', audio: 2));
      await _settle();
      expect(transport.sent.where((message) => message['command'] == 'PlayNow').length, before);
    });

    test('reports of the item just left do not drag the app back', () async {
      final followed = <String>[];
      player.onReceiverChangedItem = (id) async => followed.add(id);
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);

      player.updateItem(itemStub: _stub('item-2'));
      transport.receive(_report('playbackprogress', position: 3000));
      await _settle();

      expect(followed, isEmpty);
    });

    test('a TV still on an earlier cast is not followed while our item is on its way', () async {
      final followed = <String>[];
      player.onReceiverChangedItem = (id) async => followed.add(id);
      transport.identifyReply = _report('playbackstop', position: 500, item: 'item-9');
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      transport.receive(_report('playbackprogress', position: 501, item: 'item-9'));
      await _settle();
      expect(followed, isEmpty);

      // Ours is playing now; what the receiver plays after it is its own doing.
      transport.receive(_report('playbackstart', position: 1));
      transport.receive(_report('playbackstart', position: 1, item: 'item-2'));
      await _settle();
      expect(followed, ['item-2']);
    });

    test('the reply to Identify after a resume shows an item the receiver moved on to', () async {
      final followed = <String>[];
      player.onReceiverChangedItem = (id) async => followed.add(id);
      await player.init(VideoPlayerSettingsModel());
      await player.loadVideo('', true);
      transport.receive(_report('playbackstart', position: 1));

      transport.identifyReply = _report('playbackstop', position: 30, item: 'item-2');
      await player.onConnectionResumed();
      await _settle();

      expect(followed, ['item-2']);
      expect(sessionEnds, 0);
    });
  });

  group('a subtitle switched while the film plays', () {
    SubStreamModel sub(int index, {String codec = 'subrip', String title = 'Dutch'}) => SubStreamModel(
          name: title,
          id: title,
          title: title,
          displayTitle: title,
          language: 'dut',
          codec: codec,
          isDefault: false,
          isExternal: false,
          index: index,
        );
    final model = _NoPlaybackModel();
    var tracks = <SubStreamModel>[];

    /// Playing with [shown] on, from a start with [began].
    Future<void> playing({required int shown, bool adopted = false}) async {
      tracks = [sub(3), sub(4, title: 'English'), sub(5, codec: 'pgssub'), sub(6, codec: 'ass')];
      player = _Player(
        transport,
        JellyfinCastContext(
          serverAddress: 'https://server',
          accessToken: 'token',
          userId: 'user',
          deviceId: 'device',
          serverId: 'server',
          serverVersion: '',
          itemStub: _stub('item-1'),
          startPosition: Duration.zero,
          audioStreamIndex: 1,
          subtitleStreamIndex: shown,
        ),
        onSessionEnded: () {},
      )..subtitleTracks = () => tracks;
      await player.init(VideoPlayerSettingsModel());
      player.debugExpireIdentifyWindow();
      if (adopted) {
        player.updateItem(itemStub: _stub('item-1'), audioStreamIndex: 1, subtitleStreamIndex: shown);
      } else {
        await player.loadVideo('', true, startPosition: const Duration(seconds: 1500));
      }
      transport.receive(_report('playbackprogress', position: 1501, audio: 1, subtitle: shown));
      await _settle();
      transport.sent.clear();
    }

    List<Object?> switches() => [
          for (final message in transport.sent)
            if (message['command'] == 'SetSubtitleStreamIndex') (message['options'] as Map)['index'],
        ];
    final restarts = contains(anyOf('Stop', 'PlayNow'));

    test('off: a text subtitle goes and the film plays on', () async {
      await playing(shown: 3);
      expect(await player.setSubtitleTrack(SubStreamModel.no(), model), -1);
      await _settle();
      expect(switches(), [-1]);
      expect(transport.commands, isNot(restarts));
      expect(player.lastState.buffering, isFalse);
    });

    test('off and on again, and to another text subtitle, plays on', () async {
      await playing(shown: 3);
      await player.setSubtitleTrack(SubStreamModel.no(), model);
      await player.setSubtitleTrack(tracks[0], model);
      await player.setSubtitleTrack(tracks[1], model);
      expect(switches(), [-1, 3, 4]);
      expect(transport.commands, isNot(restarts));
    });

    test('off in a film the app joined plays on', () async {
      await playing(shown: 3, adopted: true);
      await player.setSubtitleTrack(SubStreamModel.no(), model);
      expect(switches(), [-1]);
      expect(transport.commands, isNot(restarts));
    });

    test('off: one drawn into the picture only leaves with a new stream', () async {
      for (final drawn in [5, 6]) {
        await playing(shown: drawn);
        await player.setSubtitleTrack(SubStreamModel.no(), model);
        expect(transport.commands, restarts, reason: 'track $drawn');
      }
    });

    test('to one that is drawn into the picture needs a new stream', () async {
      await playing(shown: 3);
      await player.setSubtitleTrack(tracks[2], model);
      expect(transport.commands, restarts);
    });

    test('on, in a film that began without, asks for the stream again', () async {
      await playing(shown: -1);
      await player.setSubtitleTrack(tracks[0], model);
      expect(transport.commands, restarts);
    });

    test('a subtitle downloaded since moved the numbers: the stream is asked for again', () async {
      await playing(shown: 3);
      tracks = [sub(3, title: 'Downloaded'), sub(4), sub(5, title: 'English')];
      await player.setSubtitleTrack(tracks[1], model);
      expect(transport.commands, restarts);
    });
  });

  group('a change the receiver makes by itself', () {
    SubStreamModel sub(int index, String codec) => SubStreamModel(
          name: '$index',
          id: '$index',
          title: '$index',
          displayTitle: '$index',
          language: 'dut',
          codec: codec,
          isDefault: false,
          isExternal: false,
          index: index,
        );
    final text = sub(3, 'subrip');
    final drawn = sub(5, 'pgssub');
    final styled = sub(6, 'ass');
    final off = SubStreamModel.no();
    final model = _NoPlaybackModel();

    void says(int position, {String type = 'playbackstart', int? subtitle, String session = 'b', int audio = 1}) =>
        transport.receive(_report(type, position: position, audio: audio, subtitle: subtitle, session: session));

    List<(String, Object?)> orders() => [
          for (final message in transport.sent)
            (message['command'] as String, (message['options'] as Map)['index']),
        ];

    void playing(FakeAsync async, {required int shown}) {
      unawaited(player.leave());
      player = _Player(
        transport,
        JellyfinCastContext(
          serverAddress: 'https://server',
          accessToken: 'token',
          userId: 'user',
          deviceId: 'device',
          serverId: 'server',
          serverVersion: '',
          itemStub: _stub('item-1'),
          startPosition: Duration.zero,
          audioStreamIndex: 1,
          subtitleStreamIndex: shown,
        ),
        onSessionEnded: () => sessionEnds++,
      )..subtitleTracks = () => [text, drawn, styled];
      unawaited(player.init(VideoPlayerSettingsModel()));
      async.elapse(const Duration(seconds: 6));
      unawaited(player.loadVideo('', true, startPosition: const Duration(seconds: 1500)));
      async.elapse(const Duration(seconds: 1));
      says(1500, subtitle: shown, session: 'a');
      async.elapse(const Duration(seconds: 30));
      transport.sent.clear();
    }

    void run(String what, void Function(FakeAsync async) body) => test(what, () {
          fakeAsync((async) {
            body(async);
            unawaited(player.leave());
            async.elapse(const Duration(seconds: 1));
          });
        });

    run('on, in a film that began without: the text tracks are there, and it plays on', (async) {
      playing(async, shown: -1);
      unawaited(player.setSubtitleTrack(text, model));
      async.elapse(const Duration(seconds: 1));
      expect(orders(), [('SetSubtitleStreamIndex', 3)]);
      expect(player.lastState.buffering, isFalse);
    });

    run('from text or none to one drawn into the picture', (async) {
      for (final (shown, wanted) in [(3, drawn), (-1, drawn), (-1, styled)]) {
        playing(async, shown: shown);
        unawaited(player.setSubtitleTrack(wanted, model));
        async.elapse(const Duration(seconds: 1));
        expect(orders(), [('SetSubtitleStreamIndex', wanted.index)]);
        expect(player.lastState.buffering, isTrue);
      }
    });

    run('from one drawn into the picture to none, which stays off', (async) {
      playing(async, shown: 5);
      unawaited(player.setSubtitleTrack(off, model));
      async.elapse(const Duration(seconds: 1));
      expect(orders(), [('SetSubtitleStreamIndex', -1)]);
      says(1530, subtitle: -1);
      async.elapse(const Duration(seconds: 6));
      expect(player.lastState.buffering, isFalse);
      expect(orders().skip(1), [('SetSubtitleStreamIndex', -1), ('SetSubtitleStreamIndex', -1)]);
    });

    run('from one drawn into the picture to any other, with one stream', (async) {
      for (final wanted in [text, styled]) {
        playing(async, shown: 5);
        unawaited(player.setSubtitleTrack(wanted, model));
        async.elapse(const Duration(seconds: 1));
        expect(orders(), [('SetSubtitleStreamIndex', wanted.index), ('SetAudioStreamIndex', 1)]);
      }
    });

    run('another quality, with the sound there is', (async) {
      playing(async, shown: -1);
      unawaited(player.setMaxBitrate(4000000));
      async.elapse(const Duration(seconds: 1));
      expect(orders(), [('SetAudioStreamIndex', 1)]);
      expect(transport.sent.single['maxBitrate'], 4000000);
    });

    run('the tracks it is on are told, but not before the ones just picked here play', (async) {
      playing(async, shown: 3);
      final told = <(int?, int?)>[];
      player.reportedTracks.onReported = (tracks) {
        told.add((tracks.audio, tracks.subtitle));
        return true;
      };
      void reports(int position, int subtitle, {int audio = 1}) {
        says(position, type: 'playbackprogress', subtitle: subtitle, session: 'a', audio: audio);
        async.elapse(const Duration(milliseconds: 100));
      }

      reports(1531, 3);
      // Another sender picks the other sound.
      reports(1532, 3, audio: 2);
      expect(told, [(1, 3), (2, 3)]);

      unawaited(player.setSubtitleTrack(off, model));
      reports(1533, 3, audio: 2);
      async.elapse(const Duration(seconds: 20));
      reports(1553, 3, audio: 2);
      reports(1554, -1, audio: 2);
      expect(told.skip(2), [(2, -1)]);
    });

    run('the quality there is already asks for nothing', (async) {
      playing(async, shown: -1);
      unawaited(player.setMaxBitrate(null));
      async.elapse(const Duration(seconds: 1));
      expect(orders(), isEmpty);
      expect(player.lastState.buffering, isFalse);
    });

    run('the conversion before is let go once the next one plays, and only that one', (async) {
      playing(async, shown: -1);
      final replaced = <String>[];
      player.onStreamReplaced = replaced.add;
      unawaited(player.setSubtitleTrack(drawn, model));
      says(1531, type: 'playbackprogress', subtitle: -1, session: 'a');
      says(0, type: 'playbackprogress', subtitle: 5);
      async.elapse(const Duration(seconds: 1));
      expect(replaced, isEmpty, reason: 'nothing plays yet');
      says(1532, subtitle: 5);
      says(1535, type: 'playbackprogress', subtitle: 5);
      async.elapse(const Duration(seconds: 1));
      expect(replaced, ['a']);
    });

    run('the 0:00 of the new stream is not its place, and what the old one still says does not end the wait', (async) {
      playing(async, shown: -1);
      final at = player.lastState.position.inSeconds;
      unawaited(player.setSubtitleTrack(drawn, model));
      says(at + 1, type: 'playbackprogress', subtitle: -1, session: 'a');
      async.elapse(const Duration(seconds: 1));
      expect(player.lastState.buffering, isTrue);
      says(0, type: 'playbackprogress', subtitle: 5);
      async.elapse(const Duration(seconds: 1));
      expect((player.lastState.position.inSeconds, player.lastState.buffering), (at, true));
      says(at + 2, subtitle: 5);
      async.elapse(const Duration(milliseconds: 100));
      expect((player.lastState.position.inSeconds, player.lastState.buffering), (at + 2, false));
    });

    run('a second pick waits for the stream of the first', (async) {
      playing(async, shown: -1);
      unawaited(player.setSubtitleTrack(drawn, model));
      async.elapse(const Duration(milliseconds: 300));
      unawaited(player.setSubtitleTrack(off, model));
      async.elapse(const Duration(milliseconds: 300));
      expect(orders(), [('SetSubtitleStreamIndex', 5)]);
      says(1540, subtitle: 5);
      async.elapse(const Duration(milliseconds: 300));
      expect(orders(), [('SetSubtitleStreamIndex', 5), ('SetSubtitleStreamIndex', -1)]);
    });

    run('without a new stream, with an error, or with other tracks it is handed over anew, once', (async) {
      for (final failure in <void Function()>[
        () => async.elapse(const Duration(seconds: 25)),
        () => transport.receive(jsonEncode({'type': 'playbackerror', 'message': 'NoCompatibleStream'})),
        () => says(1540, subtitle: 3),
      ]) {
        playing(async, shown: -1);
        unawaited(player.setSubtitleTrack(drawn, model));
        async.elapse(const Duration(seconds: 1));
        failure();
        async.elapse(const Duration(seconds: 5));
        expect(transport.commands, ['SetSubtitleStreamIndex', 'Stop', 'PlayNow']);
        final options = transport.sent.last['options'] as Map;
        expect(options['subtitleStreamIndex'], 5);
        expect((options['startPositionTicks'] as int) ~/ 10000000, closeTo(1530, 2));
        unawaited(player.leave());
      }
    });

    run('stopped here meanwhile, the stream that still comes is stopped too', (async) {
      playing(async, shown: -1);
      unawaited(player.setSubtitleTrack(drawn, model));
      async.elapse(const Duration(milliseconds: 200));
      unawaited(player.stop());
      async.elapse(const Duration(seconds: 1));
      transport.sent.clear();
      says(1540, subtitle: 5);
      async.elapse(const Duration(seconds: 1));
      expect(transport.commands, ['Stop']);
    });
  });

  group('a track change on a slow connection', () {
    SubStreamModel sub(int index) => SubStreamModel(
          name: 'Dutch',
          id: 'dut',
          title: 'Dutch',
          displayTitle: 'Dutch',
          language: 'dut',
          codec: 'subrip',
          isDefault: false,
          isExternal: false,
          index: index,
        );
    final model = _NoPlaybackModel();

    Future<void> playingAt(int seconds) async {
      await player.init(VideoPlayerSettingsModel());
      player.debugExpireIdentifyWindow();
      await player.loadVideo('', true, startPosition: Duration(seconds: seconds));
      transport.receive(_report('playbackprogress', position: seconds));
      await _settle();
    }

    Map<String, dynamic> lastPlayNow() =>
        transport.sent.lastWhere((message) => message['command'] == 'PlayNow')['options'] as Map<String, dynamic>;

    test('that keeps the TV at 0:00 for long does not lose the place', () async {
      player.startHoldLimit = const Duration(milliseconds: 40);
      await playingAt(1500);
      await player.setSubtitleTrack(sub(3), model);
      for (var i = 0; i < 4; i++) {
        transport.receive(_report('playbackprogress', position: 0));
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      expect(player.lastState.position.inSeconds, 1500);
    });

    test('and a stop that comes late is of the stream it replaced, not the end of the cast', () async {
      await playingAt(1500);
      await player.setSubtitleTrack(sub(3), model);
      player.debugExpireStopWindow();
      transport.receive(_report('playbackstop', position: 0));
      await _settle();
      expect(sessionEnds, 0);
      transport.receive(_report('playbackprogress', position: 1502));
      await _settle();
      expect(sessionEnds, 0);
      expect(player.lastState.position.inSeconds, 1502);
    });

    test('but when nothing starts after that stop the cast ends, with the place kept', () async {
      player.lateStopWait = const Duration(milliseconds: 60);
      await playingAt(1500);
      await player.setSubtitleTrack(sub(3), model);
      player.debugExpireStopWindow();
      transport.receive(_report('playbackstop', position: 0));
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(sessionEnds, 1);
      expect(player.lastState.position.inSeconds, 1500);
    });

    test('that the TV began at the start of the film is put back to the place once', () async {
      player.startHoldLimit = const Duration(milliseconds: 40);
      await playingAt(1500);
      await player.setSubtitleTrack(sub(3), model);
      transport.receive(_report('playbackprogress', position: 1));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      transport.receive(_report('playbackprogress', position: 4));
      await _settle();
      final seeks = transport.sent.where((message) => message['command'] == 'Seek').toList();
      expect(seeks, hasLength(1));
      expect((seeks.single['options'] as Map)['position'], 1500);
      expect(player.lastState.position.inSeconds, 1500);
    });

    test('while paused stays paused', () async {
      await playingAt(1500);
      await player.pause();
      transport.receive(_report('playstatechange', position: 1500, paused: true));
      await _settle();
      await player.setSubtitleTrack(sub(3), model);
      transport.sent.clear();
      transport.receive(_report('playbackprogress', position: 1501));
      await _settle();
      expect(transport.commands, contains('Pause'));
      expect(player.lastState.playing, isFalse);
    });

    test('while paused stays paused, whatever the stream before still says', () {
      fakeAsync((async) {
        player.init(VideoPlayerSettingsModel());
        player.loadVideo('', true, startPosition: const Duration(seconds: 1500));
        async.elapse(const Duration(seconds: 1));
        transport.receive(_report('playbackstart', position: 1500));
        transport.receive(_report('playbackprogress', position: 1500));
        async.elapse(const Duration(seconds: 1));
        player.pause();
        transport.receive(_report('playstatechange', position: 1500, paused: true));
        async.elapse(const Duration(seconds: 30));

        player.setSubtitleTrack(sub(3), model);
        async.elapse(const Duration(seconds: 8));
        // Of the stream before, standing still where the new one is to begin.
        transport.receive(_report('playbackprogress', position: 1500, paused: true));
        async.elapse(const Duration(seconds: 1));
        // The new one, before it says that it starts.
        transport.receive(_report('playbackprogress', position: 1500));
        async.elapse(const Duration(seconds: 1));
        transport.sent.clear();
        transport.receive(_report('playbackstart', position: 1500));
        async.elapse(const Duration(seconds: 3));
        transport.receive(_report('playbackprogress', position: 1501));
        async.elapse(const Duration(seconds: 1));
        expect(transport.commands, contains('Pause'));
        expect(player.lastState.playing, isFalse);
        // Standing still, it is resumed with the television's own remote.
        transport.receive(_report('playbackprogress', position: 1502, paused: true));
        async.elapse(const Duration(seconds: 15));
        transport.receive(_report('playbackprogress', position: 1503));
        async.elapse(const Duration(seconds: 1));
        expect(player.lastState.playing, isTrue);
      });
    });

    test('and a pause pressed while the TV still loads is done once it plays', () async {
      await playingAt(1500);
      await player.setSubtitleTrack(sub(3), model);
      transport.receive(_report('playbackstart', position: 0));
      await _settle();
      await player.pause();
      transport.sent.clear();
      transport.receive(_report('playbackprogress', position: 1501));
      await _settle();
      expect(transport.commands, contains('Pause'));
      expect(player.lastState.playing, isFalse);
    });

    test('and a second pick meanwhile starts the film once, with the last pick', () async {
      await playingAt(1500);
      final before = transport.commands.where((command) => command == 'PlayNow').length;
      await Future.wait([player.setSubtitleTrack(sub(3), model), player.setSubtitleTrack(sub(4), model)]);
      expect(transport.commands.where((command) => command == 'PlayNow').length, before + 1);
      expect(lastPlayNow()['subtitleStreamIndex'], 4);
      expect((lastPlayNow()['startPositionTicks'] as int) ~/ 10000000, 1500);
    });
  });

  test('a report that names no item does not send the film back to the start', () async {
    await player.init(VideoPlayerSettingsModel());
    await player.loadVideo('', true, startPosition: const Duration(seconds: 1500));
    transport.receive(_report('playbackprogress', position: 1500));
    await _settle();
    transport.receive(jsonEncode({
      'type': 'playbackprogress',
      'data': {
        'PlayState': {'IsPaused': false, 'PositionTicks': 0},
      },
    }));
    await _settle();
    expect(player.lastState.position.inSeconds, 1500);
  });

  test('a receiver error stops the spinner and shows the error', () async {
    await player.init(VideoPlayerSettingsModel());
    await player.loadVideo('', true);
    transport.receive(jsonEncode({'type': 'connectionerror', 'message': ''}));
    await _settle();

    expect(player.lastState.buffering, isFalse);
    expect(player.lastState.error, isTrue);
  });
}
