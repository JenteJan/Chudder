import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/incognito_mode_provider.dart';
import 'package:chudder/providers/remote_control/remote_commands.dart';
import 'package:chudder/providers/remote_control/remote_control_dispatcher.dart';
import 'package:chudder/providers/router_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/track_selection.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket_provider.dart';
import 'package:chudder/screens/login/lock_screen.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/services/app_foreground.dart';
import 'package:chudder/util/item_base_model/starting_play.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/media_keys.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/wrappers/players/remote_device.dart';
import 'package:chudder/wrappers/players/volume_keys.dart';

final _log = Logger('RemoteControl');

/// Starts or queues the items of a remote play. Set by the app's root, which
/// has the navigator and the widget ref that starting a playback takes.
typedef RemotePlayRunner = Future<void> Function(RemotePlay play, {required bool queue, StartingPlay? start});

/// Whether other Jellyfin apps of the account may play on and control this
/// one: not incognito, and "Let other apps control this device" on. The one
/// answer the capabilities posted and the commands taken both follow.
final remoteControllableProvider = Provider<bool>(
  (ref) =>
      !ref.watch(incognitoProvider) &&
      ref.watch(videoPlayerSettingsProvider.select((value) => value.allowRemoteControl)),
);

/// What another app may do to the volume here. As the controls on this screen
/// have it, but for surround sound that goes to the TV as it is: on Android
/// the system can still ask the TV for a step up or down (see
/// [VolumeKeys.step]).
final remoteVolumeTakenProvider = Provider<RemoteVolumeControl>((ref) {
  final control = ref.watch(volumeControlProvider);
  final casting = ref.watch(videoPlayerProvider).isCasting;
  return switch (control) {
    RemoteVolumeControl.unknown => RemoteVolumeControl.adjustable,
    RemoteVolumeControl.fixed when !casting && VolumeKeys.canStep => RemoteVolumeControl.steps,
    _ => control,
  };
});

/// This app as a client other Jellyfin apps of the account can play on and
/// control: it tells the server so whenever its socket connects (and again
/// when [remoteControllableProvider] or [remoteVolumeTakenProvider] changes), and carries out the `Play`,
/// `Playstate` and `GeneralCommand` messages the server passes on.
final remoteControlProvider = Provider<RemoteControlReceiver>((ref) {
  final receiver = RemoteControlReceiver(ref);
  ref.onDispose(receiver.dispose);
  return receiver;
});

class RemoteControlReceiver implements RemoteControlActions {
  RemoteControlReceiver(this.ref) {
    dispatcher = RemoteControlDispatcher(this);
    final socket = ref.read(jellyfinWebSocketControllerProvider.notifier);
    _messages = socket.messages.listen(_onMessage);
    _states = socket.connectionState.listen((state) {
      if (state == WebSocketConnectionState.connected) unawaited(postCapabilities());
    });
    if (socket.currentState == WebSocketConnectionState.connected) unawaited(postCapabilities());
    ref.listen(remoteControllableProvider, (previous, next) {
      if (previous != next) unawaited(postCapabilities());
    });
    ref.listen(remoteVolumeTakenProvider, (previous, next) {
      if (previous != next) unawaited(postCapabilities());
    });
    ref.listen(lockScreenActiveProvider, (previous, next) {
      if (previous == true && !next) unawaited(dispatcher.unlocked());
    });
  }

  final Ref ref;
  late final RemoteControlDispatcher dispatcher;
  StreamSubscription<Map<String, dynamic>>? _messages;
  StreamSubscription<WebSocketConnectionState>? _states;

  RemotePlayRunner? _runner;

  /// Set by the app's root once it is up (see [RemotePlayRunner]).
  void attachRunner(RemotePlayRunner runner) => _runner = runner;

  /// The post in flight, and whether another was asked for meanwhile.
  Future<void>? _posting;
  bool _postAgain = false;

