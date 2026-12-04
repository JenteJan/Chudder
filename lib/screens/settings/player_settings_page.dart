import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/wrappers/players/lib_mpv.dart';
import 'package:chudder/wrappers/players/android_video_surface.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/providers/settings/language_preferences_provider.dart';
import 'package:chudder/screens/settings/language_preferences_dialog.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' show CastReceiverApplication;
import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/settings_scaffold.dart';
import 'package:chudder/screens/settings/widgets/key_listener.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/screens/settings/widgets/settings_message_box.dart';
import 'package:chudder/screens/settings/widgets/subtitle_editor.dart';
import 'package:chudder/screens/shared/animated_fade_size.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/input_fields.dart';
import 'package:chudder/screens/video_player/components/video_player_options_sheet.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/util/box_fit_extension.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/fladder_slider.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/wrappers/pip_manager.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

/// mpv's names for the formats, with the names on a receiver's display.
const _passthroughFormats = [
  ('ac3', 'Dolby Digital'),
  ('eac3', 'Dolby Digital Plus (Atmos)'),
  ('truehd', 'Dolby TrueHD (Atmos)'),
  ('dts', 'DTS'),
  ('dts-hd', 'DTS-HD Master Audio (DTS:X)'),
];

@RoutePage()
class PlayerSettingsPage extends ConsumerStatefulWidget {
  const PlayerSettingsPage({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _PlayerSettingsPageState();
}

class _PlayerSettingsPageState extends ConsumerState<PlayerSettingsPage> {
  @override
  Widget build(BuildContext context) {
    return SettingsScaffold(
      label: context.localized.settingsPlayerTitle,
      items: buildPlayerSettingsItems(context, ref),
    );
  }
}

/// Which Jellyfin receiver app a Chromecast runs. Saved in the Jellyfin
/// account, shared with jellyfin-web's "Google Cast version".
class _CastReceiverSetting extends ConsumerWidget {
  const _CastReceiverSetting();

  static String _describe(CastReceiverApplication receiver) {
    final name = receiver.name ?? receiver.id ?? '';
    return switch (receiver.id) {
      'F007D354' => '$name — Jellyfin\'s released receiver',
      '6F511C87' => '$name — the newest fixes first, including subtitle files next to the video; may break',
      _ => name,
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final receivers = ref.watch(castReceiverApplicationsProvider).value ?? const <CastReceiverApplication>[];
    final currentId = ref.watch(castReceiverAppIdProvider);
    final current = receivers.firstWhereOrNull((receiver) => receiver.id == currentId);

    return SettingsListTileEnum(
      label: const Text('Chromecast receiver'),
      subLabel: Text(
        current == null ? currentId : _describe(current),
      ),
      current: current?.name ?? currentId,
      itemBuilder: (context) => receivers
          .map(
            (receiver) => ItemActionButton(
              label: Text(_describe(receiver)),
              action: () async {
                final id = receiver.id;
                if (id == null || id == currentId) return;
                final saved = await ref.read(userProvider.notifier).setCastReceiver(id);
                if (!saved) {
                  FladderSnack.show('Could not save the receiver on the server');
                } else if (ref.read(castProvider.notifier).receiverChangeNeedsRestart) {
                  FladderSnack.show('The new receiver is used after Chudder restarts');
                }
              },
            ),
          )
          .toList(),
    );
  }
}

/// The player settings rows, split out so the settings search can build and
/// match them without the page being open.
List<Widget> buildPlayerSettingsItems(BuildContext context, WidgetRef ref) {
  final videoSettings = ref.watch(videoPlayerSettingsProvider);
  final provider = ref.read(videoPlayerSettingsProvider.notifier);

  final connectionState = ref.watch(connectivityStatusProvider);

  final userSettings = ref.watch(userProvider.select((value) => value?.userSettings));

  final currentPlayer = videoSettings.wantedPlayer;
  final crossfadeSupported = videoSettings.canUseCrossfade;

  return [
    ...settingsListGroup(
      context,
      SettingsLabelDivider(label: context.localized.video(1)),
      [
        // First: everything under it changes with the player chosen.
        if (PlayerOptions.available.length != 1)
          SettingsListTileEnum(
            label: Text(context.localized.playerSettingsBackendTitle),
            subLabel: Text(context.localized.playerSettingsBackendDesc),
            current: videoSettings.playerOptions == null
                ? "${context.localized.defaultLabel} (${PlayerOptions.platformDefaults.label(context)})"
                : videoSettings.wantedPlayer.label(context),
            itemBuilder: (context) => [
              ItemActionButton(
                selected: videoSettings.playerOptions == null,
                label: Text("${context.localized.defaultLabel} (${PlayerOptions.platformDefaults.label(context)})"),
                action: () =>
                    ref.read(videoPlayerSettingsProvider.notifier).state = videoSettings.copyWith(playerOptions: null),
              ),
              ...PlayerOptions.available.map(
                (entry) => ItemActionButton(
                  selected: videoSettings.playerOptions == entry,
                  label: Text(entry.label(context)),
                  action: () => ref.read(videoPlayerSettingsProvider.notifier).state =
                      videoSettings.copyWith(playerOptions: entry),
                ),
              )
            ],
          ),
        // Only the app's own player so far; the native one follows once
        // it is measured there too.
        // Both players: the native one switches the screen the same way.
        if (!kIsWeb && leanBackMode && defaultTargetPlatform == TargetPlatform.android)
          SettingsListTile(
            label: Text(context.localized.matchRefreshRateTitle),
            subLabel: Text(context.localized.matchRefreshRateDesc),
            onTap: () => provider.setMatchRefreshRate(!videoSettings.matchRefreshRate),
            trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.matchRefreshRate),
          ),
        if (zeroCopyVideo && currentPlayer == PlayerOptions.libMPV) const _VideoUnderAppSetting(),
        if (!AdaptiveLayout.of(context).isDesktop && !kIsWeb && !leanBackMode)
          Column(
            children: [
              SettingsListTile(
                label: Text(context.localized.videoScalingFillScreenTitle),
                subLabel: Text(context.localized.videoScalingFillScreenDesc),
                onTap: () => provider.setFillScreen(!videoSettings.fillScreen),
                trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.fillScreen),
              ),
              AnimatedFadeSize(
                child: videoSettings.fillScreen
                    ? SettingsMessageBox(
                        context.localized.videoScalingFillScreenNotif,
                        messageType: MessageType.warning,
                      )
                    : Container(),
              ),
            ],
          ),
        SettingsListTile(
          label: const Text("Minimize video to a floating window"),
          subLabel: const Text(
            "Minimized video floats in a small window you can drag and resize, instead of the bottom player bar. "
            "Audio and casting always use the bar.",
          ),
          onTap: () => provider.setMinimizedVideoAsWindow(!videoSettings.minimizedVideoAsWindow),
          trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.minimizedVideoAsWindow),
        ),
        if (pipPlatformSupported)
          SettingsListTile(
            label: Text(context.localized.pictureInPictureAutoTitle),
            subLabel: Text(context.localized.pictureInPictureSubtitle),
            onTap: () => provider.setEnablePictureInPicture(!videoSettings.enablePictureInPicture),
            trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.enablePictureInPicture),
          ),
        if (pipPlatformSupported)
          SettingsListTile(
            label: const Text("Keep playing video in the background"),
            subLabel: const Text(
              "Off, a video pauses when you leave the app or lock the phone, so your progress stays where you "
              "stopped. On, the sound carries on with the media controls. Music always carries on.",
            ),
            onTap: () => provider.setPlayVideoInBackground(!videoSettings.playVideoInBackground),
            trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.playVideoInBackground),
          ),
        SettingsListTileEnum(
          label: Text(context.localized.videoScaling),
          current: videoSettings.videoFit.label(context),
          itemBuilder: (context) => BoxFit.values
              .map(
                (entry) => ItemActionButton(
                  label: Text(entry.label(context)),
                  action: () => ref.read(videoPlayerSettingsProvider.notifier).setFitType(entry),
                ),
              )
              .toList(),
        ),
        SettingsListTileEnum(
          label: _StatusIndicator(
            homeInternet: connectionState.homeInternet,
            label: Text(context.localized.homeStreamingQualityTitle),
          ),
          subLabel: Text(context.localized.homeStreamingQualityDesc),
          current: ref.watch(
            videoPlayerSettingsProvider.select((value) => value.maxHomeBitrate.label(context)),
          ),
          itemBuilder: (context) => Bitrate.values
              .map(
                (entry) => ItemActionButton(
                  label: Text(entry.label(context)),
                  action: () => ref.read(videoPlayerSettingsProvider.notifier).state =
                      videoSettings.copyWith(maxHomeBitrate: entry),
                ),
              )
              .toList(),
        ),
        SettingsListTileEnum(
          label: _StatusIndicator(
            homeInternet: !connectionState.homeInternet,
            label: Text(context.localized.internetStreamingQualityTitle),
          ),
          subLabel: Text(context.localized.internetStreamingQualityDesc),
          current: ref.watch(
            videoPlayerSettingsProvider.select((value) => value.maxInternetBitrate.label(context)),
          ),
          itemBuilder: (context) => Bitrate.values
              .map(
                (entry) => ItemActionButton(
                  label: Text(entry.label(context)),
                  action: () => ref.read(videoPlayerSettingsProvider.notifier).state =
                      videoSettings.copyWith(maxInternetBitrate: entry),
                ),
              )
              .toList(),
        ),
      ],
    ),
    const SizedBox(height: 12),
    ...settingsListGroup(context, SettingsLabelDivider(label: context.localized.mediaSegmentActions), [
      ...videoSettings.segmentSkipSettings.entries.sorted((a, b) => b.key.index.compareTo(a.key.index)).map(
            (entry) => SettingsListTileEnum(
              label: Text(entry.key.label(context)),
              current: entry.value.label(context),
              itemBuilder: (context) => SegmentSkip.values
                  .map(
                    (value) => ItemActionButton(
                      label: Text(value.label(context)),
                      action: () {
                        final newEntries = videoSettings.segmentSkipSettings
                            .map((key, currentValue) => MapEntry(key, key == entry.key ? value : currentValue));
                        ref.read(videoPlayerSettingsProvider.notifier).state =
                            videoSettings.copyWith(segmentSkipSettings: newEntries);
                      },
                    ),
                  )
                  .toList(),
            ),
          ),
    ]),
    const SizedBox(height: 12),
    ...settingsListGroup(
      context,
      SettingsLabelDivider(label: context.localized.shortCuts),
      [
        if (userSettings != null)
          SettingsListTile(
            label: Text(context.localized.skipBackLength),
            trailing: IntInputField(
              suffix: context.localized.seconds(10),
              value: userSettings.skipBackDuration.inSeconds,
              onSubmitted: (value) {
                if (value != null) {
                  ref.read(userProvider.notifier).setBackwardSpeed(value);
                }
              },
            ),
          ),
        // Both lengths are the account's: with no user settings yet (the
        // server did not answer) there is nothing to show or set.
        if (userSettings != null)
          SettingsListTile(
            label: Text(context.localized.skipForwardLength),
            trailing: IntInputField(
              suffix: context.localized.seconds(10),
              value: userSettings.skipForwardDuration.inSeconds,
              onSubmitted: (value) {
                if (value != null) {
                  ref.read(userProvider.notifier).setForwardSpeed(value);
                }
              },
            ),
          ),
        if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.touch)
          // Set as the rows around it are, not a heading of its own size.
          ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            title: Text(
              context.localized.keyboardShortCuts,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            children: VideoHotKeys.values
                .map(
                  (entry) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            entry.label(context),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        Flexible(
                          child: KeyCombinationWidget(
                            currentKey: videoSettings.hotKeys[entry],
                            defaultKey: videoSettings.defaultShortCuts[entry]!,
                            onChanged: (value) =>
                                ref.read(videoPlayerSettingsProvider.notifier).setShortcuts(MapEntry(entry, value)),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
      ],
    ),
    const SizedBox(height: 12),
    ...settingsListGroup(
      context,
      SettingsLabelDivider(label: context.localized.gestures),
      [
        if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.touch) ...[
          SettingsListTile(
            label: Text(context.localized.enableDoubleTapSeekTitle),
            subLabel: Text(context.localized.enableDoubleTapSeekDesc),
            onTap: () => provider.setEnableDoubleTapSeek(!videoSettings.enableDoubleTapSeek),
            trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.enableDoubleTapSeek),
          ),
          SettingsListTile(
            label: Text(context.localized.enableEdgeGesturesTitle),
            subLabel: Text(context.localized.enableEdgeGesturesDesc),
            onTap: () => provider.setEnableEdgeGestures(!videoSettings.enableEdgeGestures),
            trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.enableEdgeGestures),
          ),
        ],
        SettingsListTile(
          label: Text(context.localized.enableSpeedBoostTitle),
          subLabel: Text(context.localized.enableSpeedBoostDesc),
          onTap: () => provider.setEnableSpeedBoost(!videoSettings.enableSpeedBoost),
          trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.enableSpeedBoost),
        ),
        if (videoSettings.enableSpeedBoost)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.localized.speedBoostRateTitle,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (context.localized.speedBoostRateDesc.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      context.localized.speedBoostRateDesc,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: FladderSlider(
                        min: 0.25,
                        max: 3.0,
                        value: videoSettings.speedBoostRate,
                        divisions: 55,
                        onChanged: (value) => provider.setSpeedBoostRate(value),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      "${videoSettings.speedBoostRate.toStringAsFixed(2)}x",
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    ),
    const SizedBox(height: 12),
    ...settingsListGroup(
      context,
      SettingsLabelDivider(label: context.localized.playbackTrackSelection),
      [
        SettingsListTile(
          label: Text(context.localized.languagePreferences),
          subLabel: Text(context.localized.languagePreferencesDesc),
          onTap: () => showLanguagePreferences(context),
          trailing: const Icon(IconsaxPlusLinear.arrow_right_3),
        ),
        SettingsListTile(
          label: Text(context.localized.languageAskToRemember),
          subLabel: Text(context.localized.languageAskToRememberDesc),
          onTap: () => ref
              .read(languagePreferencesProvider.notifier)
              .setAskToRemember(!ref.read(languagePreferencesProvider).askToRemember),
          trailing: LookStateMark(kind: LookMarkKind.toggle, value: ref.watch(languagePreferencesProvider.select((value) => value.askToRemember))),
        ),
        SettingsListTile(
          label: Text(context.localized.rememberAudioSelections),
          subLabel: Text(context.localized.rememberAudioSelectionsDesc),
          onTap: () => ref.read(userProvider.notifier).setRememberAudioSelections(),
          trailing: LookStateMark(kind: LookMarkKind.toggle, value: ref.watch(userProvider.select(
              (value) => value?.userConfiguration?.rememberAudioSelections ?? true,
            ))),
        ),
        SettingsListTile(
          label: Text(context.localized.rememberSubtitleSelections),
          subLabel: Text(context.localized.rememberSubtitleSelectionsDesc),
          onTap: () => ref.read(userProvider.notifier).setRememberSubtitleSelections(),
          trailing: LookStateMark(kind: LookMarkKind.toggle, value: ref.watch(userProvider.select(
              (value) => value?.userConfiguration?.rememberSubtitleSelections ?? true,
            ))),
        ),
        SettingsListTile(
          label: Text(context.localized.subtitleTimingStepSetting),
          subLabel: Text(AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer
              ? context.localized.subtitleTimingStepSettingDescKeys(
                  videoSettings.currentShortcuts[VideoHotKeys.subtitlesEarlier]?.label ?? '',
                  videoSettings.currentShortcuts[VideoHotKeys.subtitlesLater]?.label ?? '',
                )
              : context.localized.subtitleTimingStepSettingDesc),
          trailing: LookChoiceChips<int>(
            spacing: 6,
            options: {for (final ms in const [50, 100, 250, 500]) ms: '${ms / 1000}'},
            selected: videoSettings.subtitleDelayStepMs,
            onSelected: (ms) => ref.read(videoPlayerSettingsProvider.notifier).setSubtitleDelayStep(ms),
          ),
        ),
      ],
    ),
    const SizedBox(height: 12),
    ...settingsListGroup(
      context,
      const SettingsLabelDivider(label: 'Casting'),
      const [_CastReceiverSetting()],
    ),
    const SizedBox(height: 12),
    ...settingsListGroup(
      context,
      SettingsLabelDivider(label: context.localized.advanced),
      [
        // The blur's only home now the player's ⋯ menu has let it go; shown
        // wherever the player can draw it - not on the web, and not on the
        // native player, which hands the app no picture to blur.
        if (!kIsWeb && currentPlayer != PlayerOptions.nativePlayer)
          Column(children: [
            SettingsListTileCheckbox(
              label: Text(context.localized.playerSettingsAmbientBlurTitle),
              subLabel: Text(context.localized.playerSettingsAmbientBlurDesc),
              value: videoSettings.ambientBlur,
              onChanged: (value) => ref.read(videoPlayerSettingsProvider.notifier).setAmbientBlur(value == true),
            ),
            AnimatedFadeSize(
              child: videoSettings.ambientBlur
                  ? SettingsMessageBox(
                      context.localized.playerSettingsAmbientBlurDescWarning,
                      messageType: MessageType.warning,
                    )
                  : const SizedBox.shrink(),
            ),
          ]),
        ...[
          if (currentPlayer == PlayerOptions.libMPV) SettingsLabelDivider(label: context.localized.video(1)),
          if (currentPlayer == PlayerOptions.libMPV) ...[
            SettingsListTile(
              label: Text(context.localized.settingsPlayerVideoHWAccelTitle),
              subLabel: Text(context.localized.settingsPlayerVideoHWAccelDesc),
              onTap: () => provider.setHardwareAccel(!videoSettings.hardwareAccel),
              trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.hardwareAccel),
            ),
            if (!kIsWeb)
              SettingsListTile(
                label: Text(context.localized.settingsPlayerNativeLibassAccelTitle),
                subLabel: Text(context.localized.settingsPlayerNativeLibassAccelDesc),
                onTap: () => provider.setUseLibass(!videoSettings.useLibass),
                trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.useLibass),
              ),
            if (!kIsWeb)
              SettingsListTile(
                label: Text(context.localized.playerSettingsDebandingTitle),
                subLabel: Text(context.localized.playerSettingsDebandingDesc),
                onTap: () => provider.setDebanding(!videoSettings.debanding),
                trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.debanding),
              ),
          ],
          if (currentPlayer == PlayerOptions.nativePlayer)
            SettingsListTile(
              label: Text(context.localized.mediaTunnelingTitle),
              subLabel: Text(context.localized.mediaTunnelingDesc),
              onTap: () => provider.setMediaTunneling(!videoSettings.enableTunneling),
              trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.enableTunneling),
            ),
          // What the native player does while paused; the app's own
          // screensaver is under the look settings.
          if (currentPlayer == PlayerOptions.nativePlayer)
            SettingsListTileEnum(
              label: Text(context.localized.playerSettingsScreensaverTitle),
              subLabel: Text(context.localized.playerSettingsScreensaverDesc),
              current: videoSettings.screensaver.label(context),
              itemBuilder: (context) => Screensaver.values
                  .map(
                    (entry) => ItemActionButton(
                      label: Text(entry.label(context)),
                      action: () => provider.setScreensaver(entry),
                    ),
                  )
                  .toList(),
            ),
          SettingsListTile(
            label: Text(context.localized.settingsPlayerCustomSubtitlesTitle),
            subLabel: Text(context.localized.settingsPlayerCustomSubtitlesDesc),
            onTap: () {
              showDialog(
                context: context,
                barrierDismissible: true,
                useSafeArea: false,
                builder: (context) => const SubtitleEditor(),
              );
            },
          ),
          if (currentPlayer == PlayerOptions.libMPV)
            SettingsListTile(
              label: Text(context.localized.settingsPlayerPlayPauseFadeTitle),
              subLabel: Text(context.localized.settingsPlayerPlayPauseFadeDesc),
              onTap: () => provider.setEnablePlayPauseFade(!videoSettings.enablePlayPauseFade),
              trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.enablePlayPauseFade),
            ),
          if (currentPlayer == PlayerOptions.libMPV)
            SettingsListTile(
              label: Text(context.localized.settingsPlayerBufferSizeTitle),
              subLabel: Text(context.localized.settingsPlayerBufferSizeDesc),
              trailing: IntInputField(
                suffix: 'MB',
                value: videoSettings.bufferSize,
                onSubmitted: (value) {
                  if (value != null) {
                    provider.setBufferSize(value);
                  }
                },
              ),
            ),
          Column(
            children: [
              SettingsListTileEnum(
                label: Text(context.localized.settingsAutoNextTitle),
                subLabel: Text(context.localized.settingsAutoNextDesc),
                current: ref.watch(
                  videoPlayerSettingsProvider.select(
                    (value) => value.nextVideoType.label(context),
                  ),
                ),
                itemBuilder: (context) => AutoNextType.values
                    .map(
                      (entry) => ItemActionButton(
                        label: Text(entry.label(context)),
                        action: () => ref.read(videoPlayerSettingsProvider.notifier).state =
                            videoSettings.copyWith(nextVideoType: entry),
                      ),
                    )
                    .toList(),
              ),
              AnimatedFadeSize(
                child: switch (ref.watch(videoPlayerSettingsProvider.select((value) => value.nextVideoType))) {
                  AutoNextType.smart => SettingsMessageBox(AutoNextType.smart.desc(context)),
                  AutoNextType.static => SettingsMessageBox(AutoNextType.static.desc(context)),
                  _ => const SizedBox.shrink(),
                },
              ),
            ],
          ),
          SettingsListTile(
            label: Text(context.localized.settingsRecommendNextTitle),
            subLabel: Text(context.localized.settingsRecommendNextDesc),
            onTap: () => provider.setRecommendNextItem(!videoSettings.recommendNextItem),
            trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.recommendNextItem),
          ),
          if (currentPlayer == PlayerOptions.libMPV) SettingsLabelDivider(label: context.localized.audio(1)),
          if (currentPlayer == PlayerOptions.libMPV && passthroughSupported) ...[
            SettingsListTile(
              label: Text(context.localized.audioPassthroughTitle),
              subLabel: Text(context.localized.audioPassthroughDesc),
              onTap: () => provider.setAudioPassthrough(!videoSettings.audioPassthrough),
              trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.audioPassthrough),
            ),
            if (videoSettings.audioPassthrough)
              for (final (format, name) in _passthroughFormats)
                SettingsListTile(
                  label: Text(name),
                  subLabel: defaultTargetPlatform == TargetPlatform.windows && (format == 'truehd' || format == 'dts-hd')
                      ? Text(context.localized.audioPassthroughExclusive)
                      : null,
                  onTap: () => provider.togglePassthroughFormat(format),
                  trailing: LookStateMark(
                    kind: LookMarkKind.toggle,
                    value: videoSettings.passthroughFormats.contains(format),
                  ),
                ),
          ],
          if (currentPlayer == PlayerOptions.libMPV && VideoPlayerSettingsModel.volumeBoostSupported)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.localized.volumeLimitTitle, style: Theme.of(context).textTheme.titleMedium),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(context.localized.volumeLimitDesc, style: Theme.of(context).textTheme.bodyMedium),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: FladderSlider(
                          min: 100,
                          max: VideoPlayerSettingsModel.boostedVolumeMax,
                          value: videoSettings.maxVolume,
                          divisions: 10,
                          onChanged: (value) => provider.setVolumeLimit(value),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text("${videoSettings.maxVolume.round()}%", style: Theme.of(context).textTheme.bodyLarge),
                    ],
                  ),
                ],
              ),
            ),
          SettingsListTile(
            label: Text(context.localized.playerSettingsReplayGainTitle),
            subLabel: Text(context.localized.playerSettingsReplayGainDesc),
            onTap: () => provider.setEnableReplayGain(!videoSettings.enableReplayGain),
            trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.enableReplayGain),
          ),
          if (videoSettings.enableReplayGain)
            SettingsListTileEnum(
              label: Text(context.localized.playerSettingsReplayGainLevelTitle),
              subLabel: Text(context.localized.playerSettingsReplayGainLevelDesc),
              current: videoSettings.replayGainVolumeLevel.label(context),
              itemBuilder: (context) => ReplayGainVolumeLevel.values
                  .map(
                    (entry) => ItemActionButton(
                      label: Text(entry.label(context)),
                      action: () => provider.setReplayGainVolumeLevel(entry),
                    ),
                  )
                  .toList(),
            ),
          if (currentPlayer == PlayerOptions.libMPV && crossfadeSupported)
            SettingsListTile(
              label: Text(context.localized.settingsPlayerCrossfadeTitle),
              subLabel: Text(context.localized.settingsPlayerCrossfadeDesc),
              onTap: () => provider.setEnableCrossfade(!videoSettings.enableCrossfade),
              trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.enableCrossfade),
            ),
          if (currentPlayer == PlayerOptions.libMPV && crossfadeSupported && videoSettings.enableCrossfade)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.localized.settingsPlayerCrossfadeDurationTitle,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      context.localized.settingsPlayerCrossfadeDurationDesc,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: FladderSlider(
                          min: 200,
                          max: 3000,
                          value: videoSettings.crossfadeDurationMs.toDouble(),
                          divisions: 28,
                          onChanged: (value) => provider.setCrossfadeDurationMs(value.round()),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        '${videoSettings.crossfadeDurationMs} ms',
                        style: Theme.of(context).textTheme.bodyLarge,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          if (currentPlayer == PlayerOptions.libMDK)
            SettingsListTile(
              label: Text(context.localized.advancedVideoOptionsTitle),
              subLabel: Text(context.localized.advancedVideoOptionsDesc),
              onTap: () {
                provider.setEnableAdvancedVideoOptions(!videoSettings.enableAdvancedVideoOptions);
                ref.read(videoPlayerProvider.notifier).init();
              },
              trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.enableAdvancedVideoOptions),
            ),
        ],
        if (!AdaptiveLayout.of(context).isDesktop && !kIsWeb && !ref.read(argumentsStateProvider).htpcMode)
          SettingsListTile(
            label: Text(context.localized.playerSettingsOrientationTitle),
            subLabel: Text(context.localized.playerSettingsOrientationDesc),
            onTap: () => showOrientationOptions(context, ref),
          ),
      ],
    ),
  ];
}

