import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:chudder/providers/every_copy.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';
import 'package:chudder/models/subtitles/subtitle_text_tools.dart';
import 'package:chudder/providers/subtitles/local_subtitles_provider.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/screens/video_player/components/cast_still.dart';
import 'package:flutter/services.dart';

import 'package:collection/collection.dart';
import 'package:logging/logging.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/offline_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/cultures_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_file_actions.dart';
import 'package:chudder/providers/subtitles/subtitle_finder_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/track_selection.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/providers/seek_undo_provider.dart';
import 'package:chudder/screens/collections/add_to_collection.dart';
import 'package:chudder/screens/metadata/info_screen.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/subtitles/subtitle_finder.dart';
import 'package:chudder/screens/syncing/downloaded_item_view.dart';
import 'package:chudder/screens/subtitles/subtitle_timing_tile.dart';
import 'package:chudder/screens/subtitles/subtitle_track_actions.dart';
import 'package:chudder/screens/playlists/add_to_playlists.dart';
import 'package:chudder/screens/video_player/components/player_option_glyphs.dart';
import 'package:chudder/screens/video_player/components/player_option_labels.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/sleep_timer_ui.dart';
import 'package:chudder/screens/video_player/components/subtitle_fixes.dart';
import 'package:chudder/screens/video_player/components/video_playback_information.dart';
import 'package:chudder/screens/video_player/components/video_player_chapters.dart';
import 'package:chudder/screens/video_player/components/video_player_episodes.dart';
import 'package:chudder/screens/video_player/components/video_player_quality_controls.dart';
import 'package:chudder/screens/video_player/components/remember_languages_prompt.dart';
import 'package:chudder/screens/video_player/components/sound_controls.dart';
import 'package:chudder/screens/video_player/components/video_player_queue.dart';
import 'package:chudder/screens/video_player/components/video_subtitle_controls.dart';
import 'package:chudder/screens/video_player/components/video_volume_slider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/models/playback/picture_size.dart';
import 'package:chudder/providers/picture_size_provider.dart';
import 'package:chudder/screens/video_player/components/picture_size_view.dart';
import 'package:chudder/util/device_orientation_extension.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/map_bool_helper.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/util/subtitle_names.dart';
import 'package:chudder/widgets/shared/fladder_slider.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_menu_button.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/wrappers/players/audio_output.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart' show mpvDrawsOnGpu;
import 'package:chudder/wrappers/players/mpv_deinterlace.dart';
import 'package:chudder/wrappers/players/mpv_renderer.dart';
import 'package:chudder/wrappers/players/mpv_scaling.dart';
import 'package:chudder/wrappers/players/upscaling_guard.dart';
import 'package:chudder/wrappers/players/display_hdr.dart';
import 'package:chudder/routes/opened_from_player.dart';

/// The player's ⋯ menu (spec "The ⋯ menu"): a grid of the settings that have
/// a value - subtitles, audio, quality, speed, scale, rotation on a phone -
/// then debanding, then what there is to do.
///
/// [anchorKey] is the ⋯ button, for the menu right above it on a desk; the
/// pickers the grid opens stand there too, the grid being gone by then.
/// [showVolume] when the bar has shed its volume for want of room: it is a
/// row here instead. [shed] are the other controls a narrow bar dropped -
/// previous/next, the skips, full screen - each a row
/// here, so nothing the bar lets go of is out of reach.
Future<void> showVideoPlayerOptions(
  BuildContext context, {
  GlobalKey? anchorKey,
  bool showVolume = false,
  List<PlayerShedAction> shed = const [],
}) {
  final item = ProviderScope.containerOf(context, listen: false).read(playBackModel)?.item;
  return showPlayerChoice(
    context,
    title: item?.name ?? '',
    subtitle: _itemLine(context, item),
    anchorKey: anchorKey,
    menuWidth: 420,
    // A small still of what plays, as in the design.
    headerLeading: switch (castStill(item)) {
      final ImageData still => ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(width: 72, height: 40, child: FladderImage(image: still, fit: BoxFit.cover)),
        ),
      null => null,
    },
    builder: (_) => VideoOptions(
      showVolume: showVolume,
      shed: shed,
      hostContext: context,
      anchorKey: anchorKey,
    ),
  );
}

/// A control the bar had no room for, offered as a row in the menu instead.
typedef PlayerShedAction = ({Widget icon, String label, VoidCallback onTap});

/// "Series · S1 - E8" for an episode, the year or the like for the rest.
String _itemLine(BuildContext context, ItemBaseModel? item) {
  if (item == null) return '';
  if (item is EpisodeModel) {
    return [
      item.seriesName,
      item.seasonEpisodeLabel(context.localized),
    ].nonNulls.where((part) => part.isNotEmpty).join(' · ');
  }
  return item.subTextShort(context.localized) ?? '';
}

/// The screen turns by itself (every orientation allowed) - the default.
bool _rotatesFreely(Set<DeviceOrientation>? allowed) =>
    allowed == null || allowed.isEmpty || allowed.length == DeviceOrientation.values.length;

class VideoOptions extends ConsumerStatefulWidget {
  /// For the list, when the caller scrolls it itself.
  final ScrollController? controller;
  final bool showVolume;
  final List<PlayerShedAction> shed;

  /// The player's context the menu was opened from. The menu closes before
  /// a picker opens, and the picker is opened from here so it keeps the
  /// player's theme and the remember-languages question has a place to stand.
  final BuildContext? hostContext;
  final GlobalKey? anchorKey;

