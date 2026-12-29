import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/wrappers/players/audio_output.dart';
import 'package:chudder/wrappers/players/mpv_sound.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';
import 'package:chudder/screens/settings/language_preferences_dialog.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' show CastReceiverApplication;
import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_cast_protocol.dart';
import 'package:chudder/wrappers/players/cast/cast_media_link.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/services/default_player.dart';
import 'package:chudder/screens/settings/device_formats_dialog.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/widgets/come_to_front_setting.dart';
import 'package:chudder/screens/settings/widgets/default_player_setting.dart';
import 'package:chudder/screens/settings/settings_category.dart';
import 'package:chudder/routes/auto_router.gr.dart';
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
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/widgets/shared/fladder_slider.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/wrappers/pip_manager.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

/// mpv's names for the formats, with the names on a receiver's display.
/// mpv's buffer in megabytes: its default, and steps either side of it
/// for a machine short of memory or a slow, uneven connection.
const _bufferSizeChoices = [16, 32, 64, 128, 256];

/// How many episodes may play by themselves before "Are you still watching?".
const _stillWatchingEpisodeChoices = [2, 3, 4, 5, 6];

const _passthroughFormats = [
  ('ac3', 'Dolby Digital'),
  ('eac3', 'Dolby Digital Plus (Atmos)'),
  ('truehd', 'Dolby TrueHD (Atmos)'),
  ('dts', 'DTS'),
  ('dts-hd', 'DTS-HD Master Audio (DTS:X)'),
];

@RoutePage()
class PlayerSettingsPage extends ConsumerStatefulWidget {
  const PlayerSettingsPage({@QueryParam('category') this.category, super.key});

  /// The [SettingsCategory.id] of the subject open; the list of them without.
  final String? category;

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _PlayerSettingsPageState();
}

class _PlayerSettingsPageState extends ConsumerState<PlayerSettingsPage> {
  @override
  Widget build(BuildContext context) {
    // Night mode and dialogue boost read what the libmpv was found to carry.
    return ValueListenableBuilder(
      valueListenable: MpvAudioFilters.probed,
      builder: (context, _, _) => SettingsCategoriesPage(
        label: context.localized.settingsPlayerTitle,
        categories: buildPlayerSettingsCategories(context, ref),
        openId: widget.category,
        routeOf: (id) => PlayerSettingsRoute(category: id),
      ),
    );
  }
}

/// Which receiver app a Chromecast runs: Google's, handed the original files
/// by this app (an app setting), or one of Jellyfin's, saved in the Jellyfin
/// account and shared with jellyfin-web's "Google Cast version".
class _CastReceiverSetting extends ConsumerWidget {
  const _CastReceiverSetting();

