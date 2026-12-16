import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:logging/logging.dart';

/// What a media key or a media-session command asks of the player.
///
/// One list for every way in - the keys a remote, a keyboard or a television
/// over HDMI-CEC send the app, and the commands the system media session
/// passes on - so each means the same whichever way it came.
enum MediaCommand {
  play('play'),
  pause('pause'),
  playPause('play/pause'),
  stop('stop'),
  next('next'),
  previous('previous'),
  fastForward('fast forward'),
  rewind('rewind');

  const MediaCommand(this.label);

  final String label;

  /// Whether a key held down keeps doing it. Only the skips: a play or a
  /// pause repeated would undo itself, and a television that never says the
  /// key came up repeats it for as long as it forgets.
  bool get repeats => this == fastForward || this == rewind;

  /// The command a key stands for, or null for any other key.
  static MediaCommand? forKey(LogicalKeyboardKey key) => _keys[key];

  static final Map<LogicalKeyboardKey, MediaCommand> _keys = {
    LogicalKeyboardKey.mediaPlay: play,
    LogicalKeyboardKey.mediaPause: pause,
    LogicalKeyboardKey.mediaPlayPause: playPause,
    LogicalKeyboardKey.headsetHook: playPause,
    LogicalKeyboardKey.mediaStop: stop,
    LogicalKeyboardKey.mediaTrackNext: next,
    LogicalKeyboardKey.mediaTrackPrevious: previous,
    LogicalKeyboardKey.mediaFastForward: fastForward,
    LogicalKeyboardKey.mediaRewind: rewind,
  };
}

/// Which way a [MediaCommand] reached the player, for the log.
enum MediaCommandSource {
  keyEvent('key event'),
  mediaSession('media session'),
  windowsMediaControls('Windows media controls'),

  /// Another Jellyfin app, through the server (remote control).
  remoteControl('remote control');

  const MediaCommandSource(this.label);

  final String label;
}

/// Writes down a media key or command and what it turned into, one line in
/// the diagnostics log each, so a key nobody remembers pressing - a
/// television's own, over HDMI-CEC - can be told apart afterwards.
void logMediaCommand(MediaCommand command, MediaCommandSource source, String outcome) =>
    Logger('Playback').info('Media key: ${command.label} (source: ${source.label}) → $outcome');

/// Takes the media keys while a player is on screen, before anything else
/// sees them, and hands each press to [onCommand] once.
///
/// Only on Android, where such a key reaches the app first and only goes on
/// to the media session when the app leaves it: taken here it goes nowhere
/// else, so it is acted on once. On Windows the same keys arrive through the
/// system media controls as well, which already act on them.
///
/// With two players' controls up at once - one route flying in over another -
/// only the one attached last acts, so a press is never carried out twice.
class PlayerMediaKeys {
  PlayerMediaKeys(this.onCommand);

  final void Function(MediaCommand command) onCommand;

  /// Keys taken on the way down, whose release is taken too.
  final Set<PhysicalKeyboardKey> _taken = {};

  /// Every one attached, the newest last.
  static final List<PlayerMediaKeys> _attached = [];

  static bool get _reachTheApp => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  void attach() {
    if (_attached.contains(this) || !_reachTheApp) return;
    _attached.add(this);
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  void detach() {
    if (!_attached.remove(this)) return;
    HardwareKeyboard.instance.removeHandler(_onKey);
    _taken.clear();
  }

  bool _onKey(KeyEvent event) {
    if (event is KeyUpEvent) return _taken.remove(event.physicalKey);
    if (!identical(_attached.last, this)) return false;
    final command = MediaCommand.forKey(event.logicalKey);
    if (command == null) return false;
    _taken.add(event.physicalKey);
    if (event is KeyRepeatEvent && !command.repeats) return true;
    // Off the key dispatch: what the command starts may wait on the player.
    Future(() => onCommand(command));
    return true;
  }
}
