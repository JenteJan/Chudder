// The related titles under the picture of a phone held upright, by remote:
// every poster in the grid is a stop, and pressing one opens it. The upright
// player itself never meets a d-pad (a remote means a television, which keeps
// the overlay), but a keyboard on a phone walks the same focus.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/related_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/video_player_related.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

EpisodeModel _item(String show) => EpisodeModel(
  seriesName: show,
  season: 1,
  episode: 1,
  episodeEnd: null,
  name: 'Pilot of $show',
  id: '$show-1',
  overview: const OverviewModel(),
  parentId: show,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: null,
  canDelete: null,
);

class _Related extends RelatedNotifier {
  _Related(Ref ref) : super(ref: ref);

  @override
  Future<Response<List<ItemBaseModel>>> relatedContent(String itemId) async =>
      Response(http.Response('', 200), [for (var i = 1; i <= 6; i++) _item('other-$i')]);
}

void main() {
  testWidgets('the related grid: every poster by remote, and OK opens it', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final film = _item('alone');
    final opened = <String>[];
    await pumpDpad(
      tester,
      size: const Size(412, 915),
      overrides: [
        ...playerFakes,
        sharedPreferencesProvider.overrideWithValue(preferences),
        relatedUtilityProvider.overrideWith(_Related.new),
        playBackModel.overrideWith(
          (ref) => DirectPlaybackModel(
            item: film,
            media: const Media(url: 'film'),
            queue: [film],
          ),
        ),
      ],
      child: PlayerRelatedInline(onOpen: (item) => opened.add(item.id)),
    );
    // Into the grid, as arriving from the playing choices above it.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 150));

    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(PlayerRelatedInline));
    expect(walk.reached.length, greaterThanOrEqualTo(6), reason: 'a stop for each of the six posters');

    final focused = FocusManager.instance.primaryFocus;
    expect(focused?.context, isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 600));
    expect(opened, hasLength(1));
  });
}