  static String _describe(BuildContext context, CastReceiverApplication receiver) {
    final name = receiver.name ?? receiver.id ?? '';
    return switch (receiver.id) {
      'F007D354' => context.localized.castReceiverJellyfin(name),
      '6F511C87' => '$name — the newest fixes first, including subtitle files next to the video; may break',
      _ => name,
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offered = ref.watch(castReceiverApplicationsProvider).value ?? const <CastReceiverApplication>[];
    // Never without one of Jellyfin's, also while the server has not said:
    // there has to be a way back from Google's player.
    final receivers = offered.isNotEmpty
        ? offered
        : const [CastReceiverApplication(id: jellyfinReceiverAppId, name: 'Stable')];
    final picked = ref.watch(userProvider.select((user) => user?.userConfiguration?.castReceiverId));
    final currentId = ref.watch(castReceiverAppIdProvider);
    final current = receivers.firstWhereOrNull((receiver) => receiver.id == currentId);
    final original = currentId == googleReceiverAppId;
    final client = ref.read(clientSettingsProvider.notifier);

    void sayWhenRestartIsNeeded(String message) {
      if (ref.read(castProvider.notifier).receiverChangeNeedsRestart) FladderSnack.show(message);
    }

    return SettingsListTileEnum(
      label: Text(context.localized.castReceiverTitle),
      subLabel: Text(
        original
            ? context.localized.castReceiverOriginalFiles
            : (current == null ? currentId : _describe(context, current)),
      ),
      current: original ? context.localized.castReceiverOriginalFilesShort : (current?.name ?? currentId),
      itemBuilder: (context) => [
        ItemActionButton(
          label: Text(context.localized.castReceiverOriginalFiles),
          action: () {
            final l10n = context.localized;
            client.setCastOriginalFiles(true);
            sayWhenRestartIsNeeded(l10n.castReceiverRestart);
          },
        ),
        ...receivers.map(
          (receiver) => ItemActionButton(
            label: Text(_describe(context, receiver)),
            action: () async {
              final id = receiver.id;
              if (id == null || id == currentId) return;
              // Read before the wait: the menu that held this may be gone after it.
              final l10n = context.localized;
              client.setCastOriginalFiles(false);
              if (id == picked) {
                sayWhenRestartIsNeeded(l10n.castReceiverRestart);
                return;
              }
              final saved = await ref.read(userProvider.notifier).setCastReceiver(id);
              if (!saved) {
                FladderSnack.show(l10n.castReceiverSaveFailed);
              } else {
                sayWhenRestartIsNeeded(l10n.castReceiverRestart);
              }
            },
          ),
        ),
      ],
    );
  }
}

/// Opens what each player and cast device plays, and what to do about it.
class _DeviceFormatsSetting extends StatelessWidget {
  const _DeviceFormatsSetting();