class _StatusIndicator extends StatelessWidget {
  final bool homeInternet;
  final Widget label;
  const _StatusIndicator({required this.homeInternet, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (homeInternet) ...[
          Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
              color: Colors.greenAccent,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
        ],
        Flexible(child: label),
      ],
    );
  }
}

/// The picture in its own layer under the app (see AndroidVideoSurface):
/// asked for here, in effect from the next start.
class _VideoUnderAppSetting extends StatefulWidget {
  const _VideoUnderAppSetting();

  @override
  State<_VideoUnderAppSetting> createState() => _VideoUnderAppSettingState();
}

class _VideoUnderAppSettingState extends State<_VideoUnderAppSetting> {
  bool? _enabled;
  bool _active = false;

  @override
  void initState() {
    super.initState();
    () async {
      final enabled = await AndroidVideoSurface.enabled();
      final active = await AndroidVideoSurface.active();
      if (!mounted) return;
      setState(() {
        _enabled = enabled;
        _active = active;
      });
    }();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _enabled ?? false;
    return SettingsListTile(
      label: Text(context.localized.videoUnderAppTitle),
      subLabel: Text(enabled != _active ? context.localized.videoUnderAppRestart : context.localized.videoUnderAppDesc),
      onTap: () async {
        await AndroidVideoSurface.setEnabled(!enabled);
        if (mounted) setState(() => _enabled = !enabled);
      },
      trailing: LookStateMark(kind: LookMarkKind.toggle, value: enabled),
    );
  }
}
