import 'package:flutter/material.dart';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/items/artist_model.dart';
import 'package:chudder/models/playback/playback_queue_source.dart';
import 'package:chudder/providers/items/artist_details_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/details_screens/tracks_detail_screen.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/media/components/music_play_button.dart';
import 'package:chudder/screens/shared/media/poster_row.dart';
import 'package:chudder/screens/shared/media/track_list.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/color_extensions.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/selectable_icon_button.dart';
import 'package:chudder/screens/shared/look_style.dart';

class ArtistDetailScreen extends ConsumerStatefulWidget {
  final ArtistModel item;
  const ArtistDetailScreen({required this.item, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _ArtistDetailScreenState();
}

class _ArtistDetailScreenState extends ConsumerState<ArtistDetailScreen> {
  ArtistDetailsNotifier get provider => ref.read(artistDetailsProvider(widget.item.id).notifier);

  @override
  Widget build(BuildContext context) {
    final artist = ref.watch(artistDetailsProvider(widget.item.id));
    final current = artist ?? widget.item;

    final placeHolder = Text(
      current.name,
      // The weight as a variation too: the display styles carry a fixed
      // 'wght' one, which beats fontWeight, and the name came out light.
      style: Theme.of(context).textTheme.displayLarge?.copyWith(
        fontWeight: FontWeight.bold,
        fontVariations: const [FontVariation('wght', 700)],
      ),
      textAlign: TextAlign.center,
    );

    final derivePosterColor = ref.watch(clientSettingsProvider.select((value) => value.dynamicPosterColors));
    final backgroundColor = derivePosterColor
        ? current.name.toColor.harmonizeWith(Theme.of(context).colorScheme.surface)
        : Theme.of(context).colorScheme.surface;

    final isFavourite = artist?.userData.isFavourite == true;
    final compactActions = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;

    final surface = Theme.of(context).colorScheme.surface;

    final favoriteTracks = artist?.favoriteTracks ?? [];

    return DetailScaffold(
      label: current.name,
      item: current,
      backgroundColor: backgroundColor.withAlpha(80),
      backDrops: artist?.getPosters,
      onRefresh: () async {
        await provider.fetchDetails(widget.item);
      },
      actions: (context) => current.generateActions(
        context,
        ref,
        exclude: {ItemActions.details},
      ),
      content: (detailsContext, padding) {
        final tracks = current.tracks;
        final albums = current.albums;

        return Padding(
          padding: EdgeInsets.only(bottom: 64 + MediaQuery.paddingOf(context).bottom),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: MediaQuery.of(context).size.height / 3),
              // The name and the buttons stand in a fade from the artwork
              // into the page, as every other hero's do: the list below used
              // to start in a hard edge across the picture.
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0, 0.45, 0.85, 1],
                    colors: [
                      surface.withValues(alpha: 0),
                      surface.withValues(alpha: 0.35),
                      surface.withValues(alpha: 0.9),
                      surface,
                    ],
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                  Padding(
                    padding: padding.copyWith(bottom: 0, top: 0),
                    child: Container(
                      height: 200,
                      width: double.infinity,
                      alignment: Alignment.center,
                      child: FladderImage(
                        image: artist?.getPosters?.logo,
                        placeHolder: placeHolder,
                        disableBlur: true,
                        imageErrorBuilder: (context, error, stackTrace) => placeHolder,
                        alignment: Alignment.bottomCenter,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  Padding(
                    padding: padding,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Wrap(
                        // Centred under the name at every size, which is
                        // centred in its box: started, the two sat apart.
                        alignment: WrapAlignment.center,
                        runAlignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.start,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          // The page's opening focus on a remote, as the
                          // album's is: without it nothing on the page was lit.
                          MusicPlayButton(
                            autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
                            onTap: () async {
                              await current.playLatestTracks(detailsContext, ref, shuffleEnabled: false);
                            },
                          ),
                          SelectableIconButton(
                            onPressed: () async {
                              await current.playLatestTracks(detailsContext, ref, shuffleEnabled: true);
                            },
                            icon: IconsaxPlusLinear.shuffle,
                            // Named where there is room; on a phone the four
                            // did not fit one line and the heart wrapped onto
                            // a row of its own.
                            label: compactActions ? null : context.localized.audioPlayerShuffle,
                            tooltip: context.localized.audioPlayerShuffle,
                          ),
                          SelectableIconButton(
                            onPressed: () => showTracksDetailsScreen(
                              context: detailsContext,
                              item: current,
                              ref: ref,
                              queueSource: ArtistInstantMixQueueSource(
                                artistId: current.id,
                                limit: 200,
                              ),
                            ),
                            icon: IconsaxPlusLinear.blend_2,
                            label: compactActions ? null : context.localized.instantMix,
                            tooltip: context.localized.instantMix,
                          ),
                          SelectableIconButton(
                            onPressed: () async {
                              await ref.read(userProvider.notifier).setAsFavorite(!isFavourite, artist?.id ?? "");
                            },
                            selected: isFavourite,
                            // The favourite red when on, as on a film's page,
                            // not the accent fill Play wears beside it.
                            backgroundColor: isFavourite ? kFavouriteRed : null,
                            iconColor: isFavourite ? Colors.white : null,
                            tooltip: isFavourite ? context.localized.removeAsFavorite : context.localized.addAsFavorite,
                            selectedIcon: IconsaxPlusBold.heart,
                            icon: IconsaxPlusLinear.heart,
                          ),
                        ],
                      ),
                    ),
                  ),
                  ],
                ),
              ),
              Container(
                color: Theme.of(detailsContext).colorScheme.surface,
                constraints: BoxConstraints(
                  minHeight: MediaQuery.sizeOf(detailsContext).height,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    const SizedBox(height: 16),
                    if (tracks.isNotEmpty) ...[
                      Padding(
                        padding: padding,
                        child: Row(
                          spacing: 16,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Flexible(
                              child: TrackList(
                                title: context.localized.latest,
                                tracks: tracks.take(8).toList(),
                                enableSorting: false,
                                showSyncStatus: true,
                                onTrackPlayTap: (track) =>
                                    current.playLatestTracks(detailsContext, ref, startTrack: track),
                                onTrackArtistTap: (_) => current.parentBaseModel.navigateTo(detailsContext),
                                onPlaySelected: (selected) => selected.play(detailsContext, ref),
                                onAddToQueueSelected: (selected) async {
                                  await ref.read(videoPlayerProvider.notifier).addToTemporaryQueue(selected);
                                  if (detailsContext.mounted) {
                                    FladderSnack.show(
                                      detailsContext.localized.addedToQueue(selected.length),
                                      context: detailsContext,
                                    );
                                  }
                                },
                                onTrackSecondaryTap: (track, details) {
                                  track.showDetailsMenu(
                                    context,
                                    ref,
                                    details.globalPosition,
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (albums.isNotEmpty)
                      PosterRow(
                        posters: albums,
                        label: context.localized.discography,
                        contentPadding: padding,
                        showSyncStatus: true,
                      ),
                    if (favoriteTracks.isNotEmpty)
                      PosterRow(
                        posters: favoriteTracks,
                        label: context.localized.youLiked,
                        onLabelClick: () async {
                          await showTracksDetailsScreen(
                            context: detailsContext,
                            item: current,
                            ref: ref,
                            queueSource: ArtistFavoriteQueueSource(
                              artistId: current.id,
                              limit: 300,
                            ),
                          );
                        },
                        contentPadding: padding,
                        showSyncStatus: true,
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
