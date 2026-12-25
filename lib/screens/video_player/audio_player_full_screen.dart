import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart' as dto;
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/offline_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/models/playback/tv_playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/models/video_stream_model.dart';
import 'package:chudder/providers/audio_lyrics_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';
import 'package:chudder/screens/video_player/components/audio_player_lyrics_panel.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/screens/video_player/components/player_option_glyphs.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/playback_play_button.dart';
import 'package:chudder/screens/video_player/components/sleep_timer_ui.dart';
import 'package:chudder/screens/video_player/components/video_player_queue.dart';
import 'package:chudder/screens/video_player/components/video_volume_slider.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/duration_extensions.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/navigation_scaffold/components/shared/player_bar_shared.dart';
import 'package:chudder/widgets/shared/clickable_text.dart';
import 'package:chudder/widgets/shared/edge_safe_shader_mask.dart';
import 'package:chudder/widgets/shared/fladder_slider.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/theme_overwrite.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/routes/opened_from_player.dart';
class AudioPlayerFullScreen extends ConsumerStatefulWidget {
  const AudioPlayerFullScreen({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _AudioPlayerFullScreenState();
}

class _AudioPlayerFullScreenState extends ConsumerState<AudioPlayerFullScreen> {
  ItemBaseModel? lastItem;
  bool _showLyricsPanel = false;

  /// How tall the title block under the art came out, for the folding
  /// header's height: a guess left an empty band under a one-line title.
  double? _metadataHeight;
  Timer? _lyricsPositionTimer;

  Color? dominantColor;

  Future<void> fetchAlbumDominantColor() async {
    final currentItem = ref.read(playBackModel)?.item;
    if (currentItem == null) return;
    final newImage = currentItem.getPosters?.primary;
    if (newImage == null) return;
    final provider = newImage.imageProvider;
    final newColor = await getDominantColor(provider);
    // Another song by now: its own cover was asked, and may have answered.
    if (!mounted || newColor == dominantColor || lastItem?.id != currentItem.id) return;
    setState(() {
      dominantColor = newColor;
    });
  }

  @override
  void initState() {
    super.initState();
    _lyricsPositionTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      final position = ref.read(videoPlayerProvider).lastState?.position;
      if (position != null) {
        ref.read(audioLyricsProvider.notifier).updatePosition(position);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final playbackModel = ref.read(playBackModel);
      if (playbackModel?.item is AudioModel) {
        ref.read(audioLyricsProvider.notifier).loadForTrack(playbackModel?.item.id);
      }
    });
  }

  @override
  void dispose() {
    _lyricsPositionTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String?>(playBackModel.select((value) => value?.item.id), (_, next) {
      final currentModel = ref.read(playBackModel);
      if (currentModel?.item is AudioModel && next != null && next.isNotEmpty) {
        ref.read(audioLyricsProvider.notifier).loadForTrack(next);
      }
    });

    ref.listen<Duration>(mediaPlaybackProvider.select((state) => state.position), (_, next) {
      ref.read(audioLyricsProvider.notifier).updatePosition(next);
    });

    final playbackModel = ref.watch(playBackModel);
    // Whether there are lyrics, only: the lyrics themselves move on a line at
    // a time and are watched where they are drawn, not by the whole page.
    final hasLyrics = ref.watch(audioLyricsProvider.select((state) => state.hasLyrics));
    final playbackInfo = ref.watch(
      mediaPlaybackProvider.select(
        (state) =>
            (shuffleEnabled: state.shuffleEnabled, repeatMode: state.repeatMode, queueRefilling: state.queueRefilling),
      ),
    );
    final player = ref.watch(videoPlayerProvider);

    if (playbackModel == null || playbackModel.item is! AudioModel) {
      return Scaffold(
        body: Center(child: Text(context.localized.unknown, style: Theme.of(context).textTheme.headlineMedium)),
      );
    }

    if (lastItem == null || lastItem!.id != playbackModel.item.id) {
      lastItem = playbackModel.item;
      fetchAlbumDominantColor();
    }

    final currentItem = playbackModel.item as AudioModel;

    final queue = playbackModel.queue;
    final shouldWrapQueue =
        playbackInfo.repeatMode == AudioRepeatMode.all || playbackInfo.repeatMode == AudioRepeatMode.one;
    final queueFromPlayer = player.audioQueueForDisplay(wrapAround: shouldWrapQueue);
    final queueFromCurrent = queueFromPlayer.isNotEmpty
        ? queueFromPlayer
        : _queueFromCurrent(queue, currentItem, wrapAround: shouldWrapQueue);
    final tempStart = queueFromPlayer.isNotEmpty
        ? player.temporaryQueueStartInDisplay(wrapAround: shouldWrapQueue)
        : null;
    final tempCount = queueFromPlayer.isNotEmpty ? (player.temporaryQueueCountInDisplay() ?? 0) : 0;

    final nowPlaying = queueFromCurrent.isNotEmpty ? queueFromCurrent.first : null;
    final nextUpItems = <ItemBaseModel>[];
    final existingItems = <ItemBaseModel>[];

    if (queueFromCurrent.isNotEmpty) {
      final tempStartValue = tempStart ?? -1;
      final tempEnd = tempStartValue + tempCount;
      for (var i = 1; i < queueFromCurrent.length; i++) {
        final isNextUp = tempStartValue >= 0 && tempCount > 0 && i >= tempStartValue && i < tempEnd;
        if (isNextUp) {
          nextUpItems.add(queueFromCurrent[i]);
        } else {
          existingItems.add(queueFromCurrent[i]);
        }
      }
    }
    final showQueueRefillIndicator = playbackInfo.queueRefilling && playbackModel.queueSource?.supportsRefill == true;

    final artwork = currentItem.images?.primary;
    final queueCount = queueFromCurrent.length;
    final replayGainVolumeLevel = ref.watch(videoPlayerSettingsProvider.select((value) => value.replayGainVolumeLevel));

    final isFavourite = currentItem.userData.isFavourite;

    final isSingleLayout = AdaptiveLayout.layoutModeOf(context) == LayoutMode.single;
    void closeFullScreen({bool force = false}) {
      if (isSingleLayout || force) {
        ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(state: VideoPlayerState.minimized));
      } else {
        ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(state: VideoPlayerState.fullScreen));
      }
    }

