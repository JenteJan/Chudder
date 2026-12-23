import 'dart:async';

import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:logging/logging.dart';

import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/profiles/format_choices.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/device_formats_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/settings/own_format_test_screen.dart';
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
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';
import 'package:chudder/wrappers/players/cast/cast_media_link.dart';
import 'package:chudder/wrappers/players/format_tester.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';
import 'package:chudder/wrappers/players/playback_diagnostics.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

/// What each of this device's players and every device it casts to plays as
/// it is, a test to find out, and the viewer's own word over it.
///
/// Opens on [device], or on this one.
Future<void> showDeviceFormats(BuildContext context, {PlaybackDevice? device}) => showDialogAdaptive(
  context: context,
  builder: (context) => DeviceFormatsView(device: device),
);

/// The test of a cast device. Kept by [PlaybackDevice], which is the same one
/// by its id: a scan that ends meanwhile lists the same television anew, and
/// by that entry the test running on it was dropped halfway.
final formatTesterProvider = Provider.autoDispose.family<FormatTester, PlaybackDevice>((ref, device) {
  final cast = device.cast;
  final tester = cast != null
      ? FormatTester(
          open: (streams, onEnded) => ref.read(castProvider.notifier).openForTest(cast, streams, onEnded: onEnded),
        )
      : _ownTester(ref);
  ref.onDispose(tester.dispose);
  return tester;
});

/// This device's own mpv, set up as it is for a film.
FormatTester _ownTester(Ref ref) {
  final settings = ref.read(videoPlayerSettingsProvider);
  return FormatTester(
    settings: settings,
    // It decodes every sound itself, unless it hands them to a receiver.
    asksSound: settings.audioPassthrough,
    limit: const Duration(seconds: 12),
    open: (_, _) async {
      await ref.read(videoPlayerProvider).releaseIdlePlayer();
      return LibMPV(mayUseLayer: true);
    },
    check: (player) async {
      final sample = await (player as LibMPV).diagnostics();
      if (sample == null) return false;
      final dropped = (sample.outputDrops ?? 0) + (sample.decoderDrops ?? 0);
      _log.info('$sample');
      // 24 a second, for as far as a clip plays before it is judged.
      return pictureKeepsUp(sample, dropped: dropped, frames: 84);
    },
  );
}

final _log = Logger('FormatTest');

class DeviceFormatsView extends ConsumerStatefulWidget {
  const DeviceFormatsView({this.device, super.key});

  final PlaybackDevice? device;

  @override
  ConsumerState<DeviceFormatsView> createState() => _DeviceFormatsViewState();
}

class _DeviceFormatsViewState extends ConsumerState<DeviceFormatsView> {
  late PlaybackDevice? _picked = widget.device;

