import 'dart:async';

import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/profiles/format_choices.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/device_formats_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/shared/adaptive_dialog.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/widgets/shared/alert_content.dart';
import 'package:chudder/widgets/shared/focus_mark_clip.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';
import 'package:chudder/wrappers/players/cast/cast_media_link.dart';
import 'package:chudder/wrappers/players/format_tester.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

/// What each of this device's players and every device it casts to plays as
/// it is, a test to find out, and the viewer's own word over it.
Future<void> showDeviceFormats(BuildContext context) =>
    showDialogAdaptive(context: context, builder: (context) => const DeviceFormatsView());

/// Opens a cast device for the test. A seam: tests have no television.
final formatTesterProvider = Provider.autoDispose.family<FormatTester, RemoteDevice>((ref, device) {
  final tester = FormatTester(
    open: (streams, onEnded) => ref.read(castProvider.notifier).openForTest(device, streams, onEnded: onEnded),
  );
  ref.onDispose(tester.dispose);
  return tester;
});

class DeviceFormatsView extends ConsumerStatefulWidget {
  const DeviceFormatsView({super.key});

  @override
  ConsumerState<DeviceFormatsView> createState() => _DeviceFormatsViewState();
}

class _DeviceFormatsViewState extends ConsumerState<DeviceFormatsView> {
  PlaybackDevice? _picked;