  @override
  Widget build(BuildContext context) => SettingsListTile(
    label: Text(context.localized.deviceFormatsTitle),
    subLabel: Text(context.localized.deviceFormatsDesc),
    onTap: () => showDeviceFormats(context),
  );
}

/// The player page's subjects with their rows, split out so the settings
/// search can build and match them without the page being open.
List<SettingsCategory> buildPlayerSettingsCategories(BuildContext context, WidgetRef ref) {
  final videoSettings = ref.watch(videoPlayerSettingsProvider);
  final provider = ref.read(videoPlayerSettingsProvider.notifier);

  final connectionState = ref.watch(connectivityStatusProvider);

  final userSettings = ref.watch(userProvider.select((value) => value?.userSettings));

  final currentPlayer = videoSettings.wantedPlayer;
  final crossfadeSupported = videoSettings.canUseCrossfade;

  final drawsOnGpu = !kIsWeb && ref.watch(mpvDrawsOnGpuProvider);

  // What the player is made with, changed while one is open: it plays on.
  final playerOpen = ref.watch(playBackModel.select((value) => value != null));
  String onceReopened(String description) =>
      playerOpen ? '$description · ${context.localized.settingsPlayerOnceReopened}' : description;

  // Holding to speed up needs a hold: not on a television's remote. With no
  // touch gestures either, the group is left out rather than shown empty.
  final gestures = [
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
    if (SettingFields.speedBoost.appliesHere)
      SettingsWithDependents(
        show: videoSettings.enableSpeedBoost,
        parent: SettingsListTile(
          label: Text(context.localized.enableSpeedBoostTitle),
          subLabel: Text(context.localized.enableSpeedBoostDesc),
          onTap: () => provider.setEnableSpeedBoost(!videoSettings.enableSpeedBoost),
          trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.enableSpeedBoost),
        ),
        dependents: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(context.localized.speedBoostRateTitle, style: Theme.of(context).textTheme.titleMedium),
                if (context.localized.speedBoostRateDesc.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(context.localized.speedBoostRateDesc, style: Theme.of(context).textTheme.bodyMedium),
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
  ];

  final l10n = context.localized;
  return SettingsCategory.offered([
    SettingsCategory(
      id: 'video',
      icon: IconsaxPlusLinear.video_play,
      title: l10n.video(1),
      items: settingsListGroup(context, SettingsLabelDivider(label: l10n.video(1)), [
        // First: everything under it changes with the player chosen.
        if (PlayerOptions.available.length != 1)
          SettingsListTileEnum.choice<PlayerOptions?>(
            context,
            label: Text(context.localized.playerSettingsBackendTitle),
            subLabel: Text(onceReopened(context.localized.playerSettingsBackendDesc)),
            value: videoSettings.playerOptions,
            choices: [null, ...PlayerOptions.available],
            labelOf: (context, player) =>
                player?.label(context) ??
                "${context.localized.defaultLabel} (${PlayerOptions.platformDefaults.label(context)})",
            onChanged: (player) =>
                ref.read(videoPlayerSettingsProvider.notifier).state = videoSettings.copyWith(playerOptions: player),
          ),
        // Only the app's own player so far; the native one follows once
        // it is measured there too.
        // Both players: the native one switches the screen the same way.
        if (SettingFields.matchRefreshRate.appliesHere)
          SettingsListTile(
            label: Text(context.localized.matchRefreshRateTitle),
            subLabel: Text(context.localized.matchRefreshRateDesc),
            onTap: () => provider.setMatchRefreshRate(!videoSettings.matchRefreshRate),
            trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.matchRefreshRate),
          ),
        // Filling the screen and the scaling are the player's ⋯ menu's, where
        // the picture they change is in view.
        if (SettingFields.minimizedVideoAsWindow.appliesHere)
          SettingsListTile(
            label: Text(context.localized.settingsFloatingVideoTitle),
            subLabel: Text(context.localized.settingsFloatingVideoDesc),
            onTap: () => provider.setMinimizedVideoAsWindow(!videoSettings.minimizedVideoAsWindow),
            trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.minimizedVideoAsWindow),
          ),
        if (pipPlatformSupported && SettingFields.pictureInPicture.appliesHere)
          SettingsListTile(
            label: Text(context.localized.pictureInPictureAutoTitle),
            subLabel: Text(context.localized.pictureInPictureSubtitle),
            onTap: () => provider.setEnablePictureInPicture(!videoSettings.enablePictureInPicture),
            trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.enablePictureInPicture),
          ),
        if (pipPlatformSupported)
          SettingsListTile(
            label: Text(context.localized.settingsBackgroundVideoTitle),
            // Only a phone or a tablet has a screen lock to name; a television
            // is left for its home screen.
            subLabel: Text(
              DeviceCan.lockScreen
                  ? context.localized.settingsBackgroundVideoDescHandheld
                  : context.localized.settingsBackgroundVideoDesc,
            ),
            onTap: () => provider.setPlayVideoInBackground(!videoSettings.playVideoInBackground),
            trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.playVideoInBackground),
          ),
        SettingsListTileEnum.choice(
          context,
          label: _StatusIndicator(
            homeInternet: connectionState.homeInternet,
            label: Text(context.localized.homeStreamingQualityTitle),
          ),
          subLabel: Text(context.localized.homeStreamingQualityDesc),
          value: videoSettings.maxHomeBitrate,
          choices: Bitrate.values,
          labelOf: (context, bitrate) => bitrate.label(context),
          onChanged: (bitrate) =>
              ref.read(videoPlayerSettingsProvider.notifier).state = videoSettings.copyWith(maxHomeBitrate: bitrate),
        ),
        SettingsListTileEnum.choice(
          context,
          label: _StatusIndicator(
            homeInternet: !connectionState.homeInternet,
            label: Text(context.localized.internetStreamingQualityTitle),
          ),
          subLabel: Text(context.localized.internetStreamingQualityDesc),
          value: videoSettings.maxInternetBitrate,
          choices: Bitrate.values,
          labelOf: (context, bitrate) => bitrate.label(context),
          onChanged: (bitrate) => ref.read(videoPlayerSettingsProvider.notifier).state = videoSettings.copyWith(
            maxInternetBitrate: bitrate,
          ),
        ),
        SettingsListTile(
          label: Text(context.localized.adaptiveQualityTitle),
          subLabel: Text(context.localized.adaptiveQualityDesc),
          onTap: () => provider.setAdaptiveQuality(!videoSettings.adaptiveQuality),
          trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.adaptiveQuality),
        ),
        // Video files on this device opened with Chudder, where the system lets it.
        if (DefaultPlayer.way != null) const DefaultPlayerSetting(),
      ]),
    ),
    SettingsCategory(
      id: 'audio',
      icon: IconsaxPlusLinear.volume_high,
      title: l10n.audio(1),
      items: settingsListGroup(context, SettingsLabelDivider(label: l10n.audio(1)), [
        if (currentPlayer == PlayerOptions.libMPV && SettingFields.audioDevice.appliesHere) const _AudioOutputSetting(),
        if (currentPlayer == PlayerOptions.libMPV && passthroughSupported) ...[
          SettingsWithDependents(
            show: videoSettings.audioPassthrough,
            parent: SettingsListTile(
              label: Text(context.localized.audioPassthroughTitle),
              subLabel: Text(
                passthroughTakesDevice()
                    ? '${context.localized.audioPassthroughDesc} ${context.localized.audioPassthroughExclusive}'
                    : context.localized.audioPassthroughDesc,
              ),
              onTap: () => provider.setAudioPassthrough(!videoSettings.audioPassthrough),
              trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.audioPassthrough),
            ),
            dependents: [
              SettingsListTileEnum.choice(
                context,
                label: Text(context.localized.surroundVolumeTitle),
                subLabel: Text(videoSettings.surroundVolume.desc(context)),
                value: videoSettings.surroundVolume,
                choices: SurroundVolume.values,
                labelOf: (context, choice) => choice.label(context),
                onChanged: provider.setSurroundVolume,
              ),
              for (final (format, name) in _passthroughFormats)
                SettingsListTile(
                  label: Text(name),
                  onTap: () => provider.togglePassthroughFormat(format),
                  trailing: LookStateMark(
                    kind: LookMarkKind.toggle,
                    value: videoSettings.passthroughFormats.contains(format),
                  ),
                ),
            ],
          ),
        ],
        // Night mode: mpv's compressor where its libmpv has one, else the
        // Dolby tracks' own night profile, which every mpv has.
        if (currentPlayer == PlayerOptions.libMPV && !kIsWeb)
          SettingsListTile(
            label: Text(context.localized.nightModeTitle),
            subLabel: Text(
              [
                context.localized.nightModeDesc,
                if (!mpvAudioFilters().contains('acompressor')) context.localized.nightModeDolbyOnly,
              ].join(' · '),
            ),
            onTap: () => provider.setNightMode(!videoSettings.nightMode),
            trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.nightMode),
          ),
        if (currentPlayer == PlayerOptions.libMPV && mpvAudioFilters().contains('equalizer'))
          SettingsListTileEnum.choice(
            context,
            label: Text(context.localized.dialogueBoostTitle),
            subLabel: Text(context.localized.dialogueBoostDesc),
            value: videoSettings.dialogueBoost,
            choices: DialogueBoost.values,
            labelOf: (context, boost) => boost.label(context),
            onChanged: provider.setDialogueBoost,
          ),
        if (currentPlayer == PlayerOptions.libMPV && SettingFields.matchFilmLoudness.appliesHere)
          SettingsListTile(
            label: Text(context.localized.matchFilmLoudnessTitle),
            subLabel: Text(context.localized.matchFilmLoudnessDesc),
            onTap: () => provider.setMatchFilmLoudness(!videoSettings.matchFilmLoudness),
            trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.matchFilmLoudness),
          ),
        // Set in the player's audio menu; here what is saved, per output,
        // each a press away from none.
        if (currentPlayer == PlayerOptions.libMPV && !kIsWeb) ...[
          SettingsListTile(
            label: Text(context.localized.audioDelayTitle),
            subLabel: Text(context.localized.audioDelayDesc),
          ),
          for (final MapEntry(key: output, value: ms) in videoSettings.audioDelays.entries)
            SettingsListTile(
              label: Text(audioDelayOutputLabel(context, output)),
              subLabel: Text(audioDelayText(ms)),
              onTap: () => provider.setAudioDelay(output, 0),
              trailing: Text(context.localized.audioDelayReset),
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
                  child: Text(
                    [
                      context.localized.volumeLimitDesc,
                      if (passthroughSupported && videoSettings.audioPassthrough)
                        videoSettings.surroundVolume.boostDesc(context),
                    ].join(' '),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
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
        // mpv sets the gain; the browser that plays on the web cannot.
        if (SettingFields.replayGain.appliesHere)
          SettingsWithDependents(
            show: videoSettings.enableReplayGain,
            parent: SettingsListTile(
              label: Text(context.localized.playerSettingsReplayGainTitle),
              subLabel: Text(context.localized.playerSettingsReplayGainDesc),
              onTap: () => provider.setEnableReplayGain(!videoSettings.enableReplayGain),
              trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.enableReplayGain),
            ),
            dependents: [
              SettingsListTileEnum.choice(
                context,
                label: Text(context.localized.playerSettingsReplayGainLevelTitle),
                subLabel: Text(context.localized.playerSettingsReplayGainLevelDesc),
                value: videoSettings.replayGainVolumeLevel,
                choices: ReplayGainVolumeLevel.values,
                labelOf: (context, level) => level.label(context),
                onChanged: provider.setReplayGainVolumeLevel,
              ),
            ],
          ),
        if (currentPlayer == PlayerOptions.libMPV && crossfadeSupported)
          SettingsWithDependents(
            show: videoSettings.enableCrossfade,
            parent: SettingsListTile(
              label: Text(context.localized.settingsPlayerCrossfadeTitle),
              subLabel: Text(context.localized.settingsPlayerCrossfadeDesc),
              onTap: () => provider.setEnableCrossfade(!videoSettings.enableCrossfade),
              trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.enableCrossfade),
            ),
            dependents: [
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
                        Text('${videoSettings.crossfadeDurationMs} ms', style: Theme.of(context).textTheme.bodyLarge),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
      ]),
    ),
    SettingsCategory(
      id: 'segments',
      icon: IconsaxPlusLinear.forward,
      title: l10n.mediaSegmentActions,
      items: settingsListGroup(context, SettingsLabelDivider(label: l10n.mediaSegmentActions), [
        ...videoSettings.segmentSkipSettings.entries
            .sorted((a, b) => b.key.index.compareTo(a.key.index))
            .map(
              (entry) => SettingsListTileEnum.choice(
                context,
                label: Text(entry.key.label(context)),
                value: entry.value,
                choices: SegmentSkip.values,
                labelOf: (context, skip) => skip.label(context),
                onChanged: (skip) {
                  final newEntries = videoSettings.segmentSkipSettings.map(
                    (key, currentValue) => MapEntry(key, key == entry.key ? skip : currentValue),
                  );
                  ref.read(videoPlayerSettingsProvider.notifier).state = videoSettings.copyWith(
                    segmentSkipSettings: newEntries,
                  );
                },
              ),
            ),
      ]),
    ),
    SettingsCategory(
      id: 'tracks',
      icon: IconsaxPlusLinear.subtitle,
      title: l10n.playbackTrackSelection,
      items: settingsListGroup(context, SettingsLabelDivider(label: l10n.playbackTrackSelection), [
        SettingsListTile(
          label: Text(context.localized.languagePreferences),
          subLabel: Text(context.localized.languagePreferencesDesc),
          onTap: () => showLanguagePreferences(context),
          trailing: const Icon(IconsaxPlusLinear.arrow_right_3),
        ),
        SettingsListTileEnum.choice(
          context,
          label: Text(context.localized.subtitleTimingStepSetting),
          subLabel: Text(
            AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer
                ? context.localized.subtitleTimingStepSettingDescKeys(
                    videoSettings.currentShortcuts[VideoHotKeys.subtitlesEarlier]?.label ?? '',
                    videoSettings.currentShortcuts[VideoHotKeys.subtitlesLater]?.label ?? '',
                  )
                : context.localized.subtitleTimingStepSettingDesc,
          ),
          value: videoSettings.subtitleDelayStepMs,
          choices: const [50, 100, 250, 500],
          labelOf: (context, ms) => '${ms / 1000}',
          onChanged: ref.read(videoPlayerSettingsProvider.notifier).setSubtitleDelayStep,
        ),
      ]),
    ),
    SettingsCategory(
      id: 'controls',
      icon: IconsaxPlusLinear.keyboard,
      title: l10n.controls,
      items: [
        ...settingsListGroup(context, SettingsLabelDivider(label: context.localized.shortCuts), [
          if (userSettings != null)
            SettingsListTile(
              label: Text(context.localized.skipBackLength),
              trailing: IntInputField(
                suffix: context.localized.seconds(10),
                value: userSettings.skipBackDuration.inSeconds,
                // As it is typed: a length left without pressing Enter was
                // lost. The account writes it to the server once typing stops.
                onChanged: (value) {
                  if (value != null && value > 0) ref.read(userProvider.notifier).setBackwardSpeed(value);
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
                onChanged: (value) {
                  if (value != null && value > 0) ref.read(userProvider.notifier).setForwardSpeed(value);
                },
              ),
            ),
          // Not on a television, which has no keyboard to press them on.
          if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.touch && SettingFields.playerShortcuts.appliesHere)
            // Set as the rows around it are, not a heading of its own size.
            ExpansionTile(
              shape: const Border(),
              collapsedShape: const Border(),
              title: Text(context.localized.keyboardShortCuts, style: Theme.of(context).textTheme.titleMedium),
              children: VideoHotKeys.values
                  .where((entry) => entry.appliesHere)
                  .map(
                    (entry) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      child: Row(
                        children: [
                          Expanded(child: Text(entry.label(context), style: Theme.of(context).textTheme.titleMedium)),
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
        ]),
        if (gestures.isNotEmpty) ...[
          const SizedBox(height: 12),
          ...settingsListGroup(context, SettingsLabelDivider(label: context.localized.gestures), gestures),
        ],
      ],
    ),
    SettingsCategory(
      id: 'casting',
      icon: IconsaxPlusLinear.mirroring_screen,
      title: l10n.settingsCastingSection,
      items: settingsListGroup(context, SettingsLabelDivider(label: l10n.settingsCastingSection), [
        // Every device can be played on from another app; a television most
        // of all.
        SettingsListTile(
          label: Text(context.localized.allowRemoteControlTitle),
          subLabel: Text(context.localized.allowRemoteControlDesc),
          onTap: () => provider.setAllowRemoteControl(!videoSettings.allowRemoteControl),
          trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.allowRemoteControl),
        ),
        if (DeviceCan.comeToFront) const ComeToFrontSetting(),
        // Casting starts from a phone, a tablet or a computer: a television
        // is the screen things are cast to.
        if (DeviceCan.cast) const _CastReceiverSetting(),
        if (SettingFields.playerFormats.appliesHere) const _DeviceFormatsSetting(),
      ]),
    ),
    SettingsCategory(
      id: 'advanced',
      icon: IconsaxPlusLinear.setting_4,
      title: l10n.advanced,
      items: settingsListGroup(context, SettingsLabelDivider(label: l10n.advanced), [
        // The blur's only home now the player's ⋯ menu has let it go; shown
        // wherever the player can draw it - not on the web, and not on the
        // native player or over the video layer, which hand the app no
        // picture to blur.
        if (!kIsWeb &&
            currentPlayer != PlayerOptions.nativePlayer &&
            ref.watch(videoOutputPlanProvider).value?.layer == false)
          Column(
            children: [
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
            ],
          ),
        ...[
          if (currentPlayer == PlayerOptions.libMPV) SettingsLabelDivider(label: context.localized.video(1)),
          if (currentPlayer == PlayerOptions.libMPV) ...[
            // The browser decodes as it likes.
            if (SettingFields.hardwareDecoding.appliesHere)
              SettingsListTile(
                label: Text(context.localized.settingsPlayerVideoHWAccelTitle),
                subLabel: Text(onceReopened(context.localized.settingsPlayerVideoHWAccelDesc)),
                onTap: () => provider.setHardwareAccel(!videoSettings.hardwareAccel),
                trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.hardwareAccel),
              ),
            // Both work on mpv's own drawing, which a television handing the
            // frames straight to the screen does without.
            if (!kIsWeb && mpvDrawsPicture(videoSettings))
              SettingsListTile(
                label: Text(context.localized.settingsPlayerNativeLibassAccelTitle),
                subLabel: Text(onceReopened(context.localized.settingsPlayerNativeLibassAccelDesc)),
                onTap: () => provider.setUseLibass(!videoSettings.useLibass),
                trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.useLibass),
              ),
            if (drawsOnGpu)
              SettingsListTile(
                label: Text(context.localized.playerSettingsDebandingTitle),
                subLabel: Text(context.localized.playerSettingsDebandingDesc),
                onTap: () => provider.setDebanding(!videoSettings.debanding),
                trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.debanding),
              ),
            if (drawsOnGpu && SettingFields.upscaling.appliesHere)
              SettingsListTileEnum.choice(
                context,
                label: Text(context.localized.upscalingTitle),
                subLabel: Text(context.localized.upscalingDesc),
                value: videoSettings.upscaling,
                choices: VideoUpscaling.values,
                labelOf: (context, value) => value.label(context),
                onChanged: provider.setUpscaling,
              ),
            if (drawsOnGpu && SettingFields.hdrVideo.appliesHere && ref.watch(hdrSupportedProvider).value == true)
              SettingsListTile(
                label: Text(context.localized.hdrVideoTitle),
                subLabel: Text(context.localized.hdrVideoDesc),
                onTap: () => provider.setHdrVideo(!videoSettings.hdrVideo),
                trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.hdrVideo),
              ),
            if (drawsOnGpu && SettingFields.compatibilityRenderer.appliesHere)
              SettingsListTile(
                label: Text(context.localized.compatibilityRendererTitle),
                subLabel: Text(
                  defaultTargetPlatform == TargetPlatform.macOS
                      ? context.localized.compatibilityRendererMacDesc
                      : context.localized.compatibilityRendererDesc,
                ),
                onTap: () => provider.setCompatibilityRenderer(!videoSettings.compatibilityRenderer),
                trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.compatibilityRenderer),
              ),
          ],
          // Both players: mpv falls back to the processor, the native player
          // to the system's software decoders.
          if (SettingFields.softwareDecoding.appliesHere)
            SettingsListTile(
              label: Text(context.localized.settingsPlayerSoftwareDecodingTitle),
              subLabel: Text(context.localized.settingsPlayerSoftwareDecodingDesc),
              onTap: () => provider.setAllowSoftwareDecoding(!videoSettings.softwareDecodingAllowed),
              trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.softwareDecodingAllowed),
            ),
          if (currentPlayer == PlayerOptions.nativePlayer)
            SettingsListTile(
              label: Text(context.localized.mediaTunnelingTitle),
              subLabel: Text(onceReopened(context.localized.mediaTunnelingDesc)),
              onTap: () => provider.setMediaTunneling(!videoSettings.enableTunneling),
              trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.enableTunneling),
            ),
          // What the native player does while paused; the app's own
          // screensaver is under the look settings.
          if (currentPlayer == PlayerOptions.nativePlayer)
            SettingsListTileEnum.choice(
              context,
              label: Text(context.localized.playerSettingsScreensaverTitle),
              subLabel: Text(context.localized.playerSettingsScreensaverDesc),
              value: videoSettings.screensaver,
              choices: Screensaver.values,
              labelOf: (context, screensaver) => screensaver.label(context),
              onChanged: provider.setScreensaver,
            ),
          SettingsListTile(
            label: Text(context.localized.settingsPlayerCustomSubtitlesTitle),
            subLabel: Text(
              [
                context.localized.settingsPlayerCustomSubtitlesDesc,
                // mpv draws them then, in this look but not a styled track.
                if (currentPlayer == PlayerOptions.libMPV && libassDraws(videoSettings))
                  context.localized.subtitleLibassStyleNote,
              ].join(' · '),
            ),
            onTap: () {
              showTvDialog(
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
          if (currentPlayer == PlayerOptions.libMPV && SettingFields.bufferSize.appliesHere)
            SettingsListTileEnum.choice(
              context,
              label: Text(context.localized.settingsPlayerBufferSizeTitle),
              subLabel: Text(onceReopened(context.localized.settingsPlayerBufferSizeDesc)),
              value: videoSettings.bufferSize,
              choices: _bufferSizeChoices,
              labelOf: (context, megabytes) => '$megabytes MB',
              onChanged: provider.setBufferSize,
            ),
          Column(
            children: [
              SettingsListTileEnum.choice(
                context,
                label: Text(context.localized.settingsAutoNextTitle),
                subLabel: Text(context.localized.settingsAutoNextDesc),
                value: videoSettings.nextVideoType,
                choices: AutoNextType.values,
                labelOf: (context, next) => next.label(context),
                onChanged: (next) =>
                    ref.read(videoPlayerSettingsProvider.notifier).state = videoSettings.copyWith(nextVideoType: next),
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
          // Android's own player cannot ask (see AutoAdvanceGate).
          if (currentPlayer == PlayerOptions.libMPV)
            SettingsWithDependents(
              show: videoSettings.stillWatchingPrompt,
              parent: SettingsListTile(
                label: Text(context.localized.settingsStillWatchingTitle),
                subLabel: Text(context.localized.settingsStillWatchingDesc),
                onTap: () => provider.setStillWatchingPrompt(!videoSettings.stillWatchingPrompt),
                trailing: LookStateMark(kind: LookMarkKind.toggle, value: videoSettings.stillWatchingPrompt),
              ),
              dependents: [
                SettingsListTileEnum.choice(
                  context,
                  label: Text(context.localized.settingsStillWatchingEpisodesTitle),
                  value: videoSettings.stillWatchingEpisodes,
                  choices: _stillWatchingEpisodeChoices,
                  labelOf: (context, episodes) => '$episodes',
                  onChanged: provider.setStillWatchingEpisodes,
                ),
              ],
            ),
        ],
        if (SettingFields.orientation.appliesHere)
          SettingsListTile(
            label: Text(context.localized.playerSettingsOrientationTitle),
            subLabel: Text(context.localized.playerSettingsOrientationDesc),
            onTap: () => showOrientationOptions(context, ref),
          ),
      ]),
    ),
  ]);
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
            decoration: const BoxDecoration(color: Colors.greenAccent, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
        ],
        Flexible(child: label),
      ],
    );
  }
}

