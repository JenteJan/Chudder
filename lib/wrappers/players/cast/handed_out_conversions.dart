import 'dart:async';

/// A conversion as the server knows it.
typedef Conversion = ({String deviceId, String session});

/// The conversion at [url]; null for a file as it is, and for one without a
/// session: the server takes a stop without that as one for every conversion
/// of this device, local playback included.
Conversion? conversionAt(String url) {
  final query = {
    for (final MapEntry(:key, :value) in (Uri.tryParse(url)?.queryParameters ?? const {}).entries)
      key.toLowerCase(): value,
  };
  final deviceId = query['deviceid']?.trim() ?? '';
  final session = query['playsessionid']?.trim() ?? '';
  return deviceId.isEmpty || session.isEmpty ? null : (deviceId: deviceId, session: session);
}

/// Has the server throw conversions away.
///
/// It does so itself for one that still runs when nobody reads it any more.
/// One that was finished by then, a minute or two for a whole film whose
/// picture is copied, stays on its disk until the next daily clean-up.
class SpentConversions {
  /// [stop] is whether the server did.
  SpentConversions(this._stop);

  final Future<bool> Function(Conversion conversion) _stop;

  /// Not thrown away because the server was out of reach. They go out once
  /// more, with whatever comes next.
  final _owed = <Conversion>{};

  /// What televisions out of reach may still be playing, by device.
  final _leftOn = <String, Set<Conversion>>{};

  Future<bool> _try(Conversion conversion) async {
    try {
      return await _stop(conversion);
    } catch (_) {
      return false;
    }
  }

  /// Once more in a while, for those the device was only just told to fetch: a
  /// request that gets there after the first time has the server make it anew.
  void onceMoreLater(Set<Conversion> spent) {
    if (spent.isNotEmpty) Timer(const Duration(seconds: 15), () => unawaited(giveUp(spent)));
  }

  Future<void> giveUp(Iterable<Conversion> spent) async {
    final again = _owed.toList();
    _owed.clear();
    await Future.wait<void>([
      for (final conversion in again) _try(conversion),
      for (final conversion in spent)
        _try(conversion).then((done) {
          if (!done) _owed.add(conversion);
        }),
    ]);
  }
}

/// The conversions one cast handed to [device], until they are not needed.
class HandedOutConversions {
  HandedOutConversions(this._spent, {required this.device});

  final SpentConversions _spent;
  final String device;

  /// The one that plays, and those handed out after it.
  final _out = <Conversion>{};
  bool _closed = false;
  bool _told = false;

  /// The one that played, so that the device has long asked for it.
  Conversion? _begun;

  /// Thrown away before it was seen to play. The device can still have been on
  /// its way to ask for it, until something else plays there.
  final _early = <Conversion>{};

  /// The stream at [url] is about to be handed over.
  void made(String url) {
    _told = false;
    final conversion = conversionAt(url);
    if (conversion == null) return;
    if (_closed) return unused(url);
    _out
      ..remove(conversion)
      ..add(conversion);
  }

  /// The stream at [url] was overtaken before it could be handed over.
  void unused(String url) {
    final conversion = conversionAt(url);
    if (conversion != null && !_out.contains(conversion)) unawaited(_spent.giveUp([conversion]));
  }

  /// The device really plays the stream at [url], so nothing before it. Not
  /// when it is only asked to: the end of the old stream looks like a fault to
  /// a device that still has it.
  void plays(String url) {
    if (_told) return;
    _told = true;
    final now = conversionAt(url);
    final spent = {..._out, ..._early, ...?_spent._leftOn.remove(device)}..remove(now);
    _out.removeAll(spent);
    _early.clear();
    _begun = now;
    // Played once more after it was stopped, the server makes it again.
    if (now != null) _out.add(now);
    unawaited(_spent.giveUp(spent));
  }

  /// The device has nothing of ours on any more. [mayPlayOn] when that is not
  /// certain: then it is left until something else plays there. No more follow
  /// after [close].
  Future<void> over({bool mayPlayOn = false, bool close = false}) async {
    _closed |= close;
    _told = false;
    final out = {..._out};
    _out.clear();
    if (!mayPlayOn) _early.addAll({...out}..remove(_begun));
    if (close) {
      _spent.onceMoreLater({..._early});
      _early.clear();
    }
    if (mayPlayOn) (_spent._leftOn[device] ??= {}).addAll(out);
    // Never held up by a server that is away.
    await _spent.giveUp(mayPlayOn ? const [] : out).timeout(const Duration(seconds: 2), onTimeout: () {});
  }
}
