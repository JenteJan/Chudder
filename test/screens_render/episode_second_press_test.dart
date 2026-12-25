// On a show's page the first press on an episode picks it; the picked one
// wears the play glyph, and a press on it plays it.

import 'package:flutter_test/flutter_test.dart';

import 'package:flutter/widgets.dart';


import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/video_stream_model.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/media/components/card_hover_controls.dart';
import 'package:chudder/screens/shared/media/episode_posters.dart';

import 'harness/screen_app.dart';

/// Notes what it was asked to play, and plays nothing.
class _Spy extends PlaybackModelHelper {
  _Spy({required super.ref, required this.asked});
  final List<String> asked;

  @override
  Future<PlaybackModel?> createPlaybackModel(
    BuildContext? context,
    ItemBaseModel? item, {
    PlaybackModel? oldModel,
    List<ItemBaseModel>? libraryQueue,
    PlaybackQueueSource? queueSource,
    bool showPlaybackOptions = false,
    PlaybackType? forcedPlaybackType,
    Duration? startPosition,
    bool itemIsFresh = false,
    bool preferDownloaded = false,
    bool startAheadOfFullItem = false,
    bool openLiveStream = true,
  }) async {
    if (item != null) asked.add(item.id);
    return null;
  }
}

void main() {
  renderScreen('episode_second_press', sizes: [ScreenSize.tv], (r) async {
    final asked = <String>[];
    await r.open(
      '/details?id=show-0',
      overrides: [
        playbackModelHelper.overrideWith((ref) => _Spy(ref: ref, asked: asked)),
      ],
    );
    await r.settle(rounds: 16);

    Finder posterOf(bool picked) => find.byWidgetPredicate(
      (w) => w is EpisodePoster && w.tapPlays == picked,
    );
    expect(
      posterOf(true),
      findsOneWidget,
      reason: 'no episode wears the play glyph',
    );
    expect(
      find.descendant(of: posterOf(true), matching: find.byType(CardHoverPlay)),
      findsOneWidget,
      reason: 'the picked episode shows no play glyph',
    );
    final picked = r.tester.widget<EpisodePoster>(posterOf(true)).episode.id;

    // Another episode: the first press picks it, and plays nothing.
    final other = posterOf(false).first;
    final otherId = r.tester.widget<EpisodePoster>(other).episode.id;
    await r.tester.ensureVisible(other);
    await r.settle(rounds: 4);
    await r.tester.tap(other, warnIfMissed: false);
    await r.settle(rounds: 8);
    expect(
      r.tester.widget<EpisodePoster>(posterOf(true)).episode.id,
      otherId,
      reason: 'the press did not pick it',
    );
    expect(
      r.tester.widget<EpisodePoster>(posterOf(true)).episode.id,
      isNot(picked),
    );
    expect(
      r.container.read(playerOpeningProvider),
      isNull,
      reason: 'the first press played it',
    );
    expect(asked, isEmpty, reason: 'the first press played it');

    // The second press plays it.
    await r.tester.tap(posterOf(true), warnIfMissed: false);
    await r.settle(rounds: 8);
    expect(asked, [otherId], reason: 'the second press did not play it');
    expect(r.tester.widget<EpisodePoster>(posterOf(true)).episode.id, otherId);
  });
}