  /// Tells the server what this app takes: controllable, or - incognito, or
  /// the setting off - nothing, so other apps do not offer it.
  ///
  /// One post at a time: asked again while one is on its way, one more
  /// follows it with the setting as it is then, so an earlier answer can
  /// never land after a later one and leave the server with the old value.
  Future<void> postCapabilities() {
    final posting = _posting;
    if (posting != null) {
      _postAgain = true;
      return posting;
    }
    return _posting = () async {
      try {
        do {
          _postAgain = false;
          await _postCapabilitiesOnce();
        } while (_postAgain);
      } finally {
        _posting = null;
      }
    }();
  }

  Future<void> _postCapabilitiesOnce() async {
    final controllable = ref.read(remoteControllableProvider);
    final volume = ref.read(remoteVolumeTakenProvider);
    try {
      final response = await ref
          .read(jellyApiProvider)
          .api
          .sessionsCapabilitiesFullPost(body: chudderCapabilities(controllable: controllable, volume: volume));
      _log.info(
        'Capabilities posted (${controllable ? 'controllable, volume ${volume.name}' : 'not controllable'}): '
        '${response.statusCode}',
      );
    } catch (error) {
      _log.info('Could not post capabilities: $error');
    }
  }

  void _onMessage(Map<String, dynamic> message) {
    final command = parseRemoteCommand(message);
    if (command == null) return;
    _log.info('Remote ${message['MessageType']}: ${_describe(command)}');
    unawaited(
      dispatcher.handle(command).catchError((Object error, StackTrace stack) {
        _log.warning('Remote command failed', error, stack);
      }),
    );
  }

  String _describe(RemoteCommand command) => switch (command) {
    RemotePlay play => '${play.mode.name} ${play.itemIds.length} item(s) at ${play.startPosition?.inSeconds}s',
    RemotePlaystateCommand state =>
      '${state.command.name}${state.seekTo != null ? ' ${state.seekTo!.inSeconds}s' : ''}',
    RemoteGeneralCommand general => '${general.name.value}',
  };

  @override
  bool get controllable => ref.read(remoteControllableProvider);

  @override
  bool get locked => ref.read(lockScreenActiveProvider);

  @override
  bool get inSyncPlayGroup => ref.read(isSyncPlayActiveProvider);

  @override
  bool get hasPlayback => ref.read(playBackModel) != null;

  @override
  Future<bool> confirmInGroup(RemotePlay play) async {
    final context = getNavigatorKey(ref)?.currentContext;
    if (context == null || !context.mounted) return false;
    final startId = play.startId;
    final title = startId == null ? '' : (await ref.read(jellyApiProvider).itemOrNull(startId))?.name ?? '';
    if (!context.mounted) return false;
    final l10n = context.localized;
    final queues = play.queues && hasPlayback;
    return showLookConfirm(
      context,
      title: queues ? l10n.remoteQueueInGroupTitle(title) : l10n.remotePlayInGroupTitle(title),
      message: queues ? l10n.remoteQueueInGroupBody : l10n.remotePlayInGroupBody,
      confirmLabel: queues ? l10n.remoteQueueInGroupConfirm : l10n.remotePlayInGroupConfirm,
    );
  }

  @override
  Future<void> leaveGroup() => ref.read(syncPlayProvider.notifier).leaveGroup();

  @override
  Future<void> playNow(RemotePlay play) async {
    final run = _runner;
    if (run == null) return _log.warning('No player to start a remote play with yet');
    final start = _starting = StartingPlay();
    // Only a television: a phone in someone's hand is not taken over.
    if (DeviceCan.comeToFront) await AppForeground.bring();
    if (start.calledOff) return;
    await run(play, queue: false, start: start);
  }

  StartingPlay? _starting;

  @override
  void callOffStart() {
    _starting?.callOff();
    _starting = null;
  }

  @override
  Future<void> queue(RemotePlay play) async {
    final run = _runner;
    if (run == null) return _log.warning('No player to queue a remote play with yet');
    await run(play, queue: true);
  }

