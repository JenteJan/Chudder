import 'dart:async';

import 'package:flutter/material.dart';

import 'package:collection/collection.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/device_formats_provider.dart';
import 'package:chudder/screens/settings/device_formats_dialog.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_side_panel.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/navigation_scaffold/components/adaptive_fab.dart';
import 'package:chudder/widgets/navigation_scaffold/components/playback_chrome_actions.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
/// Whether the cast button should be shown. Shown on every platform now:
/// Android/iOS (native Cast SDK + DLNA + AirPlay), desktop (DLNA, AirPlay on
/// macOS) and web (Cast Web Sender, Chromium). The picker surfaces whatever the
/// platform can actually reach — on a browser without the Cast framework it's
/// simply empty rather than hidden.
bool get castSupported => true;

/// Cast button. Lives in the player controls and in the home app bar (casting
/// can start before any playback — the app then acts as a remote control).
class CastButton extends ConsumerWidget {
  const CastButton({super.key, this.onConnected, this.background = false, this.extended = false});

  /// Called when a cast session is established from this button (the player
  /// passes its minimize action so the app drops to the bottom player bar).
  final VoidCallback? onConnected;

  /// Chrome fill, for the app bar and navigation rails. The player controls
  /// have their own backdrop and want the button bare.
  final bool background;

  /// Full-width labelled button, for an expanded navigation rail where every
  /// other entry is a labelled row.
  final bool extended;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Not from a television: it is the screen things are cast to, and the
    // button was one more stop for the remote on every player and page.
    if (!castSupported || !DeviceCan.cast) {
      return const SizedBox.shrink();
    }

    final connected = ref.watch(castProvider.select((value) => value.isConnected));
    final deviceName = ref.watch(castProvider.select((value) => value.connectedDeviceName));
    final label = connected ? deviceName ?? context.localized.playerCasting : context.localized.playerCast;

    if (extended) {
      return AdaptiveFab(
        context: context,
        title: label,
        backgroundColor: connected ? Theme.of(context).colorScheme.primaryContainer : null,
        onPressed: () => showCastPicker(context, ref, onConnected: onConnected),
        child: Icon(connected ? Icons.cast_connected : Icons.cast),
      ).extended;
    }

    // In a player it is one of the player's controls, drawn as they are.
    if (!background && PlayerControlPlace.maybeOf(context) != null) {
      return PlayerIconButton(
        tooltip: label,
        onPressed: () => showCastPicker(context, ref, onConnected: onConnected),
        icon: Icon(connected ? Icons.cast_connected : Icons.cast),
        content: connected ? Theme.of(context).colorScheme.primary : null,
      );
    }

    // The chrome's square, the same as SyncPlay's beside it.
    return ChromeIconButton(
      tooltip: label,
      background: background,
      onTap: () => showCastPicker(context, ref, onConnected: onConnected),
      icon: Icon(connected ? Icons.cast_connected : Icons.cast),
      content: connected ? Theme.of(context).colorScheme.primary : null,
    );
  }
}

/// Cast as an entry in an overflow menu: the player bars' ⋯ once the button
/// itself has folded away, the library's menu on a phone.
ItemActionButton castMenuAction(BuildContext context, WidgetRef ref) => ItemActionButton(
  label: Text(context.localized.playerCast),
  icon: Icon(ref.read(castProvider).isConnected ? Icons.cast_connected : Icons.cast),
  action: () => showCastPicker(context, ref),
);

/// The cast picker's route name, so a second press does not open a copy.
const castPickerName = 'cast-picker';

