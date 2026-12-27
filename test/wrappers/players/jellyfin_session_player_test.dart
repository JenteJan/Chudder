// Playing on another Jellyfin app by remote control: what is sent to it, and
// how what the server says about its session turns into the cast controls'
// state - against a fake server link.

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/wrappers/players/jellyfin_session_player.dart';
import 'package:chudder/wrappers/players/jellyfin_session_target.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

/// The server between this app and the other one: records each command, and
/// is told what the other app's session looks like.
class _FakeLink implements JellyfinSessionLink {
  final sent = <String>[];
  final plays = <Map<String, Object?>>[];
  final arguments = <Map<String, String>>[];
  bool closed = false;

  /// How long the server takes over a command.
  Duration answersIn = Duration.zero;
  final _updates = StreamController<SessionInfoDto?>.broadcast();

  void session(SessionInfoDto? session) => _updates.add(session);

  @override
  Stream<SessionInfoDto?> get updates => _updates.stream;

  @override
  Future<void> play({
    required List<String> itemIds,
    int startIndex = 0,
    Duration startPosition = Duration.zero,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {
    sent.add('PlayNow');
    plays.add({
      'ids': itemIds,
      'start': startPosition,
      'source': mediaSourceId,
      'audio': audioStreamIndex,
      'subtitle': subtitleStreamIndex,
    });
  }

  @override
  Future<void> playstate(PlaystateCommand command, {Duration? seekTo}) async =>
      sent.add('${command.value}${seekTo != null ? ' ${seekTo.inSeconds}' : ''}');

  @override
  Future<void> command(GeneralCommandType command, [Map<String, String> arguments = const {}]) async {
    sent.add(command.value!);
    this.arguments.add(arguments);
    if (answersIn > Duration.zero) await Future<void>.delayed(answersIn);
  }

  @override
  Future<void> close() async => closed = true;
}

SessionInfoDto _session({
  String? item,
  int position = 0,
  bool paused = false,
  int runtime = 3600,
  int? audio,
  int? subtitle,
  int? volume,
  List<GeneralCommandType>? takes,
}) => SessionInfoDto(
  supportedCommands: takes,
  id: 'session-1',
  deviceId: 'pc',
  deviceName: 'Living room PC',
  nowPlayingItem: item == null ? null : BaseItemDto(id: item, runTimeTicks: runtime * 10000000),
  playState: PlayerStateInfo(
    positionTicks: item == null ? null : position * 10000000,
    isPaused: paused,
    audioStreamIndex: audio,
    subtitleStreamIndex: subtitle,
    volumeLevel: volume,
  ),
);

const _pc = JellyfinSessionTarget(
  sessionId: 'session-1',
  deviceId: 'pc',
  deviceName: 'Living room PC',
  client: 'Chudder',
  supportedCommands: {'SetVolume', 'SetAudioStreamIndex', 'SetSubtitleStreamIndex'},
  playableMediaTypes: {'Video', 'Audio'},
);

const _browser = JellyfinSessionTarget(
  sessionId: 'session-1',
  deviceId: 'pc',
  deviceName: 'Browser',
  client: 'Jellyfin Web',
  playableMediaTypes: {'Video'},
);

Map<String, dynamic> _stub(String id) => {'Id': id, 'Name': id, 'Type': 'Episode', 'MediaType': 'Video'};

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 10));

class _NoPlaybackModel extends Fake implements PlaybackModel {}