  const VideoOptions({
    this.controller,
    this.showVolume = false,
    this.shed = const [],
    this.hostContext,
    this.anchorKey,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _VideoOptionsState();
}

class _VideoOptionsState extends ConsumerState<VideoOptions> {
  bool _debandHelp = false;

  /// Whether this machine can show HDR video at all ([DisplayHdr.supported]).
  /// The HDR rows are offered here only.
  bool get _hdrHere =>
      SettingFields.hdrVideo.appliesHere && ref.watch(hdrSupportedProvider).value == true;

  @override
  void initState() {
    super.initState();
    // The display's HDR is only asked while an HDR video plays; an SDR one
    // left it unasked, and the reason under the HDR rows said the display
    // was not in HDR when it was. Asked afresh as the sheet opens.
    if (SettingFields.hdrVideo.appliesHere) unawaited(DisplayHdr.displayHdr());
  }

  /// The Download row's lookup, asked once per item rather than on every
  /// rebuild of the sheet.
  ({String id, Future<SyncedItem?> synced})? _syncLookup;

  Future<SyncedItem?> _syncedItem(String id) {
    final lookup = _syncLookup;
    if (lookup != null && lookup.id == id) return lookup.synced;
    final synced = ref.read(syncProvider.notifier).getSyncedItem(id);
    _syncLookup = (id: id, synced: synced);
    return synced;
  }

  /// Closes the menu, and the player behind it, for [item]'s page.
  void _openPage(ItemBaseModel item) {
    Navigator.of(context).pop();
    item.openFromPlayer(context);
  }

  /// Closes the menu and opens [open] in its place.
  void _then(void Function(BuildContext host) open) {
    final host = widget.hostContext;
    Navigator.of(context).pop();
    open(host != null && host.mounted ? host : context);
  }

  void _toggleRotation(Set<DeviceOrientation>? allowed) {
    final notifier = ref.read(videoPlayerSettingsProvider.notifier);
    if (!_rotatesFreely(allowed)) {
      notifier.toggleOrientation(null);
      return;
    }
    // Locked the way it is held now; the two sides of either way stay
    // allowed, as a phone's own lock does.
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    notifier.toggleOrientation(
      portrait ? {DeviceOrientation.portraitUp} : {DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight},
    );
  }

  /// Marks or unmarks what is playing. The answer can come after the menu
  /// has closed, so it goes through the app's container; and it only touches
  /// the playing model if that is still the same item - and one that holds
  /// its item (a channel's item is its programme's, rebuilt as the guide
  /// moves on, and was cleared outright here before).
  Future<void> _toggleFavourite(ItemBaseModel currentItem) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final response = await container
        .read(userProvider.notifier)
        .setAsFavorite(!(currentItem.userData.isFavourite == true), currentItem.id);
    final userData = response?.body;
    if (userData == null) return;
    container.read(playBackModel.notifier).update((state) {
      if (state == null || state.item.id != currentItem.id) return state;
      final item = state.item.copyWith(userData: userData);
      return switch (state) {
        DirectPlaybackModel value => value.copyWith(item: item),
        TranscodePlaybackModel value => value.copyWith(item: item),
        OfflinePlaybackModel value => value.copyWith(item: item),
        _ => state,
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final localized = context.localized;
    final layout = AdaptiveLayout.of(context);
    final currentItem = ref.watchEveryCopy(playBackModel, (value) => value?.item);
    final playbackModel = ref.watch(playBackModel);
    final videoSettings = ref.watch(videoPlayerSettingsProvider);
    final cultures = ref.watch(culturesProvider);
    final streams = ref.watch(playBackModel.select((value) => value?.mediaStreams));
    final bitRateOptions = ref.watch(playBackModel.select((value) => value?.bitRateOptions));
    final chapters = ref.watch(playBackModel.select((value) => value?.chapters));
    final hasEpisodes = ref.watch(playBackModel.select(canBrowseEpisodes));
    final hasQueue = ref.watch(playBackModel.select(canShowPlayerQueue));
    final speed = ref.watch(playbackRateProvider);
    final player = ref.watch(videoPlayerProvider);
    final anchorKey = widget.anchorKey;

    final sub = player.shownSubtitle(streams?.currentSubStream);
    final audio = streams?.currentAudioStream;
    final quality = bitRateOptions?.enabledFirst.keys.firstOrNull;
    // Turning the screen means something on a phone or tablet only, as the
    // setting itself says (Settings > Player gates it the same).
    // Not on a television, whatever is in hand; a phone with a game pad
    // still turns.
    final showRotation = !layout.isDesktop && !kIsWeb && !AdaptiveLayout.televisionOf(context);
    final allowed = videoSettings.allowedOrientations;

    final picture = PictureNow.watch(context, ref);
    final pictureShown = picture.choice.shownAs(picture.video);

    final tiles = <Widget>[
      PlayerQuickTile(
        icon: const PlayerOptionGlyph(PlayerOptionIcon.subtitles),
        value: trackLanguage(context, sub, cultures),
        label: localized.subtitles,
        changed: sub != null && sub.index != -1,
        // A remote starts at the top of the menu; a pointer has no need of a
        // selection drawn on it.
        autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
        onTap: () => _then((host) => showSubSelection(host, anchorKey: anchorKey)),
      ),
      PlayerQuickTile(
        icon: const PlayerOptionGlyph(PlayerOptionIcon.audio),
        value: trackLanguage(context, audio, cultures),
        label: localized.audio(1),
        // Off its default: another track than the one the file marks.
        changed: audio != null && !audio.isDefault && (streams?.audioStreams.any((a) => a.isDefault) ?? false),
        onTap: () => _then((host) => showAudioSelection(host, anchorKey: anchorKey)),
      ),
      if (bitRateOptions?.isNotEmpty == true && player.takesQuality)
        PlayerQuickTile(
          icon: const PlayerOptionGlyph(PlayerOptionIcon.quality),
          value: quality == null ? '' : qualityLabel(context, quality),
          label: localized.qualityOptionsTitle,
          caption: localized.playerTileQuality,
          changed: quality != null && quality.bitRate != null && quality.bitRate! > 0,
          onTap: () => _then((host) => openQualityOptions(host, anchorKey: anchorKey)),
        ),
      if (player.playbackRateSupported)
        PlayerQuickTile(
          icon: const PlayerOptionGlyph(PlayerOptionIcon.speed),
          value: speedLabel(speed),
          label: localized.speed,
          changed: speed != 1,
          onTap: () => _then((host) => showSpeedPicker(host, anchorKey: anchorKey)),
        ),
      // How this device draws the picture: a television has its own way.
      if (!player.isCasting)
        PlayerQuickTile(
          icon: PlayerOptionGlyph(PlayerOptionIcon.forPicture(pictureShown)),
          value: pictureShown.shortLabel(context),
          label: localized.pictureSizeTitle,
          changed: pictureShown != PictureSize.platformDefault,
          onTap: () => _then((host) => showPictureSizePicker(host, anchorKey: anchorKey)),
        ),
      if (showRotation)
        // Pressed it locks or frees the turning; held, it opens the choice
        // of every way round, as the menu had it before - over the menu,
        // which it saves through.
        _HoldTo(
          onHold: () => showOrientationOptions(context, ref),
          child: PlayerQuickTile(
            icon: PlayerOptionGlyph(_rotatesFreely(allowed) ? PlayerOptionIcon.rotate : PlayerOptionIcon.rotateLocked),
            value: _rotatesFreely(allowed) ? localized.playerRotationAuto : localized.playerRotationLocked,
            label: localized.playerRotation,
            changed: !_rotatesFreely(allowed),
            onTap: () => _toggleRotation(allowed),
          ),
        ),
    ];

    final grid = LayoutBuilder(
      builder: (context, constraints) {
        // Five in one row on a desk, three to a row on a phone.
        final columns = showRotation || constraints.maxWidth < 380 ? 3 : tiles.length.clamp(1, 5);
        return Column(
          spacing: 8,
          children: [
            for (var start = 0; start < tiles.length; start += columns)
              Row(
                spacing: 8,
                children: [
                  for (var i = start; i < start + columns; i++)
                    Expanded(child: i < tiles.length ? tiles[i] : const SizedBox.shrink()),
                ],
              ),
          ],
        );
      },
    );

    // mpv draws the picture itself; the other players and a cast device
    // leave it as the decoder gives it.
    // Not where a television hands the frames straight to the screen.
    final showDebanding = !kIsWeb &&
        videoSettings.wantedPlayer == PlayerOptions.libMPV &&
        !player.isCasting &&
        mpvDrawsOnGpu(videoSettings);
    // Measured on Windows only (see mpvScalingOptions).
    final showUpscaling = showDebanding && SettingFields.upscaling.appliesHere;
    final upscalingSubject = ref.watch(upscalingSubjectProvider);

    final playbackSummary = playbackModel == null
        ? null
        : [
            playbackModel.labelWhileCasting(context, player.castTranscoding),
            // The version being played, as the player's tag names it.
            playbackModel.playingStreams?.qualityLabel,
          ].nonNulls.where((part) => part.isNotEmpty).join(' · ');

    return ListView(
      // Every row built, not only those in sight: the chosen one is where
      // a remote's selection starts, however far down the list it is.
      scrollCacheExtent: const ScrollCacheExtent.pixels(100000),
      key: const Key("mainPage"),
      shrinkWrap: true,
      controller: widget.controller,
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
      children: [
        _StartsTheList(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: grid)),
        const SizedBox(height: 8),
        // On a phone or tablet, where the picture may be; how it is scaled is
        // the picture size's. The film's glow round the picture is set once, in
        // the player settings.
        if (SettingFields.cameraArea.appliesHere && !player.isCasting)
          _SwitchRow(
            icon: PlayerOptionIcon.camera,
            title: localized.cameraAreaTitle,
            subtitle: localized.cameraAreaDesc,
            value: videoSettings.cameraArea,
            onChanged: (value) => ref.read(videoPlayerSettingsProvider.notifier).setCameraArea(value),
            beside: showDebanding ? const SizedBox(width: _besideSlot) : null,
          ),
        if (showDebanding) ...[
          _SwitchRow(
            icon: PlayerOptionIcon.deband,
            title: localized.playerSettingsDebandingTitle,
            value: videoSettings.debanding,
            onChanged: (value) => ref.read(videoPlayerSettingsProvider.notifier).setDebanding(value),
            // A bare info button of its own beside the row. The other switch
            // rows keep its room empty, so every switch shares one edge.
            beside: LookIconButton(
              tooltip: localized.playerDebandingHelpLabel,
              onTap: () => setState(() => _debandHelp = !_debandHelp),
              selected: _debandHelp,
              icon: const Icon(IconsaxPlusLinear.info_circle, size: 20),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            alignment: Alignment.topCenter,
            child: !_debandHelp
                ? const SizedBox(width: double.infinity)
                : Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(20, 2, 20, 8),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      localized.playerDebandingHelp,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        height: 1.45,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
          ),
        ],
        // Only on a film with interlaced frames: for one wrongly marked so.
        if (showDebanding && defaultTargetPlatform == TargetPlatform.windows)
          ValueListenableBuilder(
            valueListenable: interlacedFilm,
            builder: (context, film, _) => !film.interlaced
                ? const SizedBox.shrink()
                : _SwitchRow(
                    icon: PlayerOptionIcon.deinterlace,
                    title: localized.deinterlaceTitle,
                    value: film.deinterlace,
                    onChanged: (value) =>
                        interlacedFilm.value = interlacedFilm.value.copyWith(deinterlace: value),
                    beside: const SizedBox(width: _besideSlot),
                  ),
          ),
        if (showUpscaling) ...[
          ValueListenableBuilder(
            valueListenable: upscalingHeldAt,
            builder: (context, held, _) => LookActionRow(
              leading: const PlayerOptionGlyph(PlayerOptionIcon.upscale),
              title: localized.upscalingTitle,
              subtitle: held == null ? null : localized.upscalingHeld(held.label(context)),
              value: videoSettings.upscaling.label(context),
              onTap: () => _then((host) => _showUpscalingPicker(host, anchorKey: anchorKey)),
            ),
          ),
          if (videoSettings.upscaling == VideoUpscaling.best)
            LookActionRow(
              leading: const PlayerOptionGlyph(PlayerOptionIcon.upscaleSubject),
              title: localized.upscalingContentTitle,
              value: upscalingContentLabel(context, upscalingSubject, upscalingSubject.choice),
              onTap: () => _then((host) => _showUpscalingContentPicker(host, anchorKey: anchorKey)),
            ),
        ],
        if (widget.showVolume && !ref.watch(volumeFixedProvider))
          _SliderRow(
            icon: PlayerOptionIcon.volume,
            label: localized.playerVolume,
            child: const VideoVolumeSlider(stretch: true),
          ),
        for (final action in widget.shed)
          LookActionRow(
            leading: action.icon,
            title: action.label,
            onTap: () {
              Navigator.of(context).pop();
              action.onTap();
            },
          ),
        if (hasEpisodes)
          LookActionRow(
            leading: const PlayerGlyph.episodes(size: 20),
            title: localized.episode(2),
            onTap: () {
              Navigator.of(context).pop();
              showPlayerEpisodes(context, ref);
            },
          ),
        if (hasQueue)
          LookActionRow(
            leading: const PlayerGlyph.queue(size: 20),
            title: localized.queue,
            onTap: () {
              Navigator.of(context).pop();
              showPlayerQueue(context, ref);
            },
          ),
        if (chapters?.isNotEmpty == true)
          LookActionRow(
            leading: const PlayerOptionGlyph(PlayerOptionIcon.chapters),
            title: localized.chapter(2),
            onTap: () => _then((host) => showChapterPicker(host)),
          ),
        SleepTimerRow(onTap: () => _then((host) => showSleepTimerPicker(host, anchorKey: anchorKey))),
        // On a computer that can show HDR at all, always: greyed out, with
        // the reason under them, while they can do nothing - an SDR video, a
        // display not in HDR, HDR switched off. Hidden, they read as gone.
        // Greyed out they are no stops for the remote, as every row here
        // with nothing to do. Not while casting: the picture is not on this
        // screen, and "this video is not HDR" was no reason.
        if (!player.isCasting) ListenableBuilder(
          listenable: Listenable.merge([DisplayHdr.available, DisplayHdr.active, DisplayHdr.display]),
          builder: (context, _) {
            final hdr = PlayerHdrRows.of(
              context,
              supported: _hdrHere,
              brightens: DisplayHdr.brightens,
              available: DisplayHdr.available.value && mpvRendererInUse.value != 'sw',
              active: DisplayHdr.active.value,
              display: DisplayHdr.display.value,
              switchedOn: videoSettings.hdrVideo,
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hdr.showSwitch)
                  _SwitchRow(
                    icon: PlayerOptionIcon.hdr,
                    title: localized.hdrVideoTitle,
                    subtitle: hdr.switchReason,
                    value: videoSettings.hdrVideo,
                    onChanged: !hdr.switchEnabled
                        ? null
                        : (value) => ref.read(videoPlayerSettingsProvider.notifier).setHdrVideo(value),
                    beside: showDebanding ? const SizedBox(width: _besideSlot) : null,
                  ),
                if (hdr.showBrightness)
                  LookActionRow(
                    leading: const PlayerOptionGlyph(PlayerOptionIcon.hdr),
                    title: localized.hdrBrightnessTitle,
                    subtitle: hdr.brightnessReason,
                    value: videoSettings.hdrBrightness.label(context),
                    onTap: !hdr.brightnessEnabled
                        ? null
                        : () => _then((host) => _showHdrBrightnessPicker(host, anchorKey: anchorKey)),
                  ),
              ],
            );
          },
        ),
        if (currentItem != null) ...[
          if (currentItem is EpisodeModel)
            LookActionRow(
              leading: const PlayerOptionGlyph(PlayerOptionIcon.show),
              title: localized.openShow,
              onTap: () => _openPage(currentItem.parentBaseModel),
            ),
          LookActionRow(
            leading: const PlayerOptionGlyph(PlayerOptionIcon.info),
            title: localized.showDetails,
            onTap: () => _openPage(currentItem),
          ),
          LookActionRow(
            leading: const Icon(IconsaxPlusLinear.document_text),
            title: localized.info,
            onTap: () => _then((host) => showInfoScreen(host, currentItem)),
          ),
          LookActionRow(
            leading: const PlayerOptionGlyph(PlayerOptionIcon.heart),
            title: currentItem.userData.isFavourite == true ? localized.removeAsFavorite : localized.addAsFavorite,
            onTap: () => _toggleFavourite(currentItem),
          ),
          // As in the item's own menu: download it, or what is downloaded.
          if (!kIsWeb &&
              DeviceCan.download &&
              currentItem.syncAble &&
              (currentItem.canDownload ?? false) &&
              (ref.watch(userProvider.select((value) => value?.canDownload)) ?? false))
            FutureBuilder(
              future: _syncedItem(currentItem.id),
              builder: (context, snapshot) {
                final synced = snapshot.data;
                return LookActionRow(
                  leading: const Icon(IconsaxPlusLinear.import, size: 20),
                  title: synced != null ? localized.syncDetails : localized.sync,
                  // Not before the lookup has said whether it is downloaded:
                  // a tap then would start a second download of it.
                  onTap: snapshot.connectionState != ConnectionState.done ? null : () => _then((host) async {
                    if (synced != null) {
                      await showSyncItemDetails(host, synced, ref);
                    } else {
                      await ref.read(syncProvider.notifier).addSyncItem(host, currentItem);
                    }
                  }),
                );
              },
            ),
          if (currentItem.type != FladderItemType.playlist)
            LookActionRow(
              leading: const PlayerOptionGlyph(PlayerOptionIcon.playlist),
              title: localized.addToPlaylist,
              onTap: () async {
                await addItemToPlaylist(context, [currentItem]);
                if (context.mounted) context.refreshData();
              },
            ),
          if (currentItem.type != FladderItemType.boxset)
            LookActionRow(
              leading: const PlayerOptionGlyph(PlayerOptionIcon.collection),
              title: localized.addToCollection,
              onTap: () async {
                await addItemToCollection(context, [currentItem]);
                if (context.mounted) context.refreshData();
              },
            ),
        ],
        if (playbackModel != null)
          LookActionRow(
            leading: const PlayerOptionGlyph(PlayerOptionIcon.stats),
            title: localized.playerPlaybackInformation,
            value: playbackSummary,
            onTap: () => _then((host) => showVideoPlaybackInformation(host)),
          ),
      ],
    );
  }
}

/// The room a row's [LookActionRow.beside] takes: the debanding row's info
/// button, kept empty on the other switch rows so the switches line up.
const double _besideSlot = 40;

/// What the player's two HDR rows - the HDR switch and HDR brightness - show,
/// and why they are greyed out when they are.
///
/// On a machine that can show HDR at all ([supported], DisplayHdr.supported)
/// both are always there, so they do not come and go with the
/// film: greyed out with the reason under them while they can do nothing.
/// Elsewhere only what does something shows - the brightness of a picture
/// already in HDR - as before.
class PlayerHdrRows {
  const PlayerHdrRows._({
    required this.showSwitch,
    required this.switchEnabled,
    required this.showBrightness,
    required this.brightnessEnabled,
    this.switchReason,
    this.brightnessReason,
  });

  final bool showSwitch;
  final bool switchEnabled;
  final String? switchReason;
  final bool showBrightness;
  final bool brightnessEnabled;
  final String? brightnessReason;

  /// [brightens]: the HDR brightness setting does something here
  /// (DisplayHdr.brightens).
  /// [available]: an HDR video on a display that shows HDR
  /// (DisplayHdr.available). [active]: the picture is in HDR now
  /// (DisplayHdr.active). [display]: the window's display shows HDR.
  /// [switchedOn]: the HDR setting.
  static PlayerHdrRows of(
    BuildContext context, {
    required bool supported,
    required bool brightens,
    required bool available,
    required bool active,
    required bool display,
    required bool switchedOn,
  }) {
    final localized = context.localized;
    // Not possible: the display first, the one a person can change.
    final why = display ? localized.hdrUnavailableVideo : localized.hdrUnavailableDisplay;
    return PlayerHdrRows._(
      showSwitch: supported || available,
      switchEnabled: available,
      switchReason: available ? null : why,
      showBrightness: brightens && (supported || active),
      brightnessEnabled: active,
      // Possible but not on: switched off here, or on its way on.
      brightnessReason: active
          ? null
          : !available
              ? why
              : !switchedOn
                  ? localized.hdrBrightnessSwitchedOff
                  : null,
    );
  }
}

/// A setting that is on or off: the row is the stop and OK flips it; the
/// switch only shows the state, at the row's own height (Material's 48 tap
/// target made the switch rows taller than the rows round them).
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.beside,
  });

  final PlayerOptionIcon icon;
  final String title;
  final bool value;

  /// Null greys the row out: nothing to switch.
  final ValueChanged<bool>? onChanged;

  /// Under the title: why it is greyed out.
  final String? subtitle;

  /// See [LookActionRow.beside]; [_besideSlot] of room keeps the switches in
  /// line with the debanding row's.
  final Widget? beside;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    return LookActionRow(
      leading: PlayerOptionGlyph(icon),
      title: title,
      subtitle: subtitle,
      onTap: onChanged == null ? null : () => onChanged(!value),
      trailing: Switch(value: value, onChanged: onChanged, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
      beside: beside,
    );
  }
}

