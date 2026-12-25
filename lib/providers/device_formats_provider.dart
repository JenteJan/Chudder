import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/profiles/cast_devices.dart';
import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/profiles/default_profile.dart';
import 'package:chudder/profiles/format_choices.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/wrappers/players/cast/receiver_refusals.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

/// Something films play on, as the choices about it are kept: one of this
/// device's own players, or a device that is cast to.
@immutable
class PlaybackDevice {
  const PlaybackDevice.player(PlayerOptions this.player) : cast = null;
  const PlaybackDevice.cast(RemoteDevice this.cast) : player = null;

  final PlayerOptions? player;
  final RemoteDevice? cast;

  /// Those among [devices] this app picks the stream for, and so has choices
  /// about: not another Jellyfin app, which asks for its own.
  static List<PlaybackDevice> castsOf(Iterable<RemoteDevice> devices) => [
    for (final device in devices)
      if (device.dlna != null ||
          device.desktopCast != null ||
          device.cast != null ||
          device.kind == RemoteDeviceKind.airplay)
        PlaybackDevice.cast(device),
  ];

  String get id => cast?.id ?? player!.name;

  @override
  bool operator ==(Object other) => other is PlaybackDevice && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Where an answer about a format comes from, the strongest last.
enum FormatSource { device, tested, chosen }

typedef FormatAnswer = ({bool original, FormatSource source});

/// The record a device that is cast to is asked for by, with the choices
/// about it.
CastDeviceProfile castProfileFor(ClientSettingsModel settings, RemoteDevice device) {
  final choices = settings.castFormatChoices(device.id);
  if (device.kind == RemoteDeviceKind.airplay) return airplayCastProfile(device.airplay, choices: choices);
  return switch (device.dlna) {
    final renderer? => dlnaCastProfile(manufacturer: renderer.manufacturer, model: renderer.model).withChoices(choices),
    null => chromecastCastProfile(device.desktopCast?.model ?? device.cast?.modelName, choices: choices),
  };
}

/// What becomes of every format on a device, read from the very question the
/// server gets.
final formatAnswersProvider = Provider.autoDispose.family<Map<PlaybackFormat, FormatAnswer>, PlaybackDevice>((
  ref,
  device,
) {
  final settings = ref.watch(clientSettingsProvider);
  final cast = device.cast;
  final profile = cast != null
      ? castProfileFor(settings, cast).deviceProfile(CastStreamStep.original)
      : ref.watch(playerProfileProvider(device.player!));
  final chosen = (cast != null ? settings.castFormats : settings.playerFormats).of(device.id);
  final tested = (cast != null ? settings.castFormatTests : settings.playerFormatTests).of(device.id);
  return {
    for (final format in PlaybackFormat.values)
      format: (
        original: profile.plays(format),
        source: chosen.containsKey(format)
            ? FormatSource.chosen
            : tested.containsKey(format)
            ? FormatSource.tested
            : FormatSource.device,
      ),
  };
});

/// Changing what is kept about a device.
extension DeviceFormatsSettings on ClientSettingsNotifier {
  void chooseFormat(PlaybackDevice device, PlaybackFormat format, FormatChoice choice) => update(
    (settings) => device.cast != null
        ? settings.copyWith(
            castFormats: settings.castFormats.choosing(device.id, format, choice),
            // What it did not play before is no answer to a new choice.
            castLearned: settings.castLearned.withoutChoicesFor(device.id),
          )
        : settings.copyWith(playerFormats: settings.playerFormats.choosing(device.id, format, choice)),
  );

  void setFormatTests(PlaybackDevice device, Map<PlaybackFormat, bool> played) => update((settings) {
    final tests = {
      for (final MapEntry(:key, :value) in played.entries)
        key.name: (value ? FormatChoice.original : FormatChoice.convert).name,
    };
    return device.cast != null
        ? settings.copyWith(
            castFormatTests: {
              ...settings.castFormatTests,
              device.id: {...?settings.castFormatTests[device.id], ...tests},
            },
            castLearned: settings.castLearned.withoutChoicesFor(device.id),
          )
        : settings.copyWith(
            playerFormatTests: {
              ...settings.playerFormatTests,
              device.id: {...?settings.playerFormatTests[device.id], ...tests},
            },
          );
  });

  /// Everything kept about [device] forgotten.
  void resetFormats(PlaybackDevice device) => update(
    (settings) => device.cast != null
        ? settings.copyWith(
            castFormats: settings.castFormats.withoutChoicesFor(device.id),
            castFormatTests: settings.castFormatTests.withoutChoicesFor(device.id),
            castLearned: settings.castLearned.withoutChoicesFor(device.id),
            castNoWay: settings.castNoWay.withoutRefusalsOf(device.id),
          )
        : settings.copyWith(
            playerFormats: settings.playerFormats.withoutChoicesFor(device.id),
            playerFormatTests: settings.playerFormatTests.withoutChoicesFor(device.id),
          ),
  );

  void learnFormat(String deviceId, String format, CastStreamStep step) => update(
    (settings) => settings.copyWith(
      castLearned: {
        ...settings.castLearned,
        deviceId: {...?settings.castLearned[deviceId], format: step.name},
      },
    ),
  );
}
