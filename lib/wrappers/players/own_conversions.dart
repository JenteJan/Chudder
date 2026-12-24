import 'dart:async';

import 'package:chudder/wrappers/players/cast/handed_out_conversions.dart';

/// The conversions the server made for the player on this device, until they
/// are not needed.
///
/// The server throws one away on a stop report, but none is sent in a SyncPlay
/// group, in incognito or for a film left on a television, and one can get
/// lost. A finished conversion then stays on its disk until the daily
/// clean-up.
class OwnConversions {
  OwnConversions(this._spent);

  final SpentConversions _spent;
  final _made = <Conversion>{};

  /// The stream at [url] is about to be read by the player here. Returns those
  /// it takes the place of, for [giveUp] once it is open.
  Set<Conversion> made(String url) {
    final conversion = conversionAt(url);
    final before = held..remove(conversion);
    if (conversion != null) _made.add(conversion);
    return before;
  }

  /// Those made until now. For [giveUp] once the player here is silent: what
  /// it still reads, the server makes again.
  Set<Conversion> get held => {..._made};

  void giveUp(Set<Conversion> spent) {
    _made.removeAll(spent);
    if (spent.isNotEmpty) unawaited(_spent.giveUp(spent));
  }
}