/// The top of a list: a remote coming back up to it brings the list back to
/// its start. Scrolled only as far as the control itself, its focus mark was
/// cut off by the top of the menu.
class _StartsTheList extends StatelessWidget {
  const _StartsTheList({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (focused) {
      if (!focused) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        final position = Scrollable.maybeOf(context)?.position;
        if (position == null || position.pixels <= position.minScrollExtent) return;
        position.animateTo(
          position.minScrollExtent,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
        );
      });
    },
    child: child,
  );
}

/// A row holding a slider of its own (brightness, volume): the slider is the
/// stop, not the row.
class _SliderRow extends StatelessWidget {
  const _SliderRow({required this.icon, required this.label, required this.child});

  final PlayerOptionIcon icon;
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      // In line with the rows round it: the icon in the slot theirs is in,
      // the end where their marks end, and as tall as they are.
      padding: EdgeInsets.fromLTRB(
        LookRowMetrics.inset.left + LookRowMetrics.padding.left,
        LookRowMetrics.inset.top,
        LookRowMetrics.inset.right,
        LookRowMetrics.inset.bottom,
      ),
      child: Row(
        spacing: LookRowMetrics.gap,
        children: [
          SizedBox(
            width: LookRowMetrics.leadingWidth,
            height: LookRowMetrics.minHeight + LookRowMetrics.padding.vertical,
            child: Center(
              child: PlayerOptionGlyph(icon, size: LookRowMetrics.iconSize, color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          // One line, as every row's title is: "Screen brightness" broke in two
          // in the fixed 100 it had.
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 100, maxWidth: 150),
            child: Text(label, style: theme.textTheme.bodyLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// A long press - or OK held on a remote - on [child] does [onHold], for a
/// control whose own button has no long press: the rotation tile opens its
/// choice of ways round.
class _HoldTo extends StatefulWidget {
  const _HoldTo({required this.onHold, required this.child});

  final VoidCallback onHold;
  final Widget child;

  @override
  State<_HoldTo> createState() => _HoldToState();
}

class _HoldToState extends State<_HoldTo> {
  Timer? _timer;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!acceptKeys.contains(event.logicalKey)) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      _timer?.cancel();
      // As long as FocusButton waits before it calls a press a hold.
      _timer = Timer(const Duration(milliseconds: 500), () {
        _timer = null;
        if (mounted) widget.onHold();
      });
    } else if (event is KeyUpEvent) {
      _timer?.cancel();
      _timer = null;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: GestureDetector(onLongPress: widget.onHold, child: widget.child),
    );
  }
}

/// Opens a picker of the player's: [showPlayerChoice] with the rows in a
/// list that scrolls when it runs long.
Future<void> _showPicker(
  BuildContext context, {
  required String title,
  String? subtitle,
  GlobalKey? anchorKey,
  List<Widget> headerActions = const [],
  required WidgetBuilder builder,
}) {
  return showPlayerChoice(
    context,
    title: title,
    subtitle: subtitle,
    anchorKey: anchorKey,
    headerActions: headerActions,
    builder: builder,
  );
}

/// Closes the picker [context] is in, once the choice has taken. Not when
/// something else has come up over it meanwhile.
void _closeChoice(BuildContext context, ModalRoute<dynamic>? route) {
  if (route == null || !route.isActive) return;
  if (route.isCurrent) {
    route.navigator?.pop();
  } else {
    route.navigator?.removeRoute(route);
  }
}

/// Puts a subtitle file from this device on the film: for everyone, through
/// the server, where this account may add subtitles and wants to; otherwise
/// kept on this device and played from there. Switched on once it is in.
Future<void> _addSubtitleFile(BuildContext context, WidgetRef ref, PlaybackModel playbackModel) async {
  final localized = context.localized;
  final container = ProviderScope.containerOf(context, listen: false);
  final picker = ModalRoute.of(context);
  // Before the file dialog: the row that was pressed, for the question after.
  final anchor = SurfaceAnchor.current;
  final picked = await FilePicker.pickFile(
    dialogTitle: localized.subtitleFromFile,
    type: FileType.custom,
    allowedExtensions: const ['srt', 'vtt', 'ass', 'ssa'],
  );
  if (picked == null) return;
  final name = picked.name;
  final format = subtitleTextFormatOf(p.extension(name));
  final bytes = await picked.readAsBytes();
  if (format == null) {
    FladderSnack.show(localized.subtitleFromFileUnreadable);
    return;
  }
  final text = decodeSubtitleBytes(bytes);
  final language = guessSubtitleLanguage(name, container.read(culturesProvider));
  final forced = RegExp(r'[._ -]forced[._ -]', caseSensitive: false).hasMatch(name);
  final hearingImpaired = RegExp(r'[._ -](sdh|hi|cc)[._ -]', caseSensitive: false).hasMatch(name);

  var everyone = false;
  if (canManageSubtitles(container.read(userProvider)) && context.mounted) {
    final choice = await showAnchoredDialog<bool>(
      context: context,
      anchor: anchor,
      builder: (dialogContext) => LookAlertDialog(
        title: Text(localized.subtitleFromFileWho),
        content: Text(name),
        actions: [
          LookDialogAction.cancel(
            label: localized.subtitleFromFileThisDevice,
            onTap: () => Navigator.of(dialogContext).pop(false),
          ),
          LookDialogAction(
            label: localized.subtitleFromFileEveryone,
            autofocus: true,
            onTap: () => Navigator.of(dialogContext).pop(true),
          ),
        ],
      ),
    );
    if (choice == null) return;
    everyone = choice;
  }
  if (picker != null) _closeChoice(context, picker);

  final itemId = playbackModel.item.id;
  final sourceId = playbackModel.mediaStreams?.currentVersionStream?.id ?? itemId;
  final notice = FladderSnack.progress(localized.subtitleFinderPhaseAdding);
  try {
    String? path;
    if (everyone) {
      final stream = await container.read(subtitleFixServiceProvider).upload(
            itemId: itemId,
            mediaSourceId: sourceId,
            text: text,
            format: format,
            language: language,
            forced: forced,
            hearingImpaired: hearingImpaired,
          );
      path = stream?.path;
      markSubtitlesChanged(container.read(subtitleChangeProvider.notifier), itemId, playbackModel.item.parentId);
    } else {
      final kept = await container.read(localSubtitlesProvider.notifier).add(
            sourceId: sourceId,
            text: text,
            format: switch (format) {
              SubtitleTextFormat.srt => 'srt',
              SubtitleTextFormat.vtt => 'vtt',
              SubtitleTextFormat.ass => 'ass',
            },
            label: p.basenameWithoutExtension(name),
            language: language,
            forced: forced,
            hearingImpaired: hearingImpaired,
          );
      path = kept.path;
    }
    final current = container.read(playBackModel);
    if (current != null) {
      await container.read(playbackModelHelper).refreshSubtitleStreams(
            current,
            attempts: everyone ? 3 : 1,
            retryDelay: const Duration(milliseconds: 1200),
          );
    }
    final added = container.read(playBackModel)?.subStreams?.firstWhereOrNull((s) => path != null && s.path == path);
    if (added != null) await _selectSubtitle(container.read, added);
    notice.done(everyone ? localized.subtitleFromFileAddedEveryone : localized.subtitleFromFileAdded);
  } catch (error) {
    notice.done(localized.subtitleFixFailed('$error'), duration: const Duration(seconds: 8));
  }
}

/// Takes away a subtitle kept on this device: off first if it is playing.
Future<void> _removeLocalSubtitle(
  ProviderContainer container,
  AppLocalizations localized,
  SubStreamModel subModel,
) async {
  final store = container.read(localSubtitlesProvider.notifier);
  final kept = store.byIndex(subModel.index);
  if (kept == null) return;
  final playing = container.read(playBackModel)?.mediaStreams?.defaultSubStreamIndex == subModel.index;
  if (playing) await _selectSubtitle(container.read, SubStreamModel.no());
  await store.remove(kept);
  final current = container.read(playBackModel);
  final streams = current?.mediaStreams?.subStreams;
  if (current != null && streams != null) {
    container.read(playBackModel.notifier).update(
          (state) => current.replaceSubtitles(streams.where((s) => s.index != subModel.index).toList()),
        );
  }
  FladderSnack.show(localized.subtitleLocalRemoved);
}

/// Takes a subtitle file away mid-watch. The dialog works out who can do
/// it (Jellyfin for an admin, Bazarr for a file it knows) and does it; this
/// switches the track off if it was playing, and waits for the server's new
/// numbering before trusting the list again.
Future<void> _removeSubtitle(
  BuildContext context,
  WidgetRef ref,
  PlaybackModel playbackModel,
  SubStreamModel subModel,
) async {
  final localized = context.localized;
  // What comes after the dialog - the undo, the late answer, a retry - can
  // come after this menu is gone; it works on the app's own container, not
  // on the menu's ref, which throws once the menu is unmounted.
  final container = ProviderScope.containerOf(context, listen: false);
  final name = subModel.fileName.isNotEmpty ? subModel.fileName : subModel.displayTitle;
  final choice = await confirmRemoveSubtitle(
    context,
    ref,
    itemId: playbackModel.item.id,
    mediaSourceId: playbackModel.mediaStreams?.currentVersionStream?.id,
    index: subModel.index,
    path: subModel.path,
    label: name,
  );
  if (choice == null) return;
  await _scheduleSubtitleRemoval(container, ref, localized, playbackModel, subModel, choice, name);
}

Future<void> _scheduleSubtitleRemoval(
  ProviderContainer container,
  WidgetRef ref,
  AppLocalizations localized,
  PlaybackModel playbackModel,
  SubStreamModel subModel,
  ({SubtitleRemoval plan, bool block}) choice,
  String name,
) async {
  final read = container.read;
  final wasOn = await _hideSubtitle(read, subModel);
  final relisted = await scheduleSubtitleRemoval(
    ref,
    choice,
    name: shortSubtitleName(name),
    localized: localized,
    onUndone: () => _restoreSubtitle(read, playbackModel.item.id, subModel, turnOn: wasOn),
    onRetry: () => _scheduleSubtitleRemoval(container, ref, localized, playbackModel, subModel, choice, name),
  );
  if (relisted == null) return;
  _subtitleLog.info('Removed subtitle index=${subModel.index} "$name" of item=${playbackModel.item.id}');
  await _awaitSubtitleGone(read, playbackModel.item.id, subModel, relisted: relisted);
}

/// Takes the row away at once and switches the track off if it was the one
/// playing. Resolves with whether it was.
Future<bool> _hideSubtitle(ProviderReader read, SubStreamModel subModel) async {
  final playing = read(playBackModel);
  if (playing == null) return false;
  _markChanged(read, playing);
  final wasOn = playing.mediaStreams?.defaultSubStreamIndex == subModel.index;
  read(playBackModel.notifier).update((state) => state?.removeSubtitle(subModel.index));
  if (wasOn) {
    final current = read(playBackModel) ?? playing;
    final deselected = await current.setSubtitle(SubStreamModel.no(), read(videoPlayerProvider));
    if (deselected != null) read(playBackModel.notifier).update((_) => deselected);
  }
  return wasOn;
}

/// Puts an undone row back where it was - nothing was deleted, so its
/// number still holds - and the track on again if it was playing.
Future<void> _restoreSubtitle(ProviderReader read, String itemId, SubStreamModel subModel, {required bool turnOn}) async {
  final latest = read(playBackModel);
  final listed = latest?.mediaStreams?.subStreams;
  if (latest == null || listed == null || latest.item.id != itemId) return;
  if (listed.any((sub) => sub.index == subModel.index)) return;
  final at = listed.indexWhere((sub) => sub.index > subModel.index);
  final restored = [...listed]..insert(at == -1 ? listed.length : at, subModel);
  read(playBackModel.notifier).update((_) => latest.replaceSubtitles(restored));
  if (turnOn) await _selectSubtitle(read, subModel);
}

/// The server's own numbering once its refresh lands. The refresh
/// renumbers the external subtitles that are left, so until then the other
/// rows carry old numbers - removal finds its file by path, so that cannot
/// take the wrong one.
Future<void> _awaitSubtitleGone(ProviderReader read, String itemId, SubStreamModel subModel, {required bool relisted}) async {
  final current = read(playBackModel);
  // Playback may have moved on to another item inside the undo window.
  if (current == null || current.item.id != itemId) return;
  _markChanged(read, current);
  if (!relisted) return;
  await read(playbackModelHelper).awaitSubtitleDeletion(current, subModel.index, deletedPath: subModel.path);
}

/// The subtitle tracks to choose from; a different language chosen for a
/// show, collection or playlist is offered to be remembered once it closes.
/// [anchorKey] is the button it came from, for the menu above it on a desk.
Future<void> showSubSelection(BuildContext context, {GlobalKey? anchorKey}) => offerToRememberLanguages(
  context,
  () => _showSubSelectionDialog(context, anchorKey: anchorKey),
  anchorKey: anchorKey,
);

Future<void> _showSubSelectionDialog(BuildContext context, {GlobalKey? anchorKey}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final current = container.read(playBackModel)?.mediaStreams?.currentSubStream;
  return _showPicker(
    context,
    title: context.localized.subtitles,
    subtitle: trackLanguage(context, current, container.read(culturesProvider)),
    anchorKey: anchorKey,
    headerActions: [
      Consumer(
        builder: (context, ref, _) {
          final playbackModel = ref.watch(playBackModel);
          if (playbackModel == null || playbackModel is OfflinePlaybackModel) return const SizedBox.shrink();
          return PlayerIconButton(
            tooltip: context.localized.refreshSubtitles,
            overMedia: false,
            onPressed: () => _refreshSubtitles(context, ref, playbackModel),
            icon: const Icon(IconsaxPlusLinear.refresh),
          );
        },
      ),
      Consumer(
        builder: (context, ref, _) {
          final player = ref.watch(videoPlayerProvider);
          if (player.backend != PlayerOptions.libMPV) {
            return const SizedBox.shrink();
          }
          return PlayerIconButton(
            tooltip: context.localized.subtitleConfiguration,
            overMedia: false,
            onPressed: () {
              Navigator.pop(context);
              showSubtitleControls(context: context, label: context.localized.subtitleConfiguration);
            },
            icon: const Icon(Icons.display_settings_rounded),
          );
        },
      ),
    ],
    builder: (context) => Consumer(
      builder: (context, ref, child) {
        final playbackModel = ref.watch(playBackModel);
        final pending = ref.watch(trackSwitchProvider);
        final player = ref.watch(videoPlayerProvider);
        final cultures = ref.watch(culturesProvider);
        final canFind = canFindSubtitles(ref.watch(userProvider));
        final mightRemove = mightRemoveSubtitles(ref);
        // Which subtitles cost the picture differs per device.
        ref.watch(castProvider.select((state) => state.connectedDeviceId));
        ref.watch(clientSettingsProvider.select((settings) => settings.castStyledSubtitles));
        final cast = ref.read(castProvider.notifier);
        final localized = context.localized;
        // subStreams builds a new list (and a new "Off" entry) on every
        // read, so read it once and pair rows with suffixes by position.
        // A file kept on this device is nothing the television can be given.
        final streams = [
          for (final sub in playbackModel?.subStreams ?? const <SubStreamModel>[])
            if (!player.isCasting || !sub.isLocalFile) sub,
        ];
        final suffixes = distinctSubtitleSuffixes(streams.map((s) => s.fileName).toList());
        final pickedSub = pickedSubtitleIndex(playbackModel, pending);
        final picked = player.isCasting ? serverSubtitleIndex(pickedSub) : pickedSub;
        final subOn = (player.shownSubtitle(playbackModel?.mediaStreams?.currentSubStream)?.index ?? -1) != -1;
        final online = playbackModel != null && playbackModel is! OfflinePlaybackModel;
        // A file from this device: the app's own player loads it, and a
        // television has nowhere to pick one from.
        final canAddFile = online && player.backend == PlayerOptions.libMPV && DeviceCan.pickFiles;
        return ListView(
          // Every row built, not only those in sight: the chosen one is where
          // a remote's selection starts, however far down the list it is.
          scrollCacheExtent: const ScrollCacheExtent.pixels(100000),
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            if (playbackModel != null)
              ...streams.indexed.map((entry) {
                final (position, subModel) = entry;
                final suffix = suffixes.elementAtOrNull(position) ?? subModel.fileName;
                final selected = picked == subModel.index;
                final off = subModel.index == -1;
                final file = subtitleFileRefOf(playbackModel, subModel);
                // A file played corrected says so first - on its line, which
                // wraps, not as a tag, which does not.
                final corrected = off || !online
                    ? null
                    : subtitleCorrectionTag(context, ref, file, canFix: canFixSubtitleFileOnServer(ref, subModel));
                // Downloads of one language share a display title, so the
                // file name behind them is what tells two rows apart.
                final meta = off
                    ? null
                    : [
                        ?corrected,
                        if (cast.subtitleConvertsPicture(subModel))
                          cast.losesHdr ? localized.castSubtitleConvertsHdr : localized.castSubtitleConverts,
                        // The track's own title ("Signs & Songs", "Full") when it
                        // says more than the language: two tracks in one language
                        // are told apart by it.
                        if (subModel.name.trim().isNotEmpty &&
                            subModel.name.trim().toLowerCase() !=
                                trackLanguage(context, subModel, cultures).toLowerCase())
                          subModel.name.trim(),
                        codecName(subModel.codec),
                        if (subModel.isLocalFile)
                          ''
                        else if (subModel.isExternal && suffix.isNotEmpty)
                          shortSubtitleName(suffix)
                        else if (!subModel.isExternal)
                          localized.subtitleManagerEmbedded,
                      ].where((part) => part.isNotEmpty).join(' · ');
                // A fix under way for the file says so on its row, and
                // offers no second one until it is done.
                final fixing = !off && watchSubtitleFixRunning(ref, playbackModel, subModel);
                final tags = off
                    ? const <String>[]
                    : [
                        if (fixing) localized.subtitleFixRowBusy,
                        if (subtitleIsSdh(subModel)) localized.subtitleTagSdh,
                        if (subtitleIsForced(subModel)) localized.subtitleTagForced,
                        if (subModel.isLocalFile)
                          localized.subtitleTagThisDevice.toUpperCase()
                        else if (subModel.isExternal)
                          localized.external.toUpperCase(),
                      ];
                // Only files next to the video can be swapped or taken
                // away; a track inside the container is part of the file.
                final local = subModel.isLocalFile;
                final external = online && subModel.isExternal && !off && !local;
                final canReplace = external && canFind;
                final canRemove = (external && mightRemove) || local;
                final canFix = online && mightFixSubtitle(ref, subModel);
                final canTime = !off && player.supportsSubtitleDelay;
                final available = {
                  if (canTime) SubtitleTrackAction.timing,
                  // Everyone's: who cannot fix the file has it corrected while
                  // playing - not while casting, where the device draws the
                  // lines from the server's file.
                  if (external && !fixing && !player.isCasting && offersSubtitleTimingCheck(file: file))
                    SubtitleTrackAction.timingCheck,
                  if (external && !fixing) ...bazarrTrackActions(watchBazarrFile(ref, playbackModel, subModel)),
                  if (canFix && !fixing) ...{SubtitleTrackAction.frameRate, SubtitleTrackAction.removeHearingImpaired},
                  if (canReplace) SubtitleTrackAction.replace,
                  if (canRemove) SubtitleTrackAction.remove,
                };
                final picker = ModalRoute.of(context);
                return LookChoiceRow(
                  key: ValueKey('${subModel.index}|${subModel.path}'),
                  title: off ? localized.off : trackLanguage(context, subModel, cultures),
                  subtitle: meta,
                  tags: tags,
                  selected: selected,
                  menu: available.isEmpty ? null : _SubtitleMenuButton(
                    playbackModel: playbackModel,
                    subModel: subModel,
                    available: available,
                  ),
                  onTap: () {
                    // As for audio: ticked at once, and carried on without the picker.
                    unawaited(_selectSubtitle(ref.read, subModel));
                    _closeChoice(context, picker);
                  },
                );
              }),
            if (playbackModel != null && (subOn || (online && canFind) || canAddFile))
              const Divider(height: 16, indent: 16, endIndent: 16),
            if (playbackModel != null && canAddFile)
              LookActionRow(
                leading: const PlayerOptionGlyph(PlayerOptionIcon.addFile),
                title: localized.subtitleFromFile,
                onTap: () => _addSubtitleFile(context, ref, playbackModel),
              ),
            if (online && canFind)
              LookActionRow(
                leading: const PlayerOptionGlyph(PlayerOptionIcon.find),
                title: localized.playerFindSubtitles,
                onTap: () => _findSubtitles(context, ref, playbackModel),
              ),
            if (playbackModel != null && subOn)
              Consumer(
                builder: (context, ref, _) {
                  final delay = ref.watch(subtitleTimingProvider.select((t) => t.delay));
                  final seconds = (delay.inMilliseconds.abs() / 1000).toStringAsFixed(2);
                  return LookActionRow(
                    leading: const PlayerOptionGlyph(PlayerOptionIcon.timing),
                    title: localized.subtitleTimingTitle,
                    value: switch (delay) {
                      Duration.zero => localized.subtitleTimingAsFile,
                      final d when d > Duration.zero => localized.subtitleTimingLaterBy(seconds),
                      _ => localized.subtitleTimingEarlierBy(seconds),
                    },
                    onTap: () {
                      ref.read(subtitleTimingProvider.notifier).show();
                      Navigator.of(context).maybePop();
                    },
                  );
                },
              ),
          ],
        );
      },
    ),
  );
}

/// A subtitle row's own menu, beside it: the shared list of what can be done
/// with a track (see [subtitleTrackActions]) - its timing, fixes, replacing
/// and removing it.
class _SubtitleMenuButton extends ConsumerWidget {
  const _SubtitleMenuButton({required this.playbackModel, required this.subModel, required this.available});

  final PlaybackModel playbackModel;
  final SubStreamModel subModel;
  final Set<SubtitleTrackAction> available;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The app's ⋯ beside a row: bare, so it reads as the row's own rather
    // than a second capsule standing outside it.
    return LookMenuButton(
      role: LookRole.plain,
      size: 40,
      icon: const PlayerGlyph.more(),
      items: (context) => subtitleTrackActions(
        context,
        available: available,
        onSelected: (action) => _onSubtitleMenu(context, ref, playbackModel, subModel, action),
        timingFile: subtitleFileRefOf(playbackModel, subModel),
        timingCanFix: canFixSubtitleFileOnServer(ref, subModel),
      ),
    );
  }
}

/// What a subtitle row's menu does.
Future<void> _onSubtitleMenu(
  BuildContext context,
  WidgetRef ref,
  PlaybackModel playbackModel,
  SubStreamModel subModel,
  SubtitleTrackAction action,
) async {
  final localized = context.localized;
  final picker = ModalRoute.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  switch (action) {
    case SubtitleTrackAction.shift:
      // The player moves subtitles with its bar rather than an amount.
      ref.read(subtitleTimingProvider.notifier).show();
      _closePicker(picker);
    case SubtitleTrackAction.replace:
      await _findSubtitles(context, ref, playbackModel, replacing: subModel);
    case SubtitleTrackAction.remove:
      if (subModel.isLocalFile) {
        await _removeLocalSubtitle(container, localized, subModel);
      } else {
        await _removeSubtitle(context, ref, playbackModel, subModel);
      }
    case SubtitleTrackAction.timing:
      // The bar works on the track that is on, and wants the picture free.
      if (playbackModel.mediaStreams?.defaultSubStreamIndex != subModel.index) {
        await _selectSubtitle(ref.read, subModel);
      }
      ref.read(subtitleTimingProvider.notifier).show();
      _closePicker(picker);
    case SubtitleTrackAction.sync || SubtitleTrackAction.syncWide:
      _closePicker(picker);
      await applySubtitleFixInPlayer(
        container, localized, subModel, SyncToAudioFix(wide: action == SubtitleTrackAction.syncWide));
    case SubtitleTrackAction.fixTiming:
      _closePicker(picker);
      await runSubtitleTimingFix(
        container,
        localized,
        file: subtitleFileRefOf(playbackModel, subModel),
        parentId: playbackModel.item.parentId,
      );
    case SubtitleTrackAction.timingCheck:
      break;
    case SubtitleTrackAction.correctWhilePlaying || SubtitleTrackAction.undoCorrection:
      _closePicker(picker);
      await setSubtitleCorrection(
        container,
        localized,
        file: subtitleFileRefOf(playbackModel, subModel),
        corrected: action == SubtitleTrackAction.correctWhilePlaying,
      );
    case SubtitleTrackAction.frameRate:
      final fix = await askFrameRate(
        context,
        videoRate: playbackModel.mediaStreams?.videoStreams.firstOrNull?.frameRate,
      );
      if (fix == null) return;
      _closePicker(picker);
      await applySubtitleFixInPlayer(
        container, localized, subModel, fix);
    case SubtitleTrackAction.removeHearingImpaired:
      _closePicker(picker);
      await applySubtitleFixInPlayer(
        container, localized, subModel, const RemoveHearingImpairedFix());
    case SubtitleTrackAction.commonErrors || SubtitleTrackAction.uppercase:
      _closePicker(picker);
      await applySubtitleFixInPlayer(
        container,
        localized,
        subModel,
        action == SubtitleTrackAction.commonErrors ? const CommonErrorsFix() : const UppercaseFix(),
      );
    case SubtitleTrackAction.translate:
      final fix = await askTranslation(context, ref);
      if (fix == null) return;
      _closePicker(picker);
      await applySubtitleFixInPlayer(
        container, localized, subModel, fix);
  }
}

/// Switches the live playback to [subModel], for code outside this file.
Future<void> selectSubtitleInPlayer(WidgetRef ref, SubStreamModel subModel) => _selectSubtitle(ref.read, subModel);

/// [selectSubtitleInPlayer] for work that outlives the widget it began in.
Future<void> selectSubtitleIn(ProviderContainer container, SubStreamModel subModel) =>
    _selectSubtitle(container.read, subModel);

/// Switches the live playback to [subModel], local-only under SyncPlay so the
/// group is not paused for a caption change (see [selectSubtitleTrack]).
Future<void> _selectSubtitle(ProviderReader read, SubStreamModel subModel) => selectSubtitleTrack(read, subModel);

/// Finds subtitles mid-watch. The finder waits for the server to list its
/// pick; once it does, the new track is switched on - you searched for it,
/// you want it - and the picker gets out of the way so you can see it. With
/// [replacing], the old file goes once the new one plays. The confirmation
/// offers to try another, for when the pick turns out to be off after all.
Future<void> _findSubtitles(
  BuildContext context,
  WidgetRef ref,
  PlaybackModel playbackModel, {
  SubStreamModel? replacing,
}) async {
  final localized = context.localized;
  // The navigator outlives the picker this was opened from, so "try
  // another" still has somewhere to open the finder.
  final navigatorContext = Navigator.of(context).context;
  // The picker, if this came from one - the only thing to close afterwards.
  // Opened again from "try another" there is none, and closing "whatever is
  // on top" then took the player itself down to the mini player.
  final picker = ModalRoute.of(context);
  final downloaded = await showSubtitleFinder(
    context,
    itemId: playbackModel.item.id,
    itemName: playbackModel.item.detailedName(localized) ?? playbackModel.item.name,
    mediaSourceId: playbackModel.mediaStreams?.currentVersionStream?.id,
    replacingName: replacing == null
        ? null
        : (replacing.fileName.isNotEmpty ? replacing.fileName : replacing.displayTitle),
    replacingLanguage: replacing?.language,
  );
  if (downloaded == null) return;
  if (downloaded.pending) {
    FladderSnack.show(localized.subtitleSavedPending, duration: const Duration(seconds: 8));
    return;
  }

  try {
    final current = ref.read(playBackModel) ?? playbackModel;
    await ref
        .read(playbackModelHelper)
        .refreshSubtitleStreams(current, attempts: 4, retryDelay: const Duration(milliseconds: 1500));
    final path = downloaded.stream?.path;
    final listed = ref.read(playBackModel)?.subStreams ?? const <SubStreamModel>[];
    final target =
        listed.firstWhereOrNull((sub) => path != null && sub.path == path) ??
        listed.firstWhereOrNull((sub) => sub.index == downloaded.stream?.index && sub.isExternal);
    if (target == null) {
      FladderSnack.show(localized.subtitleDownloadedNotListed, duration: const Duration(seconds: 8));
      return;
    }
    // Bazarr writes over a file of the same name, so the new subtitle can be
    // the track that is already on: switch it off and on so the player
    // reads the file again.
    if (ref.read(playBackModel)?.mediaStreams?.defaultSubStreamIndex == target.index) {
      await _selectSubtitle(ref.read, SubStreamModel.no());
    }
    await _selectSubtitle(ref.read, target);
    _closePicker(picker);
    _markChanged(ref.read, current);

    if (replacing != null && replacing.path != target.path) {
      final removed = await _removeReplaced(ref, replacing);
      if (!removed) {
        FladderSnack.show(
          localized.subtitleReplaceKeptOld(shortSubtitleName(replacing.fileName)),
          duration: const Duration(seconds: 8),
        );
      }
    }

    FladderSnack.show(
      localized.subtitleNowShowing(
        target.fileName.isNotEmpty ? shortSubtitleName(target.fileName) : target.displayTitle,
      ),
      duration: const Duration(seconds: 10),
      actionLabel: localized.subtitleTryAnother,
      onActionPressed: () {
        final latest = ref.read(playBackModel);
        if (latest == null || !navigatorContext.mounted) return;
        final again = latest.subStreams?.firstWhereOrNull((sub) => sub.path == target.path) ?? target;
        _findSubtitles(navigatorContext, ref, latest, replacing: again);
      },
    );
  } catch (error) {
    _subtitleLog.warning('Switching to the downloaded subtitle failed: $error');
    FladderSnack.show(localized.subtitleDownloadedNotListed, duration: const Duration(seconds: 8));
  }
}

void _markChanged(ProviderReader read, PlaybackModel playback) =>
    markSubtitlesChanged(read(subtitleChangeProvider.notifier), playback.item.id, playback.item.parentId);

/// Closes the subtitle picker [route] if it is still open - and nothing
/// else.
void _closePicker(ModalRoute<dynamic>? route) {
  if (route is! PopupRoute || !route.isActive) return;
  route.navigator?.removeRoute(route);
}

/// The file a replacement took the place of. No second question - the
/// viewer asked for the swap - and blocked in Bazarr when Bazarr downloaded
/// it, so it does not come back. Resolves with whether it is gone.
Future<bool> _removeReplaced(WidgetRef ref, SubStreamModel replaced) async {
  final latest = ref.read(playBackModel);
  // Numbers moved when the new file arrived: find the old one by its file.
  final old = latest?.subStreams?.firstWhereOrNull((sub) => replaced.path != null && sub.path == replaced.path);
  if (latest == null || old == null) return true;
  final actions = ref.read(subtitleFileActionsProvider);
  try {
    final plan = await actions.plan(
      itemId: latest.item.id,
      mediaSourceId: latest.mediaStreams?.currentVersionStream?.id,
      index: old.index,
      path: old.path,
    );
    if (!plan.possible) return false;
    final relisted = await actions.remove(plan, block: plan.canBlock);
    await _hideSubtitle(ref.read, old);
    await _awaitSubtitleGone(ref.read, latest.item.id, old, relisted: relisted);
    return true;
  } catch (error) {
    _subtitleLog.warning('Removing the replaced subtitle failed: $error');
    return false;
  }
}

/// Re-lists the item's subtitle files without interrupting playback. An
/// admin account also has the server scan the item first, which is what
/// picks up a file Bazarr (or a person) dropped next to the media.
Future<void> _refreshSubtitles(BuildContext context, WidgetRef ref, PlaybackModel playbackModel) async {
  final localized = context.localized;
  final isAdmin = ref.read(userProvider)?.isAdmin ?? false;
  FladderSnack.show(localized.refreshingSubtitles, duration: const Duration(seconds: 2));
  try {
    final added = await ref
        .read(playbackModelHelper)
        .refreshSubtitleStreams(
          playbackModel,
          scanServer: true,
          attempts: isAdmin ? 4 : 1,
          retryDelay: const Duration(milliseconds: 2500),
        );
    if (added == null) return;
    FladderSnack.show(added.isEmpty ? localized.noNewSubtitlesFound : localized.newSubtitlesFound(added.length));
  } catch (error) {
    _subtitleLog.warning('Refreshing subtitles failed: $error');
    FladderSnack.show('$error', duration: const Duration(seconds: 6));
  }
}

/// The audio tracks to choose from; see [showSubSelection].
Future<void> showAudioSelection(BuildContext context, {GlobalKey? anchorKey}) => offerToRememberLanguages(
  context,
  () => _showAudioSelectionDialog(context, anchorKey: anchorKey),
  anchorKey: anchorKey,
);

Future<void> _showAudioSelectionDialog(BuildContext context, {GlobalKey? anchorKey}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final current = container.read(playBackModel)?.mediaStreams?.currentAudioStream;
  return _showPicker(
    context,
    title: context.localized.audio(1),
    subtitle: current == null ? null : trackLanguage(context, current, container.read(culturesProvider)),
    anchorKey: anchorKey,
    builder: (context) => Consumer(
      builder: (context, ref, child) {
        final playbackModel = ref.watch(playBackModel);
        final pending = ref.watch(trackSwitchProvider);
        final player = ref.watch(videoPlayerProvider);
        final cultures = ref.watch(culturesProvider);
        final picker = ModalRoute.of(context);
        final pickedAudio = pickedAudioIndex(playbackModel, pending);
        // Turned off on this device, the television plays the film's own.
        final picked = pickedAudio == -1 && !player.canTurnAudioOff
            ? playbackModel?.mediaStreams?.fileAudioStream?.index
            : pickedAudio;
        return ListView(
          // Every row built, not only those in sight: the chosen one is where
          // a remote's selection starts, however far down the list it is.
          scrollCacheExtent: const ScrollCacheExtent.pixels(100000),
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            ...?playbackModel?.audioStreams?.where((audio) => audio.index >= 0 || player.canTurnAudioOff).map((audioStream) {
              final selected = picked == audioStream.index;
              // The language on top; the track's own name (a commentary),
              // codec and channels tell two of one language apart.
              final meta = [
                if (audioStream.name.isNotEmpty && audioStream.name != audioStream.displayTitle) audioStream.name,
                codecName(audioStream.codec),
                channelsName(audioStream),
              ].where((part) => part.isNotEmpty).join(' · ');
              return LookChoiceRow(
                title: trackLanguage(context, audioStream, cultures),
                subtitle: meta,
                tags: [if (audioStream.isDefault) context.localized.defaultLabel.toUpperCase()],
                selected: selected,
                onTap: () {
                  // Ticked at once and closed: the switch carries on without
                  // the picker, which on a transcode waits for the server.
                  unawaited(selectAudioTrack(ref.read, audioStream));
                  _closeChoice(context, picker);
                },
              );
            }),
            // Where it plays, under what plays: a computer's sound devices,
            // when there is more than one to choose.
            if (SettingFields.audioDevice.appliesHere && player.backend == PlayerOptions.libMPV)
              ValueListenableBuilder(
                valueListenable: AudioOutputs.listed,
                builder: (context, outputs, _) {
                  if (outputs.length <= 2) return const SizedBox.shrink();
                  final chosen = ref.watch(videoPlayerSettingsProvider.select((value) => value.audioDevice));
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      LookSectionLabel(context.localized.audioOutputTitle),
                      for (final output in outputs)
                        LookChoiceRow(
                          title: audioOutputLabel(context, output),
                          selected: output.name == audioOutputToUse(chosen, outputs),
                          onTap: () {
                            ref.read(videoPlayerSettingsProvider.notifier).setAudioOutput(output.name);
                            _closeChoice(context, picker);
                          },
                        ),
                    ],
                  );
                },
              ),
            // Night mode and dialogue boost, under what plays and where:
            // there while mpv plays a film (it fills SoundNow).
            if (!player.isCasting) const SoundControls(),
          ],
        );
      },
    ),
  );
}

