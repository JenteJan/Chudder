import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:media_kit/media_kit.dart' as mpv;

import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/wrappers/players/mpv_contexts.dart';

/// mpv's name for "wherever the system sends sound".
const automaticAudioOutput = 'auto';

/// A place mpv can send the sound: a sound card, a headset, a monitor's
/// speakers. [name] is mpv's (`wasapi/{...}`, `pulse/alsa_output...`), and
/// [description] what the system calls it.
@immutable
class AudioOutput {
  const AudioOutput(this.name, this.description);

  final String name;
  final String description;

  bool get isAutomatic => name == automaticAudioOutput;

  @override
  bool operator ==(Object other) => other is AudioOutput && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => 'AudioOutput($name, $description)';
}

/// What [output] is called on screen.
String audioOutputLabel(BuildContext context, AudioOutput output) =>
    output.isAutomatic ? context.localized.audioOutputAutomatic : output.description;

/// mpv's `audio-device-list` as the choices to offer: "automatic" first,
/// then every device once, in mpv's order. mpv lists its own "auto" among
/// them, and some outputs twice (once per audio driver); a device with no
/// description goes by its name.
List<AudioOutput> audioOutputChoices(Iterable<mpv.AudioDevice> listed) {
  final seen = <String>{automaticAudioOutput};
  return [
    const AudioOutput(automaticAudioOutput, ''),
    for (final device in listed)
      if (device.name.isNotEmpty && seen.add(device.name))
        AudioOutput(device.name, device.description.isNotEmpty ? device.description : device.name),
  ];
}

/// The device mpv should play on: the one chosen while it is there, and
/// "automatic" while it is not - unplugged, or switched off - without
/// forgetting the choice, so it is used again once it is back.
String audioOutputToUse(String? chosen, Iterable<AudioOutput> available) {
  if (chosen == null || chosen == automaticAudioOutput) return automaticAudioOutput;
  return available.any((output) => output.name == chosen) ? chosen : automaticAudioOutput;
}

/// The outputs mpv last listed, for the settings and the player's audio
/// picker. The playing mpv keeps it up to date, as devices come and go; with
/// none playing, [probe] asks a quiet one of its own.
abstract final class AudioOutputs {
  static final listed = ValueNotifier<List<AudioOutput>>(const []);

  static bool _probing = false;

  /// Fills [listed] from an mpv that plays nothing, when nothing has filled
  /// it yet. Where mpv cannot be started - a test, a missing library - the
  /// list stays as it was and the setting offers what it knows.
  static Future<void> probe() async {
    if (listed.value.isNotEmpty || _probing || kIsWeb) return;
    _probing = true;
    mpv.Player? player;
    try {
      mpv.MediaKit.ensureInitialized();
      player = MpvContexts.create(const mpv.PlayerConfiguration(vo: 'null'));
      // mpv fills the list a moment after it starts; the state already
      // holds it when that came first.
      final devices = player.state.audioDevices.length > 1
          ? player.state.audioDevices
          : await player.stream.audioDevices
                .firstWhere((devices) => devices.length > 1)
                .timeout(const Duration(seconds: 2), onTimeout: () => player!.state.audioDevices);
      if (listed.value.isEmpty) listed.value = audioOutputChoices(devices);
    } catch (error) {
      debugPrint('AudioOutputs: mpv could not be asked: $error');
    } finally {
      _probing = false;
      if (player != null) await MpvContexts.dispose(player);
    }
  }
}
