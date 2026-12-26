import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chudder/wrappers/players/remote_device.dart';

/// Whether surround sound may go to the receiver as it is, given the volume,
/// and whether the volume then means anything.
///
/// A passed through track (AC3, DTS, Atmos) is a bitstream: no player can
/// turn it down, and mpv's volume then moves a number and nothing else. So a
/// volume the person changes is made to count by decoding the sound here, and
/// back at 100 it is passed through again.
///
/// Only a *change* does that. A level kept from another day is put back at
/// the first film, and taking the surround sound away for it, without anyone
/// touching the volume, would go unnoticed and unexplained.
///
/// With [keepsOriginal] (SurroundVolume.device) it is never decoded for the
/// volume: for as long as such a track is what sounds, [control] says that
/// the volume can't be set here.
class PassthroughVolume {
  PassthroughVolume({this.keepsOriginal = _never});

  static bool _never() => false;

  /// Whether the original is kept whatever the volume, as set now.
  final bool Function() keepsOriginal;

  /// For the whole run of the app, whichever player plays: turned down, the
  /// next film may not start at full.
  static bool _lowered = false;

  double? _level;

  /// Whether the sound has to be decoded for the volume to be heard.
  bool get decodes => _lowered && !keepsOriginal();

  /// The volume is [level] now (100 is the sound as it is). The first level a
  /// player is given is the one kept, not a change. True when [decodes]
  /// changed.
  bool set(double level) {
    final was = decodes;
    if (level == 100) {
      _lowered = false;
    } else if (_level != null && _level != level) {
      _lowered = true;
    }
    _level = level;
    return was != decodes;
  }

  final _control = ValueNotifier(RemoteVolumeControl.adjustable);

  /// Whether the player's volume does anything to what sounds now: fixed
  /// while the original goes out and is to stay that.
  ValueListenable<RemoteVolumeControl> get control => _control;

  /// Whether the output carries a passed through track.
  bool _passedThrough = false;
  Timer? _closed;

  /// How long an output may be closed - between two episodes, over a switch of
  /// tracks - before its sound counts as gone. The volume controls would
  /// otherwise come and go with it, here and on a phone in control.
  static const closedGrace = Duration(seconds: 3);

  /// The audio output was opened for [format], as mpv names it (`spdif-eac3`,
  /// `s16`...), or closed (empty). What it really carries: a track that was
  /// offered as it is may still have been decoded.
  void output(String format) {
    _closed?.cancel();
    if (format.isEmpty) {
      if (_passedThrough) _closed = Timer(closedGrace, () => _hear(false));
      return;
    }
    _hear(format.startsWith('spdif'));
  }

  void _hear(bool passedThrough) {
    _passedThrough = passedThrough;
    refresh();
  }

  /// [keepsOriginal] may answer differently now.
  void refresh() => _control.value = _passedThrough && keepsOriginal()
      ? RemoteVolumeControl.fixed
      : RemoteVolumeControl.adjustable;

  /// The player is gone, and its output with it.
  void silence() {
    _closed?.cancel();
    _hear(false);
  }

  /// For tests: as the app starts.
  static void reset() => _lowered = false;
}