/// The speeds offered as a tap; the slider under them reaches the rest.
const playerSpeedPresets = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

/// The playback speed: the usual steps as a list, and today's free slider
/// under them so an odd rate is still a drag away.
Future<void> showSpeedPicker(BuildContext context, {GlobalKey? anchorKey}) {
  final speed = ProviderScope.containerOf(context, listen: false).read(playbackRateProvider);
  return _showPicker(
    context,
    title: context.localized.speed,
    subtitle: speedLabel(speed),
    anchorKey: anchorKey,
    builder: (context) => Consumer(
      builder: (context, ref, child) {
        final player = ref.watch(videoPlayerProvider);
        final lastSpeed = ref.watch(playbackRateProvider);
        final picker = ModalRoute.of(context);
        void setSpeed(double value) {
          ref.read(playbackRateProvider.notifier).state = value;
          player.setSpeed(value);
        }

        return ListView(
          // Every row built, not only those in sight: the chosen one is where
          // a remote's selection starts, however far down the list it is.
          scrollCacheExtent: const ScrollCacheExtent.pixels(100000),
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            for (final preset in playerSpeedPresets)
              LookChoiceRow(
                title: speedLabel(preset),
                subtitle: preset == 1 ? context.localized.normal : null,
                selected: (lastSpeed - preset).abs() < 0.001,
                onTap: () {
                  setSpeed(preset);
                  _closeChoice(context, picker);
                },
              ),
            const Divider(height: 16, indent: 16, endIndent: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              child: Row(
                children: [
                  // The speed glyph, as the other slider rows lead with
                  // theirs: "Speed:" repeated the panel's own title.
                  Tooltip(
                    message: context.localized.speed,
                    child: PlayerOptionGlyph(
                      PlayerOptionIcon.speed,
                      size: 20,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Expanded(
                    child: FladderSlider(min: 0.25, max: 3, value: lastSpeed, divisions: 55, onChanged: setSpeed),
                  ),
                  SizedBox(width: 52, child: Text(speedLabel(lastSpeed), textAlign: TextAlign.end)),
                ].addInBetween(const SizedBox(width: 8)),
              ),
            ),
          ],
        );
      },
    ),
  );
}

/// Today's name for the speed picker.
Future<void> showPlaybackSpeed(BuildContext context, {GlobalKey? anchorKey}) =>
    showSpeedPicker(context, anchorKey: anchorKey);

/// How the picture sits on the screen: the four sizes, and for the film
/// playing what each does here.
Future<void> showPictureSizePicker(BuildContext context, {GlobalKey? anchorKey}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final setting = container.read(videoPlayerSettingsProvider).wantedPictureSize;
  return _showPicker(
    context,
    title: context.localized.pictureSizeTitle,
    subtitle: PictureChoice(setting, filled: container.read(pictureFilledProvider)).asked.label(context),
    anchorKey: anchorKey,
    builder: (context) => Consumer(
      builder: (context, ref, child) {
        final now = PictureNow.watch(context, ref);
        final note = now.note(context);
        final picker = ModalRoute.of(context);
        return ListView(
          // Every row built, not only those in sight: the chosen one is where
          // a remote's selection starts, however far down the list it is.
          scrollCacheExtent: const ScrollCacheExtent.pixels(100000),
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            if (note != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Text(note, style: Theme.of(context).textTheme.bodyMedium),
              ),
            for (final value in PictureSize.values)
              LookChoiceRow(
                title: value.label(context),
                subtitle: now.description(context, value),
                subtitleLines: 3,
                selected: now.choice.asked == value,
                onTap: () {
                  ref.read(videoPlayerSettingsProvider.notifier).setPictureSize(value);
                  _closeChoice(context, picker);
                },
              ),
          ],
        );
      },
    ),
  );
}