/// Opens the device picker: the player's side panel from the player, the
/// app's bottom sheet anywhere else, as SyncPlay's sheet is.
///
/// The button that opened it may be gone by the time it closes - the floating
/// window gives way to the bar once a cast starts, the top bar drops its
/// button while casting - and its `ref` with it. So the container is taken
/// first and asked afterwards, and [onConnected] still hears of the cast: it
/// belongs to whoever handed it in, which checks its own state.
///
/// [onPicked] hears of a device picked in the sheet - a first one, or another
/// in place of the one cast to - for "Play on…", which plays its item there.
Future<void> showCastPicker(
  BuildContext context,
  WidgetRef ref, {
  VoidCallback? onConnected,
  VoidCallback? onPicked,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final before = container.read(castProvider);
  // Kick off a fresh scan whenever the picker opens.
  unawaited(container.read(castProvider.notifier).discover());
  await showChromeSheet(
    context,
    name: castPickerName,
    header: (showClose) => _CastPickerHeader(showClose: showClose),
    child: const _CastPickerSheet(),
  );
  // Closed without a television chosen for AirPlay: that is the cancel.
  if (container.read(castProvider).choosingTelevision) container.read(castProvider.notifier).cancelConnect();
  final after = container.read(castProvider);
  if (!after.isConnected) return;
  if (!before.isConnected) onConnected?.call();
  if (!before.isConnected || before.connectedDeviceId != after.connectedDeviceId) onPicked?.call();
}

/// "Play on…": the cast menu, and [item] played on whatever is picked there -
/// a Chromecast, a television, another Jellyfin app - with the controls of a
/// cast to follow it.
Future<void> showPlayOnPicker(BuildContext context, WidgetRef ref, ItemBaseModel item) async {
  // The device's own playback is not picked up on connecting: [item] is
  // about to play there instead.
  final cast = ProviderScope.containerOf(context, listen: false).read(castProvider.notifier);
  cast.playFollowsConnect = true;
  try {
    await showCastPicker(
      context,
      ref,
      onPicked: () {
        if (context.mounted) unawaited(item.play(context, ref));
      },
    );
  } finally {
    cast.playFollowsConnect = false;
  }
}

/// The picker's title, with the help and a fresh search beside it.
class _CastPickerHeader extends ConsumerWidget {
  const _CastPickerHeader({required this.showClose});

  final bool showClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final discovering = ref.watch(castProvider.select((value) => value.discovering));
    return PlayerSidePanelHeader(
      title: context.localized.castPickerTitle,
      subtitle: '',
      showClose: showClose,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          LookIconButton(
            tooltip: context.localized.castHelpTitle,
            iconSize: 22,
            icon: const Icon(Icons.help_outline),
            onTap: () => showCastHelpDialog(context),
          ),
          if (discovering)
            const SizedBox.square(
              dimension: 40,
              child: Center(
                child: SizedBox.square(dimension: 18, child: LookSpinner()),
              ),
            )
          else
            LookIconButton(
              tooltip: context.localized.refresh,
              iconSize: 22,
              icon: const Icon(Icons.refresh),
              onTap: () => ref.read(castProvider.notifier).discover(),
            ),
        ],
      ),
    );
  }
}

class _CastPickerSheet extends ConsumerWidget {
  const _CastPickerSheet();

