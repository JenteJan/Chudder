import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/every_copy.dart';
import 'package:chudder/providers/related_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/media/poster_grid.dart';
import 'package:chudder/screens/video_player/components/player_side_panel.dart';
import 'package:chudder/screens/video_player/components/video_player_episodes.dart';
import 'package:chudder/screens/video_player/components/video_player_queue.dart';
import 'package:chudder/util/localization_helper.dart';

/// What the list under the picture of a phone held upright shows.
enum PortraitList { episodes, queue, related }

/// The show's episodes for an episode; otherwise what is queued after it, and
/// with nothing queued, what the server finds like it - a film played on its
/// own left the list empty.
PortraitList portraitListFor(PlaybackModel? model) {
  if (canBrowseEpisodes(model)) return PortraitList.episodes;
  if (canShowPlayerQueue(model)) return PortraitList.queue;
  return PortraitList.related;
}

/// What the server finds like [id] - the details page's "Related" row, asked
/// for once per item while the player shows it.
final playerRelatedProvider = FutureProvider.autoDispose.family<List<ItemBaseModel>, String>((ref, id) async {
  final response = await ref.read(relatedUtilityProvider).relatedContent(id);
  return response.body ?? const [];
});

/// The related titles as part of the page, under the picture on a phone held
/// upright: the details page's posters, in a grid the width of the screen.
/// [onOpen] is given the one tapped; the player opens its page.
class PlayerRelatedInline extends ConsumerWidget {
  const PlayerRelatedInline({required this.onOpen, super.key});

  final void Function(ItemBaseModel item) onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = ref.watchEveryCopy(playBackModel, (value) => value?.item);
    if (item == null) return const SizedBox.shrink();
    // An episode stands for its show, as the next-up suggestion has it.
    final sourceId = item is EpisodeModel ? (item.parentId ?? item.id) : item.id;
    final related = (ref.watch(playerRelatedProvider(sourceId)).asData?.value ?? const <ItemBaseModel>[])
        .where((related) => related.id != item.id && related.id != sourceId)
        .toList();
    // Nothing while it loads, and nothing for a server with nothing to say
    // (or offline): an empty heading is worse than none.
    if (related.isEmpty) return const SizedBox.shrink();
    return PlayerSidePanel(
      embedded: true,
      header: PlayerSidePanelHeader(title: context.localized.related, subtitle: '', showClose: false),
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.paddingOf(context).bottom),
            sliver: SliverPosterGrid(
              key: const Key('player-related'),
              posters: related,
              onPressed: (_, poster) => onOpen(poster),
            ),
          ),
        ],
      ),
    );
  }
}