/// One of [values] for a player setting, in the side panel: [selected] is
/// where it stands, [onPick] sets it, and a pick closes the picker.
Future<void> _showValuePicker<T>(
  BuildContext context, {
  required String title,
  required List<T> values,
  required ProviderListenable<T> selected,
  required String Function(BuildContext context, T value) labelOf,
  required void Function(WidgetRef ref, T value) onPick,
  GlobalKey? anchorKey,
}) {
  final now = ProviderScope.containerOf(context, listen: false).read(selected);
  return _showPicker(
    context,
    title: title,
    subtitle: labelOf(context, now),
    anchorKey: anchorKey,
    builder: (context) => Consumer(
      builder: (context, ref, child) {
        final current = ref.watch(selected);
        final picker = ModalRoute.of(context);
        return ListView(
          // Every row built, not only those in sight: the chosen one is where
          // a remote's selection starts, however far down the list it is.
          scrollCacheExtent: const ScrollCacheExtent.pixels(100000),
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            for (final value in values)
              LookChoiceRow(
                title: labelOf(context, value),
                selected: current == value,
                onTap: () {
                  onPick(ref, value);
                  _closeChoice(context, picker);
                },
              ),
          ],
        );
      },
    ),
  );
}

/// Where an HDR film's paper white sits, while the picture is in HDR.
Future<void> _showHdrBrightnessPicker(BuildContext context, {GlobalKey? anchorKey}) => _showValuePicker(
      context,
      title: context.localized.hdrBrightnessTitle,
      values: HdrBrightness.values,
      selected: videoPlayerSettingsProvider.select((value) => value.hdrBrightness),
      labelOf: (context, value) => value.label(context),
      onPick: (ref, value) => ref.read(videoPlayerSettingsProvider.notifier).setHdrBrightness(value),
      anchorKey: anchorKey,
    );