  /// The device its formats open on: the one cast to, else the first found.
  PlaybackDevice? _formatsOf(CastState state) {
    final casts = PlaybackDevice.castsOf(state.devices);
    return casts.firstWhereOrNull((device) => state.isConnected && device.id == state.connectedDeviceId) ??
        casts.firstOrNull;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(castProvider);
    final notifier = ref.read(castProvider.notifier);
    // AirPlay is offered only with something open.
    ref.watch(playBackModel.select((model) => model == null));
    final theme = Theme.of(context);
    final busy =
        state.status == CastConnectionStatus.connecting || state.status == CastConnectionStatus.disconnecting;
    // Another Jellyfin app plays on by itself; it is not picked back up on
    // the next start, as a Chromecast is.
    final connectedToApp = state.isConnected &&
        state.devices.any(
            (device) => device.id == state.connectedDeviceId && device.kind == RemoteDeviceKind.jellyfinSession);

    // The header is the sheet's (see [showCastPicker]); the sheet keeps the
    // safe area. Every row is the look's: the device rows, stop and leave,
    // as in every other list of things to do.
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (state.isConnected) ...[
            // What it is casting to: a statement, not a stop.
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
              child: Row(
                spacing: 16,
                children: [
                  Icon(Icons.cast_connected, color: theme.colorScheme.primary),
                  Expanded(
                    child: LookRowText(
                      title: state.connectedDeviceName ?? context.localized.castConnected,
                      subtitle: switch (state.feed) {
                        RemoteFeed.direct => context.localized.castFeedDirect,
                        RemoteFeed.throughApp => context.localized.castFeedThrough,
                        null => context.localized.playerCasting,
                      },
                    ),
                  ),
                ],
              ),
            ),
            LookActionRow(
              leading: const Icon(Icons.stop_circle_outlined),
              title: context.localized.castStop,
              subtitle: state.canLeavePlaying ? context.localized.castStopDesc : null,
              autofocus: true,
              // The sheet goes at once: kept open while the cast ends, its
              // stop row gave way to the device list, and a second tap on a
              // stop that seemed slow landed on the television and cast
              // again.
              onTap: () async {
                Navigator.of(context).pop();
                await notifier.disconnect();
              },
            ),
            if (state.canLeavePlaying)
              LookActionRow(
                leading: const Icon(Icons.tv),
                title: connectedToApp
                    ? context.localized.castKeepPlayingOn(state.connectedDeviceName ?? '')
                    : context.localized.castKeepPlaying,
                subtitle: connectedToApp
                    ? context.localized.castKeepPlayingAppDesc(state.connectedDeviceName ?? '')
                    : context.localized.castKeepPlayingDesc,
                onTap: () async {
                  // The remote's page, when the picker came from it: nothing
                  // plays here once the device is left, and the page stayed
                  // up black.
                  // The container, not this sheet's ref: the sheet is gone by
                  // the time the leave is done.
                  final root = Navigator.of(context, rootNavigator: true);
                  final container = ProviderScope.containerOf(context);
                  final playerOpen = container.read(isVideoPlayerRouteOpenProvider);
                  Navigator.of(context).pop();
                  await notifier.leave();
                  if (playerOpen && root.mounted && container.read(isVideoPlayerRouteOpenProvider)) await root.maybePop();
                },
              ),
            if (notifier.couldPlayOriginals != null)
              _PickerTextButton(
                label: context.localized.castFewerTranscodes,
                note: context.localized.castFewerTranscodesDesc,
                onTap: () async {
                  await notifier.playOriginals();
                  // Kept open when it failed, so the error shows.
                  if (context.mounted && ref.read(castProvider).isConnected) Navigator.of(context).pop();
                },
              ),
            if (state.connectedDeviceId == RemoteDevice.airplay().id)
              LookActionRow(
                leading: const Icon(Icons.airplay),
                title: context.localized.castOtherTelevision,
                onTap: notifier.showTelevisions,
              ),
            Divider(height: 17, color: theme.colorScheme.onSurface.withValues(alpha: 0.08)),
          ],
          if (state.error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Text(
                state.error!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          if (busy)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 6, 16, 6),
              child: Row(
                spacing: 16,
                children: [
                  const SizedBox.square(dimension: 24, child: LookSpinner()),
                  Expanded(
                    child: Text(
                      state.status == CastConnectionStatus.disconnecting
                          ? context.localized.castDisconnecting
                          : state.choosingTelevision
                          ? context.localized.castChooseTelevision
                          : switch (state.connectedDeviceName) {
                              final String device => context.localized.castConnectingTo(device),
                              null => context.localized.castConnecting,
                            },
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                  if (state.status == CastConnectionStatus.connecting)
                    LookButton(
                      role: LookRole.secondary,
                      autofocus: true,
                      onTap: notifier.cancelConnect,
                      child: Text(context.localized.cancel),
                    ),
                ],
              ),
            ),
          if (state.choosingTelevision)
            // The system's list closes on any click beside it.
            LookActionRow(
              leading: const Icon(Icons.airplay),
              title: context.localized.castShowTelevisions,
              onTap: notifier.showTelevisions,
            ),
          if (state.devices.isEmpty && !state.discovering)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Text(
                context.localized.castNoDevices,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          // Hide the device we're already connected to — it's shown above,
          // and re-selecting it would needlessly stop and restart the stream.
          ...state.devices.where((device) => !state.isConnected || device.id != state.connectedDeviceId).map(
                (device) => LookActionRow(
                  // Keyed by device id so the press lands on the row actually
                  // pressed even as the list reorders during discovery (#4).
                  key: ValueKey(device.id),
                  leading: Icon(switch (device.kind) {
                    RemoteDeviceKind.chromecast => Icons.cast,
                    RemoteDeviceKind.dlna => Icons.tv,
                    RemoteDeviceKind.airplay => Icons.airplay,
                    RemoteDeviceKind.jellyfinSession => Icons.devices,
                  }),
                  title: device.name,
                  subtitle: switch (device.kind) {
                    RemoteDeviceKind.chromecast => 'Chromecast',
                    RemoteDeviceKind.dlna => 'DLNA',
                    RemoteDeviceKind.airplay when notifier.needsFilmFirst(device) =>
                      context.localized.castAirplayNeedsFilm,
                    RemoteDeviceKind.airplay => context.localized.castAirplayDesc,
                    RemoteDeviceKind.jellyfinSession => switch (device.session!.nowPlaying) {
                        final String title => context.localized.castSessionPlaying(device.session!.client, title),
                        null => device.session!.client,
                      },
                  },
                  // Dimmed by the row itself while it has nothing to do.
                  onTap: busy || notifier.needsFilmFirst(device)
                      ? null
                      : () async {
                          await notifier.connect(device);
                          // Only close once *this* device is the one connected.
                          // If the connect was blocked (e.g. switching away
                          // from AirPlay) the sheet stays so the error shows.
                          if (context.mounted && ref.read(castProvider).connectedDeviceId == device.id) {
                            Navigator.of(context).pop();
                          }
                        },
                ),
              ),
          if (DeviceCan.cast)
            // Beside the devices, not one of them. The page opens over the
            // sheet, which is there again after it.
            _PickerTextButton(
              label: context.localized.castChangeTranscoding,
              onTap: () => showDeviceFormats(context, device: _formatsOf(state)),
            ),
        ],
      ),
    );
  }
}

