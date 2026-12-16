import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';

/// Another Jellyfin app signed in to the account that takes remote control:
/// a computer, phone, browser, television or another Chudder. Picked in the
/// cast menu, it is sent the item and driven through the server.
class JellyfinSessionTarget {
  /// The server's session id, which commands are addressed to. It changes when
  /// the app signs in again; [deviceId] does not.
  final String sessionId;
  final String deviceId;
  final String deviceName;

  /// The app, as it calls itself ("Chudder", "Jellyfin Web", "Jellyfin Media Player").
  final String client;

  /// The general commands the app said it takes (`SetVolume`,
  /// `SetAudioStreamIndex`, ...). Play and the play-state commands (pause,
  /// seek, stop) every controllable app takes.
  final Set<String> supportedCommands;

  /// What the app plays: `Video`, `Audio`, ...
  final Set<String> playableMediaTypes;

  /// The title it plays right now, if any.
  final String? nowPlaying;

  const JellyfinSessionTarget({
    required this.sessionId,
    required this.deviceId,
    required this.deviceName,
    required this.client,
    this.supportedCommands = const {},
    this.playableMediaTypes = const {},
    this.nowPlaying,
  });

  factory JellyfinSessionTarget.fromSession(SessionInfoDto session) => JellyfinSessionTarget(
    sessionId: session.id ?? '',
    deviceId: session.deviceId ?? '',
    deviceName: (session.deviceName?.isNotEmpty ?? false) ? session.deviceName! : (session.$Client ?? ''),
    client: session.$Client ?? '',
    supportedCommands: {
      for (final command in session.supportedCommands ?? const <GeneralCommandType>[])
        if (command.value != null) command.value!,
    },
    playableMediaTypes: {
      for (final type in session.playableMediaTypes ?? const <MediaType>[])
        if (type.value != null) type.value!,
    },
    nowPlaying: session.nowPlayingItem?.name,
  );

  bool supports(GeneralCommandType command) => supportedCommands.contains(command.value);
}

/// The sessions of [sessions] this app can hand playback to: other apps of the
/// account that take remote control and play [audio] or video - not this app
/// itself ([ownDeviceId]), and not a Chromecast's receiver, which the cast
/// menu lists as the Chromecast it runs on.
List<JellyfinSessionTarget> controllableSessionTargets(
  List<SessionInfoDto> sessions, {
  required String? ownDeviceId,
  required bool audio,
}) {
  final wanted = audio ? MediaType.audio : MediaType.video;
  final seen = <String>{};
  return [
    for (final session in sessions)
      if (session.supportsRemoteControl == true &&
          (session.id?.isNotEmpty ?? false) &&
          (session.deviceId?.isNotEmpty ?? false) &&
          session.deviceId != ownDeviceId &&
          session.$Client != 'Chromecast' &&
          (session.playableMediaTypes ?? const []).contains(wanted) &&
          seen.add(session.deviceId!))
        JellyfinSessionTarget.fromSession(session),
  ];
}