/// Upscaling quality: off, mpv's sharper filter, or the trained upscaler.
Future<void> _showUpscalingPicker(BuildContext context, {GlobalKey? anchorKey}) => _showValuePicker(
      context,
      title: context.localized.upscalingTitle,
      values: VideoUpscaling.values,
      selected: videoPlayerSettingsProvider.select((value) => value.upscaling),
      labelOf: (context, value) => value.label(context),
      onPick: (ref, value) => ref.read(videoPlayerSettingsProvider.notifier).setUpscaling(value),
      anchorKey: anchorKey,
    );

/// Film or animation for the trained upscaler, for the film playing.
Future<void> _showUpscalingContentPicker(BuildContext context, {GlobalKey? anchorKey}) {
  final subject = ProviderScope.containerOf(context, listen: false).read(upscalingSubjectProvider);
  return _showValuePicker(
    context,
    title: context.localized.upscalingContentTitle,
    values: UpscalingContent.values,
    selected: upscalingSubjectProvider.select((value) => value.choice),
    labelOf: (context, value) => upscalingContentLabel(context, subject, value),
    onPick: (ref, value) => ref.read(videoPlayerSettingsProvider.notifier).setUpscalingContent(value),
    anchorKey: anchorKey,
  );
}

/// [choice] by name; Automatic with what the genres of [subject] decided.
String upscalingContentLabel(BuildContext context, UpscalingSubject subject, UpscalingContent choice) {
  if (choice != UpscalingContent.auto) return choice.label(context);
  if (subject.poorFile) return context.localized.upscalingContentAutoIs(context.localized.upscalingPoorFile);
  final kind = subject.genresSayAnimation ? UpscalingContent.animation : UpscalingContent.film;
  return context.localized.upscalingContentAutoIs(kind.label(context));
}

