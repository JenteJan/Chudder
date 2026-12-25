import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/playback/playback_queue_source.dart';
import 'package:chudder/screens/shared/media/track_list.dart';
import 'package:chudder/util/action_site.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/selectable_icon_button.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';
import 'package:chudder/widgets/shared/empty_state.dart';
Future<void> showTracksDetailsScreen({
  required BuildContext context,
  required ItemBaseModel item,
  required WidgetRef ref,
  required PlaybackQueueSource queueSource,
}) async {
  await showTvDialog(
    context: context,
    builder: (context) => TracksDetailsScreen(
      item: item,
      queueSource: queueSource,
    ),
  );
}

class TracksDetailsScreen extends ConsumerStatefulWidget {
  final ItemBaseModel item;
  final PlaybackQueueSource queueSource;
  const TracksDetailsScreen({
    super.key,
    required this.item,
    required this.queueSource,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _TracksDetailsScreenState();
}

class _TracksDetailsScreenState extends ConsumerState<TracksDetailsScreen> {
  List<AudioModel> tracks = [];
  bool isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadTracks();
  }

  Future<void> _loadTracks() async {
    try {
      final fetchedTracks = await widget.queueSource.fetchQueue(ref.read);
      setState(() {
        tracks = fetchedTracks.whereType<AudioModel>().toList();
      });
    } finally {
      setState(() {
        isLoading = false;
      });
    }
  }

  /// Plays the songs listed here, as they are listed: asked for again, an
  /// instant mix was another mix, and always began at its first song.
  Future<void> _play(BuildContext context, {AudioModel? from}) async {
    await playAudioQueue(ActionSite.of(context), tracks, first: from, queueSource: widget.queueSource);
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final label = switch (widget.queueSource) {
      ArtistInstantMixQueueSource _ ||
      AlbumInstantMixQueueSource _ ||
      AudioInstantMixQueueSource _ =>
        context.localized.instantMixBy(widget.item.name),
      ArtistFavoriteQueueSource _ => context.localized.favoritesOf(widget.item.name),
      _ => context.localized.latestTracksBy(widget.item.name),
    };
    return LookDialog(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          spacing: 16,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.headlineLarge,
                  ),
                ),
                SelectableIconButton(
                  onPressed: isLoading || tracks.isEmpty
                      ? null
                      : () => _play(context),
                  selected: false,
                  iconWidget: const ChudderPlayIcon(),
                ),
              ],
            ),
            if (isLoading)
              const Center(child: LookSpinner())
            else if (tracks.isEmpty)
              EmptyState(dense: true, icon: IconsaxPlusLinear.music_playlist, title: context.localized.queueIsEmpty)
            else
              Flexible(
                child: SingleChildScrollView(
                  child: TrackList(
                    tracks: tracks,
                    showHeader: false,
                    onTrackPlayTap: (track) => _play(context, from: track),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