    void updateUserData(UserData? newData) {
      if (newData == null) return;
      ref.read(playBackModel.notifier).update((state) => state?.updateUserData(newData));
    }

    final audioProperties = AudioProperties(
      context,
      item: currentItem,
      playbackModel: playbackModel,
      replayGainVolumeLevel: replayGainVolumeLevel,
    );

    void showPlaybackInformation() => showAudioPlaybackInformation(context, audioProperties);

    // The track's menu: the ⋯ in the top row, and a long press or right
    // click on the artwork, all open the app's one item sheet. Opening the
    // album is left out because pressing the artwork already does that.
    void showItemActions() {
      showItemActionsSheet(
        context,
        ref,
        currentItem,
        onUserDataChanged: updateUserData,
        actions: [
          ...currentItem.generateActions(
            context,
            ref,
            exclude: {
              ItemActions.play,
              ItemActions.showAlbum,
              ItemActions.details,
              ItemActions.openParent,
              ItemActions.openShow,
              ItemActions.refreshMetaData,
            },
            onUserDataChanged: updateUserData,
          ),
          ItemActionDivider(),
          ItemActionButton(
            label: Text(context.localized.sleepTimer),
            icon: const PlayerOptionGlyph(PlayerOptionIcon.sleep),
            action: () => showSleepTimerPicker(context),
          ),
          ItemActionButton(
            label: Text(context.localized.playerPlaybackInformation),
            icon: const Icon(IconsaxPlusLinear.info_circle),
            action: showPlaybackInformation,
          ),
        ],
      );
    }

    // One gutter for every edge of the page, wider as the screen is: the top
    // row, the art, the title, the queue's rows and the seek bar all start on
    // it. They used to start at four different places.
    final screen = MediaQuery.sizeOf(context);
    final wide = screen.width >= 900 && screen.width >= screen.height * 0.8;
    final large = screen.width >= 1600;
    final gutter = large ? 32.0 : (wide ? 24.0 : 16.0);
    final textTheme = Theme.of(context).textTheme;

