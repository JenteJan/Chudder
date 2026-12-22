import 'package:flutter/foundation.dart';

/// How much of a film an AirPlay device takes unchanged, the least first.
enum AirPlayReceiverKind {
  /// H.264 and stereo sound, nothing else: a Roku shows HEVC without a
  /// picture or without sound and says nothing of it. Also anything that
  /// does not say what it is.
  basic,

  /// A television with AirPlay built in. Its picture is kept, HDR too; Dolby
  /// sound it refuses. What it does not play it says so.
  television,

  /// An Apple TV or a Mac.
  apple,
}

/// A device on the network that shows pictures over AirPlay, as it announces
/// itself (`_airplay._tcp`).
@immutable
class AirPlayReceiver {
  const AirPlayReceiver({this.manufacturer = '', this.integrator = '', this.model = ''});

  /// Null for a speaker.
  static AirPlayReceiver? fromTxt(Map<String, String> txt) => _showsPictures(txt['features'])
      ? AirPlayReceiver(
          manufacturer: txt['manufacturer'] ?? '',
          integrator: txt['integrator'] ?? '',
          model: txt['model'] ?? '',
        )
      : null;

  final String manufacturer;

  /// Who made the system in it, where that is another: a Hisense television
  /// may well be a Roku.
  final String integrator;
  final String model;

  AirPlayReceiverKind get kind {
    final maker = '$manufacturer $integrator'.toLowerCase().trim();
    if (maker.contains('roku')) return AirPlayReceiverKind.basic;
    if (maker.isNotEmpty && !maker.contains('apple')) return AirPlayReceiverKind.television;
    // The first Apple TV with HEVC is the 5. Programs that imitate one
    // call themselves a 2 or a 3.
    final appleTv = RegExp(r'^AppleTV(\d+),').firstMatch(model);
    if (appleTv != null) {
      return int.parse(appleTv[1]!) >= 5 ? AirPlayReceiverKind.apple : AirPlayReceiverKind.basic;
    }
    return RegExp('^(iMac|Mac)').hasMatch(model) ? AirPlayReceiverKind.apple : AirPlayReceiverKind.basic;
  }

  /// What fits every one of [receivers]. The system does not tell which of
  /// them was chosen from its list.
  static AirPlayReceiverKind kindOf(Iterable<AirPlayReceiver> receivers) => receivers.isEmpty
      ? AirPlayReceiverKind.basic
      : AirPlayReceiverKind.values[receivers
            .map((receiver) => receiver.kind.index)
            .reduce((least, kind) => kind < least ? kind : least)];

  /// [features] is `0xLOW,0xHIGH`; video is bit 0, and bit 49 in its newer
  /// form. One that does not say may well show pictures.
  static bool _showsPictures(String? features) {
    final words = (features ?? '').split(',').map((word) => int.tryParse(word.trim())).toList();
    if (words.first case final low?) {
      final high = words.length > 1 ? words[1] ?? 0 : 0;
      return low & 1 != 0 || high & (1 << 17) != 0;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      other is AirPlayReceiver &&
      other.manufacturer == manufacturer &&
      other.integrator == integrator &&
      other.model == model;

  @override
  int get hashCode => Object.hash(manufacturer, integrator, model);

  @override
  String toString() => '$manufacturer $model (${kind.name})'.trim();
}