void main() {
  late _FakeLink link;
  late JellyfinSessionPlayer player;
  late int ends;

  JellyfinSessionPlayer playerFor(JellyfinSessionTarget target) {
    link = _FakeLink();
    ends = 0;
    // A short grace: what counts is that a stop has to last, not how long.
    return JellyfinSessionPlayer(link, target, onSessionEnded: () => ends++)
      ..stopGrace = const Duration(milliseconds: 50);
  }

  Future<void> pastGrace() => Future<void>.delayed(const Duration(milliseconds: 80));

  setUp(() async {
    player = playerFor(_pc);
    await player.init(VideoPlayerSettingsModel());
  });

  tearDown(() => player.leave());

  Future<void> load({String item = 'ep-1', List<String> next = const [], Duration at = Duration.zero}) async {
    player.updateItem(
      itemStub: _stub(item),
      mediaSourceId: 'source-1',
      audioStreamIndex: 2,
      subtitleStreamIndex: 5,
      upcoming: [for (final id in next) _stub(id)],
    );
    await player.loadVideo('', true, startPosition: at);
  }

  test('the item goes over with its queue, its version, its tracks and where to start', () async {
    await load(next: ['ep-2', 'ep-3'], at: const Duration(minutes: 12));

    expect(link.sent, ['PlayNow']);
    expect(link.plays.single, {
      'ids': ['ep-1', 'ep-2', 'ep-3'],
      'start': const Duration(minutes: 12),
      'source': 'source-1',
      'audio': 2,
      'subtitle': 5,
    });
    // The play the handoff sends straight after is not repeated as an Unpause.
    await player.play();
    expect(link.sent, ['PlayNow']);
  });

  test('what it played before the item landed is not taken for the item', () async {
    await load(at: const Duration(minutes: 12));
    link.session(_session(item: 'old-film', position: 3000));
    await _settle();
    expect(player.lastState.position, const Duration(minutes: 12));
    expect(player.lastState.buffering, isTrue);

    link.session(_session(item: 'ep-1', position: 722, audio: 2, subtitle: 5, volume: 40));
    await _settle();
    expect(player.lastState.buffering, isFalse);
    expect(player.lastState.playing, isTrue);
    expect(player.lastState.position, const Duration(seconds: 722));
    expect(player.lastState.duration, const Duration(hours: 1));
    expect(player.remoteVolumeLevel, 40);
  });

  test('a drag of the volume sends one at a time, and the last level last', () async {
    link.answersIn = const Duration(milliseconds: 20);
    for (var level = 90; level >= 40; level -= 5) {
      unawaited(player.setVolume(level.toDouble()));
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(link.arguments, [
      {'Volume': '90'},
      {'Volume': '40'},
    ]);
  });

  test('the app there loses its volume while it plays, but for up and down, and gets it back', () async {
    await load();
    const all = [GeneralCommandType.setvolume, GeneralCommandType.volumeup, GeneralCommandType.volumedown];
    link.session(_session(item: 'ep-1', takes: all));
    await _settle();
    expect(player.volumeControl.value, RemoteVolumeControl.adjustable);
    await player.stepVolume(up: true);
    expect(link.sent, ['PlayNow'], reason: 'a level can be set: no steps');

    link.session(_session(item: 'ep-1', takes: all.sublist(1)));
    await _settle();
    expect(player.volumeControl.value, RemoteVolumeControl.steps);
    await player.setVolume(20);
    await player.stepVolume(up: true);
    await player.stepVolume(up: false);
    expect(link.sent, ['PlayNow', 'VolumeUp', 'VolumeDown']);

    link.session(_session(item: 'ep-1', takes: []));
    await _settle();
    expect(player.volumeControl.value, RemoteVolumeControl.fixed);
    await player.stepVolume(up: true);
    expect(link.sent, hasLength(3));

    link.session(_session(item: 'ep-1'));
    await _settle();
    expect(player.volumeControl.value, RemoteVolumeControl.fixed, reason: 'nothing said about it: as it was');
    link.session(_session(item: 'ep-1', takes: all));
    await _settle();
    expect(player.volumeControl.value, RemoteVolumeControl.adjustable);
  });

  test('a volume key held down: one step on its way at a time, and it stops soon after', () async {
    link.session(_session(item: 'ep-1', takes: [GeneralCommandType.volumeup, GeneralCommandType.volumedown]));
    await player.waitForNowPlayingItem(const Duration(seconds: 1));
    link.sent.clear();
    link.answersIn = const Duration(milliseconds: 10);
    for (var i = 0; i < 20; i++) {
      unawaited(player.stepVolume(up: true));
    }
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(link.sent, List.filled(4, 'VolumeUp'));
    link.sent.clear();

    // The other key: what was still to come is dropped.
    unawaited(player.stepVolume(up: true));
    unawaited(player.stepVolume(up: true));
    unawaited(player.stepVolume(up: false));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(link.sent, ['VolumeUp', 'VolumeDown']);
  });

  test('pause, seek and volume go over as commands; a seek is not undone by a report from before it', () async {
    await load();
    link.session(_session(item: 'ep-1', position: 100));
    await _settle();

    await player.pause();
    await player.seek(const Duration(minutes: 30));
    link.session(_session(item: 'ep-1', position: 101, paused: true));
    await _settle();
    await player.setVolume(35);

    expect(link.sent, ['PlayNow', 'Pause', 'Seek 1800', 'SetVolume']);
    expect(link.arguments.last, {'Volume': '35'});
    await player.setVolume(1);
    expect(link.arguments.last, {'Volume': '1'}, reason: 'the quietest step, not full');
    expect(player.lastState.position, const Duration(minutes: 30));
    expect(player.lastState.playing, isFalse);
  });

  test('a track switch is a command where the app takes it', () async {
    await load();
    link.session(_session(item: 'ep-1', position: 100));
    await _settle();

    expect(await player.setSubtitleTrack(SubStreamModel.no(), _Model()), -1);
    expect(link.sent, ['PlayNow', 'SetSubtitleStreamIndex']);
    expect(link.arguments.single, {'Index': '-1'});
  });

  test('an app that takes no track commands gets the item again, where it is, with the new track', () async {
    player = playerFor(_browser);
    await player.init(VideoPlayerSettingsModel());
    expect(player.volumeControl.value, RemoteVolumeControl.fixed, reason: 'it says it takes no SetVolume');
    await load();
    link.session(_session(item: 'ep-1', position: 600));
    await _settle();

    await player.setVolume(20);
    expect(link.sent, ['PlayNow'], reason: 'no volume sent to an app that takes none');

    await player.setSubtitleTrack(SubStreamModel.no(), _Model());
    expect(link.sent, ['PlayNow', 'PlayNow']);
    expect(link.plays.last['start'], const Duration(seconds: 600));
    expect(link.plays.last['subtitle'], -1);
    expect(link.plays.last['audio'], 2);
  });

  test('the item sent again for a track that never comes back: the controls stop loading at the deadline', () async {
    player = playerFor(_browser)..startDeadline = const Duration(milliseconds: 50);
    await player.init(VideoPlayerSettingsModel());
    await load();
    link.session(_session(item: 'ep-1', position: 600));
    await _settle();
    final states = <bool>[];
    final watching = player.stateStream.listen((state) => states.add(state.error));
    await player.setSubtitleTrack(SubStreamModel.no(), _Model());
    // The app there never reports the item again.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await watching.cancel();
    expect(player.lastState.buffering, isFalse);
    expect(player.lastState.error, isTrue, reason: 'said it never started rather than loading for good');
    expect(states, contains(true));
  });

  test('stopped there before the end: the controls let go of it', () async {
    await load();
    link.session(_session(item: 'ep-1', position: 600));
    link.session(_session());
    await _settle();
    expect(ends, 0, reason: 'not on the first word of it');
    await pastGrace();

    expect(ends, 1);
    await player.dispose();
    expect(link.sent, ['PlayNow'], reason: 'nothing left to stop there');
  });

  test('the app going away ends the control', () async {
    await load();
    link.session(_session(item: 'ep-1', position: 600));
    link.session(null);
    await pastGrace();
    expect(ends, 1);
  });

  test('the stop of the item it left, reported after the start of the next, is not a stop', () async {
    // What a Jellyfin 12 server does with that order: it has the app playing
    // nothing until its next progress report.
    await load();
    link.session(_session(item: 'ep-1', position: 600));
    link.session(_session());
    await _settle();
    link.session(_session(item: 'ep-1', position: 610));
    await pastGrace();
    expect(ends, 0);
    expect(player.lastState.playing, isTrue);
  });

  test('picked while it plays nothing, it playing nothing is no stop either', () async {
    link.session(_session());
    link.session(_session(volume: 30));
    link.session(_session());
    await pastGrace();
    expect(ends, 0);
  });

  test('at the end with nothing queued, the item is done', () async {
    await load();
    link.session(_session(item: 'ep-1', position: 3590));
    link.session(_session());
    await _settle();

    expect(ends, 0);
    expect(player.lastState.completed, isTrue);
  });

  test('a pause pressed here is not undone by the report from before it', () async {
    await load();
    link.session(_session(item: 'ep-1', position: 100));
    await _settle();
    await player.pause();
    link.session(_session(item: 'ep-1', position: 101));
    await _settle();
    expect(player.lastState.playing, isFalse);
    // It says so itself; played there again after that, this app shows it.
    link.session(_session(item: 'ep-1', position: 101, paused: true));
    link.session(_session(item: 'ep-1', position: 102));
    await _settle();
    expect(player.lastState.playing, isTrue);
  });

  test('at the end with more queued there that never starts, the control ends rather than loading on', () async {
    player.nextItemGrace = const Duration(milliseconds: 50);
    await load(next: ['ep-2']);
    link.session(_session(item: 'ep-1', position: 3595));
    await _settle();
    link.session(_session());
    await _settle();
    expect(player.lastState.buffering, isTrue);
    expect(ends, 0);
    await pastGrace();
    expect(ends, 1);
    expect(player.lastState.buffering, isFalse);
  });

  test('at the end with more queued there, it moves on by itself and the app follows', () async {
    final followed = <String>[];
    player.onReceiverChangedItem = (id) async => followed.add(id);
    await load(next: ['ep-2']);
    link.session(_session(item: 'ep-1', position: 3590));
    link.session(_session());
    await _settle();
    expect(ends, 0);
    expect(player.lastState.completed, isFalse);
    expect(player.lastState.buffering, isTrue);

    link.session(_session(item: 'ep-2', position: 3));
    await _settle();
    expect(followed, ['ep-2']);
  });

  group('the queue was changed here since it was sent', () {
    late List<String> followed;
    late int goneOn;

    Future<void> start({required List<String> sent, required List<String> now}) async {
      followed = [];
      goneOn = 0;
      player
        ..onReceiverChangedItem = ((id) async => followed.add(id))
        ..onQueueOutdated = () async {
          goneOn++;
        };
      await load(next: sent);
      link.session(_session(item: 'ep-1', position: 10));
      await _settle();
      player.updateUpcoming([
        for (final id in now) {'Id': id},
      ]);
    }

    test('its old next is not followed: the app plays what comes next now', () async {
      await start(sent: ['ep-2', 'ep-3'], now: ['ep-3']);
      link.session(_session(item: 'ep-2', position: 1));
      await _settle();
      expect((followed.join(','), goneOn), ('', 1));

      // The app sends its own next; the old one is still reported meanwhile.
      player.updateItem(itemStub: {'Id': 'ep-3'});
      link.session(_session(item: 'ep-2', position: 2));
      await _settle();
      expect((followed.join(','), goneOn), ('', 1));
    });

    test('what comes next all the same, and an item picked there, are followed', () async {
      await start(sent: ['ep-2', 'ep-3'], now: ['ep-2']);
      link.session(_session(item: 'ep-2', position: 1));
      await _settle();
      expect((followed.join(','), goneOn), ('ep-2', 0));

      await start(sent: ['ep-2', 'ep-3'], now: ['ep-3']);
      link.session(_session(item: 'ep-9', position: 1));
      await _settle();
      expect((followed.join(','), goneOn), ('ep-9', 0));
    });
  });

  test('the tracks it is on are told, but not the old one just after another was picked here', () {
    fakeAsync((async) {
      final player = playerFor(_pc);
      final told = <(int?, int?)>[];
      player.reportedTracks.onReported = (tracks) {
        told.add((tracks.audio, tracks.subtitle));
        return true;
      };
      void says(int position, {int? audio, int? subtitle}) {
        link.session(_session(item: 'ep-1', position: position, audio: audio, subtitle: subtitle));
        async.elapse(const Duration(seconds: 6));
      }

      player.init(VideoPlayerSettingsModel());
      player.updateItem(itemStub: _stub('ep-1'), audioStreamIndex: 2, subtitleStreamIndex: 5);
      player.loadVideo('', true);
      async.flushMicrotasks();
      says(1, audio: 2, subtitle: 5);
      says(7, audio: 2, subtitle: 5);
      // Changed there.
      says(13, audio: 2, subtitle: -1);
      expect(told, [(2, 5), (2, -1)]);

      player.setSubtitleTrack(SubStreamModel.no().copyWith(index: 6), _NoPlaybackModel());
      link.session(_session(item: 'ep-1', position: 14, audio: 2, subtitle: -1));
      async.elapse(const Duration(seconds: 1));
      says(19, audio: 2, subtitle: -1);
      says(25, audio: 2, subtitle: -1);
      says(31, audio: 2, subtitle: 6);
      expect(told, [(2, 5), (2, -1), (2, 6)]);
      player.leave();
      async.flushMicrotasks();
    });
  });

  test('picked up while it plays something: that is the item, for the controls to adopt', () async {
    link.session(_session(item: 'film', position: 1200));
    expect(await player.waitForNowPlayingItem(const Duration(seconds: 1)), 'film');
  });

  test('picked up while it plays nothing: nothing to adopt, and that is not an end', () async {
    link.session(_session());
    expect(await player.waitForNowPlayingItem(const Duration(seconds: 1)), isNull);
    expect(ends, 0);
  });

  test('stopping casting stops it there; leaving lets it play on', () async {
    await load();
    link.session(_session(item: 'ep-1', position: 600));
    await _settle();
    await player.dispose();
    expect(link.sent.last, 'Stop');
    expect(link.closed, isTrue);

    player = playerFor(_pc);
    await player.init(VideoPlayerSettingsModel());
    await load();
    link.session(_session(item: 'ep-1', position: 600));
    await _settle();
    await player.leave();
    expect(link.sent, ['PlayNow']);
    expect(link.closed, isTrue);
  });

  test(
    'after the app there picked its own tracks for an item it moved on to, it is given the ones shown here',
    () async {
      player.onReceiverChangedItem = (id) async {
        player.updateItem(itemStub: _stub(id), audioStreamIndex: 3, subtitleStreamIndex: -1);
        player.checkReceiverTracks();
      };
      await load(next: ['ep-2']);
      link.session(_session(item: 'ep-1', position: 3590));
      link.session(_session());
      link.session(_session(item: 'ep-2', position: 1, audio: 1, subtitle: 4));
      await _settle();
      link.session(_session(item: 'ep-2', position: 2, audio: 1, subtitle: 4));
      await _settle();

      expect(link.sent, ['PlayNow', 'SetAudioStreamIndex', 'SetSubtitleStreamIndex']);
      expect(link.arguments, [
        {'Index': '3'},
        {'Index': '-1'},
      ]);
    },
  );
}

/// The playback model the wrapper hands along; this player reads nothing of it.
class _Model extends Fake implements PlaybackModel {}