  @override
  Future<void> playstate(RemotePlaystateCommand command) async {
    final notifier = ref.read(videoPlayerProvider.notifier);
    Future<void> media(MediaCommand media) => notifier.mediaCommand(media, MediaCommandSource.remoteControl);
    switch (command.command) {
      case RemotePlaystate.pause:
        await media(MediaCommand.pause);
      case RemotePlaystate.unpause:
        await media(MediaCommand.play);
      case RemotePlaystate.playPause:
        // The other app's own pause button. As a media key it skipped an intro,
        // or started the next episode, when that was on the screen here.
        final playing =
            ref.read(videoPlayerProvider).lastState?.playing ?? ref.read(mediaPlaybackProvider).playing;
        await media(playing ? MediaCommand.pause : MediaCommand.play);
      case RemotePlaystate.stop:
        await media(MediaCommand.stop);
      case RemotePlaystate.next:
        await media(MediaCommand.next);
      case RemotePlaystate.previous:
        await media(MediaCommand.previous);
      case RemotePlaystate.fastForward:
        await media(MediaCommand.fastForward);
      case RemotePlaystate.rewind:
        await media(MediaCommand.rewind);
      case RemotePlaystate.seek:
        final to = command.seekTo;
        if (to != null) await ref.read(videoPlayerProvider).seek(to);
    }
  }

  @override
  Future<void> general(RemoteGeneralCommand command) async {
    final volume = ref.read(videoPlayerSettingsProvider.notifier);
    final current = ref.read(videoPlayerSettingsProvider).internalVolume;
    switch (command.name) {
      case GeneralCommandType.setvolume:
        final level = command.intArgument('Volume');
        if (level != null) volume.setVolume(level.toDouble());
        _reportVolume();
      case GeneralCommandType.volumeup:
        _stepVolume(5);
      case GeneralCommandType.volumedown:
        _stepVolume(-5);
      case GeneralCommandType.mute:
        if (current > 0) volume.toggleMute();
        _reportVolume();
      case GeneralCommandType.unmute:
        if (current <= 0) volume.toggleMute();
        _reportVolume();
      case GeneralCommandType.togglemute:
        volume.toggleMute();
        _reportVolume();
      case GeneralCommandType.setaudiostreamindex:
        final index = command.intArgument('Index');
        final audio = index == null ? null : audioTrackWithIndex(ref.read, index);
        if (audio != null) await selectAudioTrack(ref.read, audio);
      case GeneralCommandType.setsubtitlestreamindex:
        final index = command.intArgument('Index');
        final subtitle = index == null ? null : subtitleTrackWithIndex(ref.read, index);
        if (subtitle != null) await selectSubtitleTrack(ref.read, subtitle);
      case GeneralCommandType.displaymessage:
        final header = command.arguments['Header'] ?? '';
        final text = command.arguments['Text'] ?? '';
        final message = [header, text].where((part) => part.isNotEmpty).join(': ');
        if (message.isEmpty) return;
        final timeout = command.intArgument('TimeoutMs');
        FladderSnack.show(
          message,
          duration: timeout != null && timeout > 0 ? Duration(milliseconds: timeout) : null,
          showCloseButton: timeout == null,
        );
      default:
        _log.fine('Remote ${command.name.value} is not one this app takes');
    }
  }

  /// The volume [by] up or down, here or - with surround sound that goes out
  /// as it is - on the TV.
  void _stepVolume(int by) {
    final onTheTv =
        ref.read(remoteVolumeTakenProvider) == RemoteVolumeControl.steps && !ref.read(videoPlayerProvider).isCasting;
    if (onTheTv) return VolumeKeys.step(up: by > 0);
    ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(by);
    _reportVolume();
  }

  Timer? _volumeReport;

  /// Reports the volume another app set once it holds still: a slider sends a
  /// run of them.
  void _reportVolume() {
    _volumeReport?.cancel();
    _volumeReport = Timer(const Duration(milliseconds: 300), () => ref.read(videoPlayerProvider.notifier).reportNow());
  }

  void dispose() {
    _volumeReport?.cancel();
    _messages?.cancel();
    _states?.cancel();
  }
}