  @override
  void initState() {
    super.initState();
    if (DeviceCan.cast) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(ref.read(castProvider.notifier).discover());
      });
    }
  }

  /// With its model: the name somebody gave a Chromecast need not say which
  /// one it is.
  String _name(PlaybackDevice device) {
    final cast = device.cast;
    if (cast == null) return context.localized.deviceFormatsThisDevice(device.player!.label(context));
    final model = cast.desktopCast?.model ?? cast.cast?.modelName;
    return model == null || cast.name.contains(model) ? cast.name : '${cast.name} ($model)';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.localized;
    final wanted = ref.watch(videoPlayerSettingsProvider.select((settings) => settings.wantedPlayer));
    final here = PlaybackDevice.player(wanted);
    // The two kinds this app picks the stream for.
    final casts = DeviceCan.cast
        ? PlaybackDevice.castsOf(ref.watch(castProvider.select((state) => state.devices)))
        : const <PlaybackDevice>[];
    // The one picked stays, also when a scan misses it.
    final devices = [
      here,
      ...casts,
      if (_picked case final picked? when picked.cast != null && !casts.contains(picked)) picked,
    ];
    // The entry as it is now: a search finds the same television anew.
    final device = devices.firstWhereOrNull((device) => device == _picked) ?? here;
    final cast = device.cast;
    final chromecast = cast?.kind == RemoteDeviceKind.chromecast;
    final decidesItself = chromecast && ref.watch(castReceiverAppIdProvider) != googleReceiverAppId;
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
              if (chromecast)
                SettingsListTile(
                  label: Text(l10n.deviceFormatsUseOriginal),
                  subLabel: Text(decidesItself ? l10n.deviceFormatsReceiver : l10n.deviceFormatsReceiverOn),
                  onTap: () => ref.read(clientSettingsProvider.notifier).setCastOriginalFiles(decidesItself),
                  trailing: LookStateMark(kind: LookMarkKind.toggle, value: !decidesItself),
                ),
              if (!decidesItself) ...[
                // The native player has a screen of its own, and cannot be asked;
                // for AirPlay a television has to be picked each time.
                if ((cast != null && cast.kind != RemoteDeviceKind.airplay) || device.player == PlayerOptions.libMPV)
                  _TestSection(key: ValueKey(device.id), device: device),
                group(l10n.deviceFormatsPicture, false),
                group(l10n.deviceFormatsSound, true),
                if (cast != null) const _SubtitleSection(),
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

/// What happens with subtitles that go into the picture, on every device that
/// is cast to.
class _SubtitleSection extends ConsumerWidget {
  const _SubtitleSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.localized;
    final (choice, styled) = ref.watch(
      clientSettingsProvider.select((settings) => (settings.castSubtitles, settings.castStyledSubtitles)),
    );
    final settings = ref.read(clientSettingsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LookSectionLabel(
          l10n.subtitles,
          description: l10n.castSubtitlesEveryDevice,
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
        ),
        SettingsListTileEnum.choice<CastSubtitleChoice>(
          context,
          label: Text(l10n.castSubtitlesImage),
          subLabel: Text(switch (choice) {
            CastSubtitleChoice.keepQuality => l10n.castSubtitlesKeepDesc,
            CastSubtitleChoice.alwaysShow => l10n.castSubtitlesShowDesc,
            CastSubtitleChoice.ask => l10n.castSubtitlesAskDesc,
          }),
          value: choice,
          choices: CastSubtitleChoice.values,
          labelOf: (context, choice) => switch (choice) {
            CastSubtitleChoice.keepQuality => l10n.castSubtitlesKeep,
            CastSubtitleChoice.alwaysShow => l10n.castSubtitlesShow,
            CastSubtitleChoice.ask => l10n.castSubtitlesAsk,
          },
          onChanged: settings.setCastSubtitles,
        ),
        SettingsListTile(
          label: Text(l10n.castSubtitlesStyled),
          subLabel: Text(styled ? l10n.castSubtitlesStyledOn : l10n.castSubtitlesStyledOff),
          onTap: () => settings.setCastStyledSubtitles(!styled),
          trailing: LookStateMark(kind: LookMarkKind.toggle, value: styled),
        ),
      ],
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
    final tested = ref.watch(
      clientSettingsProvider.select(
        (settings) => (device.cast != null ? settings.castFormatTests : settings.playerFormatTests)
            .of(device.id)
            .containsKey(format),
      ),
    );
    final outcome = answer.original ? l10n.deviceFormatsOriginal : l10n.deviceFormatsConverted;
    final scheme = Theme.of(context).colorScheme;
    return SettingsListTileEnum.choice<FormatChoice>(
      context,
      // Told by its mark too: after a test "Automatic" is still what every
      // row is on, and what came of it has to be seen at a glance.
      label: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Icon(
            answer.original ? IconsaxPlusBold.tick_circle : IconsaxPlusLinear.arrow_2,
            size: 18,
            color: answer.original ? scheme.primary : scheme.onSurfaceVariant,
          ),
          Flexible(child: Text(format.label)),
        ],
      ),
      subLabel: Text(switch (answer.source) {
        FormatSource.device => '$outcome · ${l10n.deviceFormatsKnown}',
        FormatSource.tested => answer.original ? l10n.deviceFormatsPlaysHere : l10n.deviceFormatsFailsHere,
        FormatSource.chosen => '$outcome · ${l10n.deviceFormatsChosen}',
      }),
      value: chosen ?? FormatChoice.automatic,
      choices: FormatChoice.values,
      labelOf: (context, choice) => switch (choice) {
        // On automatic a test's result holds, and the box says so.
        FormatChoice.automatic => tested ? l10n.deviceFormatsTested : l10n.deviceFormatsAutomatic,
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

  final PlaybackDevice device;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.localized;
    final own = device.cast == null;
    final name = device.cast?.name ?? '';
    final tester = ref.watch(formatTesterProvider(device));
    final casting = ref.watch(castProvider.select((state) => state.status != CastConnectionStatus.idle));
    final busy = own ? ref.watch(playBackModel.select((model) => model != null)) : casting;

    String names(bool played) => [
      for (final MapEntry(:key, :value) in tester.results.entries)
        if (value == played) key.label,
    ].join(', ');
    // What came of it, by name.
    String found() => [
      if (names(true).isNotEmpty) l10n.formatTestPlays(names(true)),
      if (names(false).isNotEmpty) l10n.formatTestConverts(names(false)),
      if (tester.phase == FormatTestPhase.noSound) l10n.formatTestNoSound,
      l10n.formatTestFollows,
    ].join('\n');

    Future<void> start() async {
      if (own) return showOwnFormatTest(context, device);
      final settings = ref.read(clientSettingsProvider.notifier);
      if (await tester.run()) settings.setFormatTests(device, tester.results);
    }

    return ListenableBuilder(
      listenable: tester,
      builder: (context, _) {
        // This device's test has its controls on the screen it plays on, and
        // comes back to the button that began it.
        if (own || !tester.running) {
          final button = LookActionRow(
            leading: const Icon(IconsaxPlusLinear.play_circle),
            title: l10n.formatTestStart,
            subtitle: busy
                ? (own ? l10n.formatTestBusyHere : l10n.formatTestBusy)
                : switch (tester.phase) {
                    FormatTestPhase.done || FormatTestPhase.noSound => l10n.formatTestAgainDesc,
                    FormatTestPhase.nothingPlayed => own ? l10n.formatTestNothingHere : l10n.formatTestNothing(name),
                    _ => own ? l10n.formatTestDescHere : l10n.formatTestDesc(name),
                  },
            onTap: busy ? null : start,
          );
          final ended = tester.phase == FormatTestPhase.done || tester.phase == FormatTestPhase.noSound;
          // One place for the button, with results or without: it keeps the focus.
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              button,
              if (ended && tester.results.isNotEmpty)
                LookSectionLabel(
                  l10n.formatTestDone,
                  description: found(),
                  padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
                ),
            ],
          );
        }
        return FormatTestControls(tester: tester, device: device);
      },
    );
  }
}

/// How far a running test is, the question about the tone, and stop.
class FormatTestControls extends StatelessWidget {
  const FormatTestControls({required this.tester, required this.device, super.key});

  final FormatTester tester;
  final PlaybackDevice device;

  @override
  Widget build(BuildContext context) {
    final l10n = context.localized;
    final format = tester.current?.label ?? 'H.264';
    final cast = device.cast;
    final playing = cast == null ? l10n.formatTestRunningHere(format) : l10n.formatTestRunning(format, cast.name);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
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
                  // The plain tone itself: without it there is no sound to test.
                  child: Text(tester.current == null ? l10n.formatTestSkipSound : l10n.formatTestNo),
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
  }
}