/// The item's chapters, to jump to one. Their own list, in the side panel:
/// it is long and wants the pictures.
Future<void> showChapterPicker(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  final chapters = container.read(playBackModel)?.chapters ?? const [];
  return showPlayerChoice(
    context,
    title: context.localized.chapter(2),
    long: true,
    // The toast is the player's, not the sheet's: the sheet goes as it lands.
    builder: (_) => VideoPlayerChapters(
      chapters: chapters,
      currentPosition: container.read(mediaPlaybackProvider).position,
      // A chapter is a jump like a click on the bar, and as easy to land
      // on the wrong one: it keeps the way back too.
      onChapterTapped: (chapter) => container.read(seekUndoProvider).seek(chapter.startPosition, context: context),
    ),
  );
}

Future<void> showOrientationOptions(BuildContext context, WidgetRef ref) async {
  Set<DeviceOrientation> orientations = ref
      .read(
        videoPlayerSettingsProvider.select((value) => value.allowedOrientations ?? Set.from(DeviceOrientation.values)),
      )
      .toSet();

  void toggleOrientation(DeviceOrientation orientation) {
    if (orientations.contains(orientation) && orientations.length > 1) {
      orientations.remove(orientation);
    } else {
      orientations.add(orientation);
    }
  }

  await showAnchoredDialog<void>(
    context: context,
    builder: (context) {
      return StatefulBuilder(
        builder: (context, state) {
          // The app's dialog: one header line, a row a way round, cancel and
          // save at the foot.
          return LookAlertDialog(
            title: Text(context.localized.playerSettingsOrientationTitle),
            contentPadding: const EdgeInsets.symmetric(vertical: 8),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final orientation in DeviceOrientation.values)
                  LookTile.checkbox(
                    title: Text(orientation.label(context)),
                    value: orientations.contains(orientation),
                    autofocus: orientation == DeviceOrientation.values.first,
                    onTap: () => state(() => toggleOrientation(orientation)),
                  ),
              ],
            ),
            actions: [
              LookDialogAction.cancel(label: context.localized.cancel, onTap: () => Navigator.of(context).pop()),
              LookDialogAction(
                label: context.localized.save,
                onTap: () {
                  Navigator.of(context).pop();
                  ref.read(videoPlayerSettingsProvider.notifier).toggleOrientation(orientations);
                },
              ),
            ],
          );
        },
      );
    },
  );
}

// Lands in cast_log.txt: the crash-log filter forwards loggers whose name
// starts with "Cast".
final _subtitleLog = Logger('CastSubtitleDelete');