  @override
  void initState() {
    super.initState();
    if (DeviceCan.cast) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(ref.read(castProvider.notifier).discover());
      });
    }
  }

  String _name(PlaybackDevice device) =>
      device.cast?.name ?? context.localized.deviceFormatsThisDevice(device.player!.label(context));

  @override
  Widget build(BuildContext context) {
    final l10n = context.localized;
    final wanted = ref.watch(videoPlayerSettingsProvider.select((settings) => settings.wantedPlayer));
    final here = PlaybackDevice.player(wanted);
    // The two kinds this app picks the stream for.
    final casts = DeviceCan.cast
        ? ref
              .watch(castProvider.select((state) => state.devices))
              .where((device) => device.dlna != null || device.desktopCast != null || device.cast != null)
              .map(PlaybackDevice.cast)
              .toList()
        : const <PlaybackDevice>[];
    final devices = [here, ...casts];
    // The entry as it is now: a search finds the same television anew.
    final device = devices.firstWhereOrNull((device) => device == _picked) ?? here;
    final cast = device.cast;
    final decidesItself =
        cast?.kind == RemoteDeviceKind.chromecast && ref.watch(castReceiverAppIdProvider) != googleReceiverAppId;
    final settings = ref.watch(clientSettingsProvider);
    final learned = settings.castLearnedFor(device.id).length;
    final touched =
        learned > 0 ||
        (cast != null ? settings.castFormatChoices(device.id) : settings.playerFormatChoices(device.id)).isNotEmpty;

    Widget group(String title, bool sound) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LookSectionLabel(title, padding: const EdgeInsets.fromLTRB(4, 16, 4, 6)),
        for (final format in PlaybackFormat.values)
          if (format.isSound == sound) _FormatRow(device: device, format: format),
      ],
    );

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: TvDialogSurface(
        child: ActionContent(
          title: Text(l10n.deviceFormatsTitle, style: LookPanel.titleStyle(context)),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(FocusMarkClip.focusMarkRoom),
            children: [
              if (devices.length > 1)
                SettingsListTileEnum.choice<PlaybackDevice>(
                  context,
                  label: Text(l10n.deviceFormatsDevice),
                  value: device,
                  choices: devices,
                  labelOf: (context, device) => _name(device),
                  onChanged: (device) => setState(() => _picked = device),
                )
              else
                LookSectionLabel(_name(device), padding: const EdgeInsets.fromLTRB(4, 4, 4, 0)),
              if (decidesItself)
                LookActionRow(
                  leading: const Icon(IconsaxPlusLinear.info_circle),
                  title: l10n.deviceFormatsUseOriginal,
                  subtitle: l10n.deviceFormatsReceiver,
                  onTap: () => ref.read(clientSettingsProvider.notifier).setCastOriginalFiles(true),
                )
              else ...[
                if (cast != null) _TestSection(key: ValueKey(cast.id), device: cast),
                group(l10n.deviceFormatsPicture, false),
                group(l10n.deviceFormatsSound, true),
                if (touched)
                  LookActionRow(
                    leading: const Icon(IconsaxPlusLinear.refresh),
                    title: l10n.deviceFormatsReset,
                    subtitle: learned > 0 ? l10n.deviceFormatsLearned(learned) : null,
                    onTap: () => ref.read(clientSettingsProvider.notifier).resetFormats(device),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// One format: what becomes of it, who says so, and the choice about it.
class _FormatRow extends ConsumerWidget {
  const _FormatRow({required this.device, required this.format});

  final PlaybackDevice device;
  final PlaybackFormat format;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.localized;
    final answer = ref.watch(formatAnswersProvider(device))[format]!;
    final chosen = ref.watch(
      clientSettingsProvider.select(
        (settings) => (device.cast != null ? settings.castFormats : settings.playerFormats).of(device.id)[format],
      ),
    );
    final source = switch (answer.source) {
      FormatSource.device => l10n.deviceFormatsKnown,
      FormatSource.tested => l10n.deviceFormatsTested,
      FormatSource.chosen => l10n.deviceFormatsChosen,
    };
    return SettingsListTileEnum.choice<FormatChoice>(
      context,
      label: Text(format.label),
      subLabel: Text('${answer.original ? l10n.deviceFormatsOriginal : l10n.deviceFormatsConverted} · $source'),
      value: chosen ?? FormatChoice.automatic,
      choices: FormatChoice.values,
      labelOf: (context, choice) => switch (choice) {
        FormatChoice.automatic => l10n.deviceFormatsAutomatic,
        FormatChoice.original => l10n.deviceFormatsAlways,
        FormatChoice.convert => l10n.deviceFormatsNever,
      },
      onChanged: (choice) => ref.read(clientSettingsProvider.notifier).chooseFormat(device, format, choice),
    );
  }
}

/// The test: its button, how far it is, and the question about the tone.
class _TestSection extends ConsumerWidget {
  const _TestSection({required this.device, super.key});

  final RemoteDevice device;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.localized;
    final tester = ref.watch(formatTesterProvider(device));
    final casting = ref.watch(castProvider.select((state) => state.status != CastConnectionStatus.idle));

    Future<void> start() async {
      final settings = ref.read(clientSettingsProvider.notifier);
      if (await tester.run()) settings.setFormatTests(PlaybackDevice.cast(device), tester.results);
    }

    return ListenableBuilder(
      listenable: tester,
      builder: (context, _) {
        if (!tester.running) {
          return LookActionRow(
            leading: const Icon(IconsaxPlusLinear.play_circle),
            title: l10n.formatTestStart,
            subtitle: casting
                ? l10n.formatTestBusy
                : switch (tester.phase) {
                    FormatTestPhase.done => l10n.formatTestDone,
                    FormatTestPhase.nothingPlayed => l10n.formatTestNothing(device.name),
                    FormatTestPhase.noSound => l10n.formatTestNoSound,
                    _ => l10n.formatTestDesc(device.name),
                  },
            onTap: casting ? null : start,
          );
        }
        final playing = l10n.formatTestRunning(tester.current?.label ?? 'H.264', device.name);
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Text(tester.asking ? l10n.formatTestHeard : playing, style: Theme.of(context).textTheme.titleMedium),
              LinearProgressIndicator(value: tester.done / tester.total),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (tester.asking) ...[
                    LookButton(
                      key: const ValueKey('heard'),
                      role: LookRole.primary,
                      autofocus: true,
                      onTap: () => tester.answer(HeardAnswer.yes),
                      child: Text(l10n.formatTestYes),
                    ),
                    LookButton(
                      role: LookRole.secondary,
                      onTap: () => tester.answer(HeardAnswer.no),
                      child: Text(l10n.formatTestNo),
                    ),
                    LookButton(
                      role: LookRole.secondary,
                      onTap: () => tester.answer(HeardAnswer.again),
                      child: Text(l10n.formatTestAgain),
                    ),
                  ],
                  LookButton(
                    key: const ValueKey('cancel'),
                    role: LookRole.plain,
                    autofocus: !tester.asking,
                    onTap: tester.cancel,
                    child: Text(l10n.cancel),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
