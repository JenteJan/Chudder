/// Whether surround sound may go to the receiver as it is, given the volume.
///
/// A passed through track (AC3, DTS, Atmos) is a bitstream: no player can
/// turn it down, and mpv's volume then moves a number and nothing else. So a
/// volume the person changes is made to count by decoding the sound here, and
/// back at 100 it is passed through again.
///
/// Only a *change* does that. A level kept from another day is put back at
/// the first film, and taking the surround sound away for it, without anyone
/// touching the volume, would go unnoticed and unexplained.
class PassthroughVolume {
  /// For the whole run of the app, whichever player plays: turned down, the
  /// next film may not start at full.
  static bool _lowered = false;

  double? _level;

  /// Whether the sound has to be decoded for the volume to be heard.
  bool get decodes => _lowered;

  /// The volume is [level] now (100 is the sound as it is). The first level a
  /// player is given is the one kept, not a change. True when [decodes]
  /// changed.
  bool set(double level) {
    final was = _lowered;
    if (level == 100) {
      _lowered = false;
    } else if (_level != null && _level != level) {
      _lowered = true;
    }
    _level = level;
    return was != _lowered;
  }

  /// For tests: as the app starts.
  static void reset() => _lowered = false;
}