/// The sound device mpv plays on. mpv lists them; until a film has played
/// a quiet mpv is asked once, so the list is there the first time too.
class _AudioOutputSetting extends ConsumerStatefulWidget {
  const _AudioOutputSetting();

  @override
  ConsumerState<_AudioOutputSetting> createState() => _AudioOutputSettingState();
}

class _AudioOutputSettingState extends ConsumerState<_AudioOutputSetting> {
  @override
  void initState() {
    super.initState();
    AudioOutputs.probe();
  }

  @override
  Widget build(BuildContext context) {
    final chosen = ref.watch(videoPlayerSettingsProvider.select((value) => value.audioDevice));
    return ValueListenableBuilder(
      valueListenable: AudioOutputs.listed,
      builder: (context, listed, _) {
        final outputs = listed.isEmpty ? audioOutputChoices(const []) : listed;
        // A device chosen before and away now shows as automatic, which is
        // what plays; the choice is kept and shown again once it is back.
        final inUse = audioOutputToUse(chosen, outputs);
        final value = outputs.firstWhere((output) => output.name == inUse);
        return SettingsListTileEnum.choice(
          context,
          label: Text(context.localized.audioOutputTitle),
          subLabel: Text(context.localized.audioOutputDesc),
          value: value,
          choices: outputs,
          labelOf: audioOutputLabel,
          onChanged: (output) => ref.read(videoPlayerSettingsProvider.notifier).setAudioOutput(output.name),
        );
      },
    );
  }
}