    Widget buildMetadata(BuildContext context) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  currentItem.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  // Sized for the screen: the phone's size was lost on a
                  // desk's.
                  style: (large ? textTheme.headlineLarge : (wide ? textTheme.headlineMedium : textTheme.headlineSmall))
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                ClickableText(
                  // The artist and album are places to go; a remote reaches them too.
                  dpadFocusable: true,
                  text: currentItem.albumArtists.isNotEmpty
                      ? currentItem.albumArtists.map((e) => e.name).join(', ')
                      : currentItem.album ?? '',
                  onTap: () {
                    final artistModel = currentItem.artistModel;
                    if (artistModel != null) {
                      closeFullScreen();
                      artistModel.openFromPlayer(context, ref: ref);
                    }
                  },
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: (wide ? textTheme.titleLarge : textTheme.titleMedium)
                      ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
                if (currentItem.album != null && currentItem.albumArtists.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  ClickableText(
                    // The artist and album are places to go; a remote reaches them too.
                    dpadFocusable: true,
                    text: currentItem.album!,
                    maxLines: 1,
                    onTap: () {
                      closeFullScreen();
                      currentItem.openFromPlayer(context, ref: ref);
                    },
                    overflow: TextOverflow.ellipsis,
                    style: (wide ? textTheme.bodyLarge : textTheme.bodyMedium)?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                      decoration: TextDecoration.underline,
                      decorationColor: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                _AudioQualityLine(properties: audioProperties, onTap: showPlaybackInformation),
              ],
            ),
          ),
          const SizedBox(width: 12),
          MinimizedIconButton(
            // It had no tooltip, so nothing said what the heart did.
            tooltip: isFavourite ? context.localized.removeAsFavorite : context.localized.addAsFavorite,
            color: isFavourite ? Theme.of(context).colorScheme.primary : null,
            onPressed: () async {
              final result = (await ref.read(userProvider.notifier).setAsFavorite(!isFavourite, currentItem.id))?.body;

              if (result != null) {
                ref.read(playBackModel.notifier).update((state) => state?.updateUserData(result));
              }
            },
            size: 48,
            iconSize: 28,
            icon: Icon(isFavourite ? IconsaxPlusBold.heart : IconsaxPlusLinear.heart),
          ),
        ],
      );
    }

    Widget buildCollapsedMetadata(BuildContext context) {
      final canCollapseLyrics = _showLyricsPanel && hasLyrics;
      // A row of the look, its words in the row's colour so a lit spotlight
      // row reads on its light fill.
      return LookButton(
        role: LookRole.row,
        height: null,
        padding: EdgeInsets.zero,
        radius: BorderRadius.circular(12),
        onTap: canCollapseLyrics
            ? () {
                setState(() {
                  _showLyricsPanel = false;
                });
              }
            : null,
        child: SizedBox.expand(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              spacing: 16,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 56,
                    height: 56,
                    child: FladderImage(
                      image: artwork,
                      fit: BoxFit.cover,
                      decodeToLayout: true,
                      placeHolder: const Center(child: Icon(Icons.music_note_rounded, size: 20)),
                      imageErrorBuilder: (context, error, stack) =>
                          const Center(child: Icon(Icons.music_note_rounded, size: 20)),
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(
                        currentItem.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        // Sized as before; the colour is the row's.
                        style: TextStyle(
                          fontSize: textTheme.titleMedium?.fontSize,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Opacity(
                        opacity: 0.72,
                        child: Text(
                          currentItem.album ?? currentItem.subTextShort(context.localized) ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: textTheme.bodyMedium?.fontSize),
                        ),
                      ),
                    ],
                  ),
                ),
                if (canCollapseLyrics) const Icon(Icons.expand_more_rounded),
              ],
            ),
          ),
        ),
      );
    }

    /// The queue as slivers, its headings and rows starting [inset] in.
    List<Widget> queuePreview(BuildContext context, {required double inset}) {
      // A row's own padding: its highlight reaches a little past the column
      // the headings and the art line up on.
      const rowPad = 8.0;

      Widget sectionHeader({required IconData icon, required String title, Widget? trailing}) {
        return Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: Row(
            spacing: 8,
            children: [
              Icon(icon, size: 16, color: Theme.of(context).colorScheme.primary),
              Expanded(
                child: Text(
                  title,
                  style: textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
        );
      }

      Widget queueItem(ItemBaseModel item, {bool isCurrent = false, bool canRemove = true}) {
        Future<void> removeItem() {
          return ref.read(videoPlayerProvider.notifier).removeAudioQueueItem(item);
        }

        void showActions() {
          showItemActionsSheet(
            context,
            ref,
            item,
            onUserDataChanged: item.id == currentItem.id ? updateUserData : null,
            actions: [
              if (canRemove)
                ItemActionButton(
                  label: Text(context.localized.removeFromQueue),
                  icon: const Icon(IconsaxPlusLinear.minus_cirlce),
                  action: removeItem,
                ),
              ItemActionButton(
                label: Text(context.localized.play(item.title)),
                icon: const ChudderPlayIcon(),
                action: () {
                  ref.read(videoPlayerProvider.notifier).playAudioQueueItem(item);
                },
              ),
              ItemActionDivider(),
              ...item.generateActions(
                context,
                ref,
                exclude: {ItemActions.play, ItemActions.refreshMetaData},
                onUserDataChanged: item.id == currentItem.id ? updateUserData : null,
              ),
            ],
          );
        }

        return LookButton(
          role: LookRole.row,
          height: null,
          padding: EdgeInsets.zero,
          onTap: () {
            ref.read(videoPlayerProvider.notifier).playAudioQueueItem(item);
          },
          onLongPress: showActions,
          onSecondaryTapDown: (_) => showActions(),
          child: Builder(
            builder: (context) {
              final colour = DefaultTextStyle.of(context).style.color;
              // Its own see-through Material: the row's fill sits between the
              // tile and the page's, and a tile wants to paint on one.
              return Material(
                type: MaterialType.transparency,
                child: ListTile(
                  textColor: colour,
                  iconColor: colour,
                  contentPadding: const EdgeInsets.symmetric(horizontal: rowPad, vertical: 2),
                  minLeadingWidth: 0,
                  leading: Container(
                    width: wide ? 48 : 40,
                    height: wide ? 48 : 40,
                    decoration: BoxDecoration(
                      borderRadius: FladderTheme.smallShape.borderRadius,
                      color: Theme.of(context).colorScheme.surfaceContainer,
                    ),
                    clipBehavior: Clip.hardEdge,
                    child: FladderImage(
                      image: item.images?.primary,
                      fit: BoxFit.cover,
                      decodeToLayout: true,
                      placeHolder: const Center(child: Icon(Icons.music_note_rounded, size: 20)),
                      imageErrorBuilder: (context, error, stack) =>
                          const Center(child: Icon(Icons.music_note_rounded, size: 20)),
                    ),
                  ),
                  title: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleMedium?.copyWith(
                      color: colour,
                      fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500,
                    ),
                  ),
                  subtitle: Text(
                    item.subTextShort(context.localized) ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(color: colour?.withValues(alpha: 0.7 * colour.a)),
                  ),
                  trailing: isCurrent ? ChudderPlayIcon(color: Theme.of(context).colorScheme.primary) : null,
                ),
              );
            },
          ),
        );
      }

      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(inset, 4, inset - rowPad, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Row(
                  children: [
                    Text(
                      context.localized.queue,
                      style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    if (showQueueRefillIndicator) ...[
                      const SizedBox(width: 8),
                      const SizedBox(width: 16, height: 16, child: LookSpinner()),
                    ],
                    const Spacer(),
                    // The whole queue, to rearrange: the same panel the
                    // video player opens, so it reads and moves alike.
                    if (queueCount > 0)
                      MinimizedIconButton(
                        tooltip: context.localized.queue,
                        onPressed: () => showPlayerQueue(context, ref),
                        icon: const PlayerGlyph.queue(),
                      ),
                  ],
                ),
                if (nowPlaying == null)
                  Text(
                    context.localized.queueIsEmpty,
                    style: textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
        ),
        if (nextUpItems.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              // Inset and rounded: it ran edge to edge as a square slab.
              padding: EdgeInsets.symmetric(horizontal: inset - rowPad, vertical: 4),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface.withAlpha(120),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(rowPad, 4, 0, 0),
                        child: sectionHeader(
                          icon: IconsaxPlusBold.music_playlist,
                          title: context.localized.upNext,
                          trailing: MinimizedIconButton(
                            tooltip: context.localized.clear,
                            onPressed: () async {
                              await ref.read(videoPlayerProvider.notifier).clearTemporaryQueue();
                            },
                            icon: const Icon(Icons.clear_all_rounded),
                          ),
                        ),
                      ),
                      ...nextUpItems.map((e) => queueItem(e, canRemove: true)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (existingItems.isEmpty)
          SliverToBoxAdapter(
            child: Opacity(
              opacity: 0.6,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: inset, vertical: 4),
                child: Text(context.localized.queueIsEmpty, style: textTheme.bodyMedium),
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: inset - rowPad, vertical: 4),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate((context, index) {
                final item = existingItems[index];
                return queueItem(item);
              }, childCount: existingItems.length),
            ),
          ),
      ];
    }

    Widget albumArt(BuildContext context, double size) {
      final audioType = FladderItemType.audio;
      final radius = BorderRadius.circular(ButtonLookData.of(context).cardRadius);
      return SizedBox.square(
        dimension: size,
        child: FocusButton(
          onTap: () {
            closeFullScreen();
            currentItem.openFromPlayer(context, ref: ref, tag: 'album');
          },
          onLongPress: showItemActions,
          onSecondaryTapDown: (_) => showItemActions(),
          ringOnHover: true,
          borderRadius: radius,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: radius,
              color: Theme.of(context).colorScheme.surfaceContainer,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withAlpha(90),
                  blurRadius: 36,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: FladderImage(
              image: artwork,
              fit: BoxFit.cover,
              placeHolder: Center(child: Icon(audioType.selectedicon, size: size * 0.18)),
              imageErrorBuilder: (context, error, stack) => Center(child: Icon(audioType.selectedicon, size: size * 0.18)),
            ),
          ),
        ),
      );
    }

    /// The art with the title under it, one column [width] wide: the title
    /// starts where the art does, rather than left-aligned under centred art.
    Widget nowPlayingBlock(BuildContext context, double width) => SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          albumArt(context, width),
          SizedBox(height: wide ? 24 : 18),
          buildMetadata(context),
        ],
      ),
    );

    final topRow = Padding(
      // Bare buttons with their glyphs on the gutter, their squares a little
      // outside it; glass's capsules, which are seen, on the gutter.
      padding: EdgeInsets.symmetric(
        horizontal: ButtonLookData.of(context).look == ButtonLook.glass ? gutter : gutter - 8,
      ),
      child: Row(
        spacing: playerControlGap(context, 4),
        children: [
          MinimizedIconButton(
            tooltip: context.localized.playerMinimize,
            onPressed: () => closeFullScreen(force: true),
            icon: const Icon(IconsaxPlusLinear.arrow_down),
          ),
          const Spacer(),
          // The video player's volume: one button, the slider unrolling from
          // it on hover, scrolling over either changes it. A touch screen has
          // the device's own keys.
          if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer) const VideoVolumeSlider(collapsed: true),
          MinimizedIconButton(
            tooltip: context.localized.options,
            onPressed: showItemActions,
            icon: const Icon(IconsaxPlusLinear.more),
          ),
          MinimizedIconButton(
            tooltip: context.localized.stop,
            onPressed: () => ref.read(videoPlayerProvider).stop(),
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );

    Widget lyricsPreview() => SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.fromLTRB(gutter - 8, 4, gutter - 8, 4),
        child: ClipRect(
          child: Consumer(
            builder: (context, ref, _) => AudioPlayerLyricsPreviewCard(
              state: ref.watch(audioLyricsProvider),
              onTap: () {
                setState(() {
                  _showLyricsPanel = true;
                });
              },
            ),
          ),
        ),
      ),
    );

    Widget switcher(Widget child) => AnimatedSwitcher(
      duration: const Duration(milliseconds: 240),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) {
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.98, end: 1.0).animate(animation),
            child: child,
          ),
        );
      },
      child: child,
    );

    /// Side by side on a wide screen: what plays on the left - the art, the
    /// title and the transport in one column - and the queue (or the lyrics)
    /// on the right.
    Widget wideBody(BuildContext context) {
      // Past a 1080p window everything grows with it, up to half again: at
      // 1440p the art stopped at 640 and the type at its desk size, and most
      // of the page was empty gradient.
      final scale = math.min(screen.width / 1920, screen.height / 1080).clamp(1.0, 1.5).toDouble();
      final media = MediaQuery.of(context);
      return MediaQuery(
        data: media.copyWith(textScaler: TextScaler.linear(media.textScaler.scale(1) * scale)),
        child: Padding(
          padding: EdgeInsets.fromLTRB(gutter, 8, gutter, gutter),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 5,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // What the title and the transport take under the art; the
                    // art has the rest, within reason.
                    final below = (large ? 360.0 : 320.0) * scale;
                    final art = math.min(math.min(constraints.maxWidth, 640.0 * scale), constraints.maxHeight - below)
                        .clamp(160.0, 640.0 * scale);
                    return Center(
                      child: SingleChildScrollView(
                        child: SizedBox(
                          width: art,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              nowPlayingBlock(context, art),
                              SizedBox(height: large ? 32 : 24),
                              _AudioPlayerControls(large: large, wide: true),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              SizedBox(width: gutter * 1.5),
              // A list's width at most: wider, its rows' words sat at one end
              // of a long empty pane.
              Flexible(
                flex: 4,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: 720 * scale),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surface.withAlpha(110),
                      borderRadius: BorderRadius.circular(ButtonLookData.of(context).cardRadius),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(ButtonLookData.of(context).cardRadius),
                      child: switcher(
                        _showLyricsPanel
                            ? KeyedSubtree(
                                key: const ValueKey('lyrics-mode'),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              context.localized.lyrics,
                                              style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                                            ),
                                          ),
                                          MinimizedIconButton(
                                            tooltip: context.localized.queue,
                                            onPressed: () => setState(() => _showLyricsPanel = false),
                                            icon: const PlayerGlyph.queue(),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Expanded(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        child: Consumer(
                                    builder: (context, ref, _) => AudioPlayerLyricsPanel(
                                      currentItem: currentItem,
                                      state: ref.watch(audioLyricsProvider),
                                    ),
                                  ),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : KeyedSubtree(
                                key: const ValueKey('queue-mode'),
                                child: CustomScrollView(
                                  slivers: [
                                    const SliverPadding(padding: EdgeInsets.only(top: 12)),
                                    if (hasLyrics) lyricsPreview(),
                                    ...queuePreview(context, inset: 16),
                                    const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
                                  ],
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    /// A phone, or any narrow window: the art and title at the top, folding
    /// into a row as the queue scrolls up under them, and the transport along
    /// the bottom.
    Widget narrowBody(BuildContext context) {
      // The art no wider than the page and no taller than a good share of
      // it; the header is as tall as what is in it, so no empty band is left
      // between the title and the queue.
      final full = screen.width - gutter * 2;
      var art = math.min(full, math.min(screen.height * 0.42, 420.0)).clamp(120.0, 420.0).toDouble();
      // All but the page's width: the page's width, so the art does not sit
      // a few pixels in from the title and the queue.
      if (full - art < 48 && full <= 420) art = full;
      // As tall as the art and the title under it measured last time - an
      // estimate until then.
      final headerHeight = art + 18 + (_metadataHeight ?? 96) + 8;
      return Column(
        children: [
          Expanded(
            child: switcher(
              _showLyricsPanel
                  ? KeyedSubtree(
                      key: const ValueKey('lyrics-mode'),
                      child: Column(
                        children: [
                          Padding(
                            padding: EdgeInsets.fromLTRB(gutter - 8, 8, gutter - 8, 8),
                            child: SizedBox(
                              height: 72,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Theme.of(context).colorScheme.surface.withAlpha(200),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: buildCollapsedMetadata(context),
                              ),
                            ),
                          ),
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.symmetric(horizontal: gutter - 8, vertical: 4),
                              child: Consumer(
                                builder: (context, ref, _) => AudioPlayerLyricsPanel(
                                  currentItem: currentItem,
                                  state: ref.watch(audioLyricsProvider),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  : KeyedSubtree(
                      key: const ValueKey('queue-mode'),
                      // The list fades out above the seek bar: cut off hard
                      // there, a row's second line was sliced through its
                      // letters.
                      child: EdgeSafeShaderMask(
                        blendMode: BlendMode.dstIn,
                        shaderCallback: (bounds) => LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: [0, math.max(0.0, 1 - 28 / math.max(bounds.height, 1)), 1],
                          colors: const [Colors.black, Colors.black, Colors.transparent],
                        ).createShader(bounds),
                        child: CustomScrollView(
                          slivers: [
                            SliverPadding(
                              padding: EdgeInsets.symmetric(horizontal: gutter - 8, vertical: 8),
                              sliver: SliverPersistentHeader(
                                pinned: true,
                                delegate: _AudioPlayerHeaderDelegate(
                                  minHeight: 72,
                                  maxHeight: headerHeight,
                                  forceCollapsed: false,
                                  builder: (context, transitionProgress) {
                                    return Container(
                                      decoration: BoxDecoration(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .surface
                                            .withAlpha(((transitionProgress * 200)).round()),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          Padding(
                                            padding: const EdgeInsets.symmetric(horizontal: 8),
                                            child: IgnorePointer(
                                              ignoring: transitionProgress > 0.15,
                                              child: Opacity(
                                                opacity: 1 - transitionProgress,
                                                child: SingleChildScrollView(
                                                  physics: const NeverScrollableScrollPhysics(),
                                                  child: Align(
                                                    alignment: Alignment.topCenter,
                                                    child: _MeasureHeight(
                                                      onHeight: (height) {
                                                        final metadata = height - art - 18;
                                                        if (_metadataHeight == null ||
                                                            (_metadataHeight! - metadata).abs() > 1) {
                                                          setState(() => _metadataHeight = metadata);
                                                        }
                                                      },
                                                      child: nowPlayingBlock(context, art),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                          // Out of a remote's reach too while it
                                          // cannot be seen: it was an invisible
                                          // stop over the artwork.
                                          ExcludeFocus(
                                            excluding: transitionProgress < 0.85,
                                            child: IgnorePointer(
                                              ignoring: transitionProgress < 0.85,
                                              child: Opacity(
                                                opacity: transitionProgress,
                                                child: Align(
                                                  alignment: Alignment.center,
                                                  child: buildCollapsedMetadata(context),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                            if (hasLyrics) lyricsPreview(),
                            ...queuePreview(context, inset: gutter),
                            const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
                          ],
                        ),
                      ),
                    ),
            ),
          ),
          // On the page's own background: it sat in a dark slab of its own.
          Padding(
            padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 12),
            child: const _AudioPlayerControls(),
          ),
        ],
      );
    }

    return BackButtonListener(
      onBackButtonPressed: () async {
        // A dialog over the player is what back closes: this listener hears
        // the back before the navigator does, and took the player away from
        // under the dialog, which stayed up.
        if (ModalRoute.of(context)?.isCurrent == false) return false;
        closeFullScreen();
        return true;
      },
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) {
            closeFullScreen();
          }
        },
        child: ThemeOverwrite(
          color: dominantColor,
          child: (context) => Material(
            child: Stack(
              children: [
                Container(
                  width: double.infinity,
                  height: MediaQuery.sizeOf(context).height,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0, 1],
                      colors: [Theme.of(context).colorScheme.primaryContainer, Theme.of(context).colorScheme.surface],
                    ),
                  ),
                ),
                // The player's own controls on the app's surface: each its
                // own capsule in glass, the transport sharing one, as the
                // video player and the bars draw theirs.
                PlayerControlPlace(
                  overMedia: false,
                  child: Padding(
                    padding: isSingleLayout ? MediaQuery.paddingOf(context) : const EdgeInsets.symmetric(vertical: 16),
                    child: Column(
                      children: [
                        Padding(padding: const EdgeInsets.only(top: 8), child: topRow),
                        Expanded(child: Builder(builder: wide ? wideBody : narrowBody)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<ItemBaseModel> _queueFromCurrent(
    List<ItemBaseModel> queue,
    ItemBaseModel currentItem, {
    required bool wrapAround,
  }) {
    if (queue.isEmpty) return const <ItemBaseModel>[];
    final currentIndex = queue.indexWhere((item) => item.id == currentItem.id);
    if (currentIndex < 0) return List<ItemBaseModel>.from(queue);

    return <ItemBaseModel>[...queue.sublist(currentIndex), if (wrapAround) ...queue.sublist(0, currentIndex)];
  }
}

class _AudioPlayerHeaderDelegate extends SliverPersistentHeaderDelegate {
  final double minHeight;
  final double maxHeight;
  final bool forceCollapsed;
  final Widget Function(BuildContext context, double collapseT) builder;

  _AudioPlayerHeaderDelegate({
    required this.minHeight,
    required this.maxHeight,
    required this.forceCollapsed,
    required this.builder,
  });

  @override
  double get minExtent => minHeight;

  @override
  double get maxExtent => forceCollapsed ? minHeight : maxHeight;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final collapseT = forceCollapsed
        ? 1.0
        : (() {
            final totalCollapseRange = (maxExtent - minExtent).clamp(1, double.infinity);
            return (shrinkOffset / totalCollapseRange).clamp(0.0, 1.0);
          })();
    return builder(context, collapseT);
  }

  @override
  bool shouldRebuild(covariant _AudioPlayerHeaderDelegate oldDelegate) {
    return oldDelegate.minHeight != minHeight ||
        oldDelegate.maxHeight != maxHeight ||
        oldDelegate.forceCollapsed != forceCollapsed ||
        oldDelegate.builder != builder;
  }
}

class _AudioPlayerControls extends ConsumerStatefulWidget {
  const _AudioPlayerControls({this.large = false, this.wide = false});

  /// A big screen: everything a size up.
  final bool large;

  /// Under the art in a column of its own rather than across a phone.
  final bool wide;

  @override
  ConsumerState<_AudioPlayerControls> createState() => _AudioPlayerControlsState();
}

class _AudioPlayerControlsState extends ConsumerState<_AudioPlayerControls> {
  bool _changingSliderValue = false;
  Duration _sliderPosition = Duration.zero;

  @override
  Widget build(BuildContext context) {
    final playback = ref.watch(
      mediaPlaybackProvider.select(
        (s) => (
          position: s.position,
          duration: s.duration,
          shuffleEnabled: s.shuffleEnabled,
          repeatMode: s.repeatMode,
        ),
      ),
    );

    if (!_changingSliderValue) {
      _sliderPosition = playback.position;
    }

    // The full player's sizes, a step up on a big screen: the phone's were
    // lost on a desk's.
    final playSize = widget.large ? 80.0 : (widget.wide ? 72.0 : 64.0);
    final buttonSize = widget.large ? 56.0 : 52.0;
    final iconSize = widget.large ? 32.0 : 28.0;
    final timeStyle = (widget.wide ? Theme.of(context).textTheme.bodyMedium : Theme.of(context).textTheme.labelMedium)
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant, fontFeatures: const [FontFeature.tabularFigures()]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        FladderSlider(
          thumbWidth: widget.wide ? 14 : 12,
          // As the video's bar: a slide over the pixel a second moves it was
          // frames drawn for nothing, all through the song.
          animation: Duration.zero,
          value: _sliderPosition.inMilliseconds.toDouble().clamp(0, playback.duration.inMilliseconds.toDouble()),
          min: 0,
          max: playback.duration.inMilliseconds > 0 ? playback.duration.inMilliseconds.toDouble() : 1,
          onChanged: (value) => setState(() => _sliderPosition = Duration(milliseconds: value.round())),
          onChangeStart: (_) => setState(() => _changingSliderValue = true),
          onChangeEnd: (value) async {
            // Through userSeek, as the video player seeks: in a SyncPlay
            // group the raw seek was never told to the others and the next
            // group command put it back. It resumes playing by itself.
            await ref.read(videoPlayerProvider.notifier).userSeek(Duration(milliseconds: value.round()));
            if (mounted) setState(() => _changingSliderValue = false);
          },
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(_sliderPosition.readAbleDuration, style: timeStyle),
            Text(playback.duration.readAbleDuration, style: timeStyle),
          ],
        ),
        SizedBox(height: widget.wide ? 16 : 12),
        // Shuffle and repeat either side, the transport in the middle in one
        // capsule in glass, as the video player's is.
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            AudioShuffleButton(enabled: playback.shuffleEnabled, iconSize: iconSize - 4, size: buttonSize),
            MinimizedControlGroup(
              spacing: 8,
              children: [
                MinimizedIconButton(
                  tooltip: audioPreviousLabel(context),
                  size: buttonSize,
                  iconSize: iconSize,
                  onPressed: () => ref.read(videoPlayerProvider).skipToPrevious(),
                  icon: const Icon(IconsaxPlusLinear.previous),
                ),
                // userPlayOrPause routes through SyncPlay so a group toggle is
                // broadcast rather than applied locally only.
                PlaybackPlayButton(size: playSize),
                MinimizedIconButton(
                  tooltip: audioNextLabel(context),
                  size: buttonSize,
                  iconSize: iconSize,
                  onPressed: () => ref.read(videoPlayerProvider).skipToNext(),
                  icon: const Icon(IconsaxPlusLinear.next),
                ),
              ],
            ),
            AudioRepeatButton(mode: playback.repeatMode, iconSize: iconSize - 4, size: buttonSize),
          ],
        ),
      ],
    );
  }
}

/// Shuffle as the player shows a setting: its icon, lit while it is on the
/// look's way (the accent in Classic, filled in Glass, tinted in Spotlight).
class AudioShuffleButton extends ConsumerWidget {
  const AudioShuffleButton({required this.enabled, this.iconSize, this.size = minimizedButtonSize, super.key});

  final bool enabled;
  final double? iconSize;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Off it is the colour of the controls round it; being on is what the
    // look marks. A dimmed colour of its own for off left the bar's other
    // icons - the more button most of all - looking brighter beside it.
    return MinimizedIconButton(
      tooltip: context.localized.audioPlayerShuffle,
      selected: enabled,
      iconSize: iconSize,
      size: size,
      onPressed: () => ref.read(videoPlayerProvider).setShuffleEnabled(!enabled),
      icon: const Icon(IconsaxPlusLinear.shuffle),
    );
  }
}

/// Repeat by its icon alone: off is plain, all is lit, one is lit with the
/// "1" glyph. The tooltip says which.
class AudioRepeatButton extends ConsumerWidget {
  const AudioRepeatButton({required this.mode, this.iconSize, this.size = minimizedButtonSize, super.key});

  final AudioRepeatMode mode;
  final double? iconSize;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Off in the row's own colour, as shuffle is.
    return MinimizedIconButton(
      tooltip: audioRepeatLabel(context, mode),
      selected: mode != AudioRepeatMode.off,
      iconSize: iconSize,
      size: size,
      onPressed: () => ref.read(videoPlayerProvider).setAudioRepeatMode(mode.next),
      icon: Icon(audioRepeatIcon(mode)),
    );
  }
}

IconData audioRepeatIcon(AudioRepeatMode mode) =>
    mode == AudioRepeatMode.one ? IconsaxPlusLinear.repeate_one : IconsaxPlusLinear.repeate_music;

String audioPreviousLabel(BuildContext context) => context.localized.playerPrevious;

String audioNextLabel(BuildContext context) => context.localized.playerNext;

String audioRepeatLabel(BuildContext context, AudioRepeatMode mode) => switch (mode) {
  AudioRepeatMode.off => context.localized.audioPlayerRepeatOff,
  AudioRepeatMode.one => context.localized.audioPlayerRepeatOne,
  AudioRepeatMode.all => context.localized.audioPlayerRepeatAll,
};

/// What there is to know about how the track plays: how it reaches the
/// player, its codec, sample rate, bit depth and the rest. The player shows a
/// short line of it under the title; all of it is under Playback information.
class AudioProperties {
  AudioProperties(
    BuildContext context, {
    required AudioModel item,
    required PlaybackModel playbackModel,
    required ReplayGainVolumeLevel replayGainVolumeLevel,
  }) {
    final stream = item.mediaStreams.currentAudioStream;
    playbackType = switch (playbackModel) {
      DirectPlaybackModel _ => PlaybackType.directStream,
      TranscodePlaybackModel _ => PlaybackType.transcode,
      OfflinePlaybackModel _ => PlaybackType.offline,
      TvPlaybackModel _ => PlaybackType.tv,
      _ => null,
    };
    playbackTypeName = playbackType?.name(context);
    codec = (stream?.codec ?? '').isEmpty ? null : stream!.codec.toUpperCase();
    sampleRate = _sampleRateLabel(stream?.sampleRate);
    bitDepth = _bitDepthLabel(stream?.bitDepth);
    bitRate = _bitRateLabel(context, stream?.bitRate);
    channels = _channelsLabel(stream?.channels, stream?.channelLayout);
    profile = _profileLabel(stream?.profile);
    spatialFormat = _spatialFormatLabel(stream?.spatialFormat);
    replayGain = _replayGainLabel(item.normalizationGain, replayGainVolumeLevel);
  }

  late final PlaybackType? playbackType;
  late final String? playbackTypeName;
  late final String? codec;
  late final String? sampleRate;
  late final String? bitDepth;
  late final String? bitRate;
  late final String? channels;
  late final String? profile;
  late final String? spatialFormat;
  late final String? replayGain;

  /// The few that say something at a glance. How it plays only when it is
  /// not the usual direct play; a lossless file by its sample rate and bit
  /// depth, a lossy one by its bitrate; and a spatial mix.
  String get summary => [
    if (playbackType != PlaybackType.directStream) playbackTypeName,
    codec,
    if (bitDepth != null) ...[sampleRate, bitDepth] else bitRate,
    spatialFormat,
  ].nonNulls.join(' · ');

  /// Everything, by name, for the information view.
  List<(String, String)> entries(BuildContext context) => [
    if (playbackTypeName != null) (context.localized.playbackType, playbackTypeName!),
    if (codec != null) (context.localized.audioCodecLabel, codec!),
    if (sampleRate != null) (context.localized.audioSampleRateLabel, sampleRate!),
    if (bitDepth != null) (context.localized.audioBitDepthLabel, bitDepth!),
    if (bitRate != null) (context.localized.bitrateLabel, bitRate!),
    if (channels != null) (context.localized.audioChannelsLabel, channels!),
    if (profile != null) (context.localized.audioProfileLabel, profile!),
    if (spatialFormat != null) (context.localized.audioSpatialLabel, spatialFormat!),
    if (replayGain != null) (context.localized.playerSettingsReplayGainTitle, replayGain!),
  ];

  static String _formatDb(double value) {
    final rounded = value.toStringAsFixed(1);
    return '${value > 0 ? '+' : ''}$rounded dB';
  }

  static String? _sampleRateLabel(int? sampleRate) {
    if (sampleRate == null || sampleRate <= 0) return null;
    if (sampleRate % 1000 == 0) {
      return '${sampleRate ~/ 1000} kHz';
    }
    return '${(sampleRate / 1000).toStringAsFixed(1)} kHz';
  }

  static String? _replayGainLabel(double? gain, ReplayGainVolumeLevel level) {
    if (gain == null || gain == 0) return null;

    final originalLabel = _formatDb(gain);
    final offset = level.replayGainOffsetDb;
    if (offset == 0) {
      return originalLabel;
    }

    final adjustedGain = level.adjustedReplayGainDb(gain);
    return '$originalLabel -> ${_formatDb(adjustedGain)}';
  }

  static String? _bitDepthLabel(int? bitDepth) {
    if (bitDepth == null || bitDepth <= 0) return null;
    return '$bitDepth-bit';
  }

  static String? _bitRateLabel(BuildContext context, int? bitRate) {
    if (bitRate == null || bitRate <= 0) return null;
    return '${bitRate ~/ 1000} ${context.localized.kbps}';
  }

  static String? _channelsLabel(int? channels, String? channelLayout) {
    final layout = channelLayout?.trim();
    if (layout != null && layout.isNotEmpty) {
      return layout.toUpperCase();
    }
    if (channels == null || channels <= 0) return null;
    return '$channels ch';
  }

  static String? _spatialFormatLabel(dto.AudioSpatialFormat? spatialFormat) {
    return switch (spatialFormat) {
      null || dto.AudioSpatialFormat.none => null,
      dto.AudioSpatialFormat.dolbyatmos => 'Dolby Atmos',
      dto.AudioSpatialFormat.dtsx => 'DTS:X',
      _ => null,
    };
  }

  static String? _profileLabel(String? profile) {
    final trimmed = profile?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }
}

/// The track's format under its title, as one quiet line: no pills. A press
/// on it opens the whole list, which the ⋯ menu offers too.
class _AudioQualityLine extends StatelessWidget {
  const _AudioQualityLine({required this.properties, required this.onTap});

  final AudioProperties properties;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final summary = properties.summary;
    if (summary.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    // Not a stop of its own for a remote: the ⋯ menu has the same view.
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Text(
          summary,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ),
    );
  }
}

/// Everything about how the track plays, opened the way the player opens its
/// choices.
Future<void> showAudioPlaybackInformation(BuildContext context, AudioProperties properties) {
  return showPlayerChoice(
    context,
    title: context.localized.playerPlaybackInformation,
    builder: (context) {
      final theme = Theme.of(context);
      final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
      final entries = properties.entries(context);
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          if (entries.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Text(context.localized.unknown, style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
            ),
          for (final (name, value) in entries)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Row(
                spacing: 16,
                children: [
                  Expanded(
                    child: Text(name, style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
                  ),
                  Text(value, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500)),
                ],
              ),
            ),
        ],
      );
    },
  );
}

/// Reports its child's laid-out height after each frame it changes.
class _MeasureHeight extends StatefulWidget {
  const _MeasureHeight({required this.onHeight, required this.child});

  final ValueChanged<double> onHeight;
  final Widget child;

  @override
  State<_MeasureHeight> createState() => _MeasureHeightState();
}

class _MeasureHeightState extends State<_MeasureHeight> {
  double? _last;

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final height = context.size?.height;
      if (height == null || height == _last) return;
      _last = height;
      widget.onHeight(height);
    });
    return widget.child;
  }
}
