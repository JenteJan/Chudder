import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

/// What another Jellyfin app asked this one to do, from the server's `Play`,
/// `Playstate` and `GeneralCommand` socket messages.
sealed class RemoteCommand {
  const RemoteCommand();
}

/// How a [RemotePlay] wants its items played.
enum RemotePlayMode {
  /// Play them now, in place of whatever plays.
  now,

  /// Queue them straight after what plays.
  next,

  /// Queue them at the end.
  last,

  /// Play them now, in a random order.
  shuffle,
}

/// Play [itemIds] - from [startIndex], the first at [startPosition] - with
/// the version and tracks given where they are.
class RemotePlay extends RemoteCommand {
  final RemotePlayMode mode;
  final List<String> itemIds;
  final int startIndex;

  /// Where the first item starts; null to leave it to this app.
  final Duration? startPosition;
  final String? mediaSourceId;
  final int? audioStreamIndex;
  final int? subtitleStreamIndex;

  const RemotePlay({
    required this.mode,
    required this.itemIds,
    this.startIndex = 0,
    this.startPosition,
    this.mediaSourceId,
    this.audioStreamIndex,
    this.subtitleStreamIndex,
  });

  /// The items in the order they are to play: from [startIndex] on.
  List<String> get orderedIds => startIndex > 0 && startIndex < itemIds.length ? itemIds.sublist(startIndex) : itemIds;

  /// The item it starts at.
  String? get startId => orderedIds.firstOrNull;

  bool get queues => mode == RemotePlayMode.next || mode == RemotePlayMode.last;
}

enum RemotePlaystate { pause, unpause, playPause, stop, seek, next, previous, fastForward, rewind }

class RemotePlaystateCommand extends RemoteCommand {
  final RemotePlaystate command;

  /// Where a [RemotePlaystate.seek] goes.
  final Duration? seekTo;

  const RemotePlaystateCommand(this.command, {this.seekTo});
}

/// A general command, by the server's name for it, with its arguments.
class RemoteGeneralCommand extends RemoteCommand {
  final GeneralCommandType name;
  final Map<String, String> arguments;

  const RemoteGeneralCommand(this.name, [this.arguments = const {}]);

  int? intArgument(String key) => int.tryParse(arguments[key] ?? '');
}

/// The volume commands this app carries out, given what can be done to the
/// volume now.
List<GeneralCommandType> remoteVolumeCommands(RemoteVolumeControl volume) => switch (volume) {
  RemoteVolumeControl.unknown || RemoteVolumeControl.adjustable => const [
    GeneralCommandType.setvolume,
    GeneralCommandType.volumeup,
    GeneralCommandType.volumedown,
    GeneralCommandType.mute,
    GeneralCommandType.unmute,
    GeneralCommandType.togglemute,
  ],
  RemoteVolumeControl.steps => const [GeneralCommandType.volumeup, GeneralCommandType.volumedown],
  RemoteVolumeControl.fixed => const [],
};

/// The other general commands this app carries out, and says it does.
const supportedRemoteCommands = <GeneralCommandType>[
  GeneralCommandType.displaymessage,
  GeneralCommandType.setaudiostreamindex,
  GeneralCommandType.setsubtitlestreamindex,
  GeneralCommandType.play,
  GeneralCommandType.playstate,
  GeneralCommandType.playnext,
];

/// What this app tells the server it is, as a client: with [controllable],
/// one that plays video and audio and takes [supportedRemoteCommands] and what
/// [volume] allows, so other apps of the account list it to play on and send
/// it commands; without (incognito, or the setting off), one that takes none,
/// so it is not offered to them.
ClientCapabilitiesDto chudderCapabilities({
  required bool controllable,
  RemoteVolumeControl volume = RemoteVolumeControl.adjustable,
}) => ClientCapabilitiesDto(
  playableMediaTypes: controllable ? const [MediaType.video, MediaType.audio] : const [],
  supportedCommands: controllable ? [...supportedRemoteCommands, ...remoteVolumeCommands(volume)] : const [],
  supportsMediaControl: controllable,
  supportsPersistentIdentifier: true,
);

Duration? _ticks(Object? value) => switch (value) {
  final num ticks => Duration(microseconds: ticks ~/ 10),
  final String ticks when int.tryParse(ticks) != null => Duration(microseconds: int.parse(ticks) ~/ 10),
  _ => null,
};

int? _int(Object? value) => switch (value) {
  final int number => number,
  final num number => number.toInt(),
  final String text => int.tryParse(text),
  _ => null,
};

/// The command in a socket [message], or null when it is none this app takes.
RemoteCommand? parseRemoteCommand(Map<String, dynamic> message) {
  final data = message['Data'];
  if (data is! Map) return null;
  switch (message['MessageType']) {
    case 'Play':
      final ids = data['ItemIds'];
      if (ids is! List || ids.isEmpty) return null;
      final mode = switch (data['PlayCommand']) {
        'PlayNext' => RemotePlayMode.next,
        'PlayLast' => RemotePlayMode.last,
        'PlayShuffle' => RemotePlayMode.shuffle,
        // PlayNow, and PlayInstantMix, which this app plays as it is given.
        _ => RemotePlayMode.now,
      };
      return RemotePlay(
        mode: mode,
        itemIds: [for (final id in ids) '$id'],
        startIndex: _int(data['StartIndex']) ?? 0,
        // Zero is "from the beginning"; none at all leaves it to this app
        // (a resume point, a queue remembered).
        startPosition: _ticks(data['StartPositionTicks']),
        mediaSourceId: data['MediaSourceId'] as String?,
        audioStreamIndex: _int(data['AudioStreamIndex']),
        subtitleStreamIndex: _int(data['SubtitleStreamIndex']),
      );
    case 'Playstate':
      final command = switch (data['Command']) {
        'Pause' => RemotePlaystate.pause,
        'Unpause' => RemotePlaystate.unpause,
        'PlayPause' => RemotePlaystate.playPause,
        'Stop' => RemotePlaystate.stop,
        'Seek' => RemotePlaystate.seek,
        'NextTrack' => RemotePlaystate.next,
        'PreviousTrack' => RemotePlaystate.previous,
        'FastForward' => RemotePlaystate.fastForward,
        'Rewind' => RemotePlaystate.rewind,
        _ => null,
      };
      if (command == null) return null;
      final seekTo = _ticks(data['SeekPositionTicks']);
      if (command == RemotePlaystate.seek && seekTo == null) return null;
      return RemotePlaystateCommand(command, seekTo: seekTo);
    case 'GeneralCommand':
      final name = GeneralCommandType.values
          .where((type) => type.value != null && type.value == data['Name'])
          .firstOrNull;
      if (name == null) return null;
      final arguments = data['Arguments'];
      return RemoteGeneralCommand(name, {
        if (arguments is Map)
          for (final entry in arguments.entries)
            if (entry.value != null) '${entry.key}': '${entry.value}',
      });
  }
  return null;
}