/// A small text button of the picker, in line with its rows' text.
class _PickerTextButton extends StatelessWidget {
  const _PickerTextButton({required this.label, required this.onTap, this.note});

  final String label;
  final String? note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: LookButton(
          role: LookRole.plain,
          height: null,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          onTap: onTap,
          child: note == null
              ? Text(label, style: quiet)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: quiet?.copyWith(color: theme.colorScheme.primary)),
                    Text(note!, style: quiet),
                  ],
                ),
        ),
      ),
    );
  }
}

/// Per-platform "why can't I find my device?" help — casting works very
/// differently across platforms, so spell it out where the user looks for it.
void showCastHelpDialog(BuildContext context) {
  final l10n = context.localized;
  final entries = <(String, String)>[
    (l10n.castHelpNetworkTitle, l10n.castHelpNetworkBody),
    (l10n.castHelpChromecastTitle, l10n.castHelpChromecastBody),
    (l10n.castHelpSubtitlesTitle, l10n.castHelpSubtitlesBody),
    (l10n.castHelpDlnaTitle, l10n.castHelpDlnaBody),
    (l10n.castHelpAirplayTitle, l10n.castHelpAirplayBody),
    (l10n.castHelpSessionsTitle, l10n.castHelpSessionsBody),
    (l10n.castHelpWebTitle, l10n.castHelpWebBody),
    (l10n.castHelpStillNothingTitle, l10n.castHelpStillNothingBody),
  ];
  showAnchoredDialog<void>(
    context: context,
    width: 440,
    maxHeight: 640,
    builder: (context) {
      final theme = Theme.of(context);
      return LookAlertDialog(
        title: Text(l10n.castHelpTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (heading, body) in entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(heading, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.onSurface)),
                    Text(body),
                  ],
                ),
              ),
          ],
        ),
        actions: [
          LookDialogAction(
            label: l10n.castHelpGotIt,
            autofocus: true,
            onTap: () => Navigator.of(context).pop(),
          ),
        ],
      );
    },
  );
}
