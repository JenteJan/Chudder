// A show's episode list by remote: every row and its play button is a stop,
// and down walks from one episode to the next. The list is a sliver: in a
// hundred-episode season only the rows near the screen are built, and a
// remote still walks down to the last one, each brought into view.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/shared/media/episode_details_list.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_body.dart';
import 'package:chudder/widgets/shared/sticky_heading.dart';

import 'dpad_walk.dart';

EpisodeModel _episode(int episode) => EpisodeModel(
  seriesName: 'Show',
  season: 1,
  episode: episode,
  episodeEnd: null,
  name: 'Episode $episode',
  id: 'show-1-$episode',
  overview: const OverviewModel(summary: 'What happens in it.'),
  parentId: 'show',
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

/// Which episode the focused stop belongs to, read from the text under it.
int? _inFocus(List<EpisodeModel> episodes) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return null;
  for (final episode in episodes) {
    final under = find.descendant(
      of: find.byElementPredicate((element) => element == context),
      matching: find.text('${episode.episode}. ${episode.name}'),
    );
    if (under.evaluate().isNotEmpty) return episode.episode;
  }
  return null;
}

/// A long season as the show page lays it out: chrome over the top, a header
/// above the list, one scroll view, the detail page's traversal.
Widget _longSeason(List<EpisodeModel> episodes) => FocusTraversalGroup(
  policy: GlobalFallbackTraversalPolicy(),
  child: ChromeInset(
    extent: 100,
    child: CustomScrollView(
      scrollCacheExtent: kPosterCacheExtent,
      slivers: [
        const SliverChromeInset(extent: 100),
        const SliverToBoxAdapter(child: SizedBox(height: 600)),
        EpisodeDetailsList(
          episodes: episodes,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          selectedEpisode: episodes.first,
          onEpisodeTap: (_) {},
          onPlayEpisode: (_) {},
        ),
      ],
    ),
  ),
);

/// The rows built, on screen or in the cache around it.
int _builtRows(List<EpisodeModel> episodes) => episodes
    .where((episode) => find.text('${episode.episode}. ${episode.name}', skipOffstage: false).evaluate().isNotEmpty)
    .length;

void main() {
  testWidgets('every episode and its play button, by remote', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final episodes = [for (var e = 1; e <= 4; e++) _episode(e)];
    final opened = <String>[];
    await pumpDpad(
      tester,
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
      child: CustomScrollView(
        slivers: [
          EpisodeDetailsList(
            episodes: episodes,
            selectedEpisode: episodes[1],
            onEpisodeTap: (episode) => opened.add(episode.id),
            onPlayEpisode: (episode) => opened.add('play ${episode.id}'),
          ),
        ],
      ),
    );
    final walk = await walkDpad(tester);
    for (final episode in episodes) {
      expect(walk.reachedLabels.any((label) => label.contains(episode.name)), isTrue, reason: episode.name);
    }
    // A row and a play button for each.
    expect(walk.reached.where((node) => node is! FocusScopeNode).length, greaterThanOrEqualTo(episodes.length * 2));
  });

  testWidgets('down walks from one episode to the next, in order', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final episodes = [for (var e = 1; e <= 4; e++) _episode(e)];
    await pumpDpad(
      tester,
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
      child: CustomScrollView(
        slivers: [
          EpisodeDetailsList(
            episodes: episodes,
            selectedEpisode: episodes[0],
            onEpisodeTap: (_) {},
            onPlayEpisode: (_) {},
          ),
        ],
      ),
    );

    Focus.of(tester.element(find.textContaining(episodes.first.name).first)).requestFocus();
    await tester.pumpAndSettle();
    final seen = <int>[?_inFocus(episodes)];
    for (var press = 0; press < 10 && seen.lastOrNull != episodes.length; press++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final episode = _inFocus(episodes);
      if (episode != null && episode != seen.lastOrNull) seen.add(episode);
    }
    expect(seen, [1, 2, 3, 4]);
  });

  group('a hundred episodes', () {
    final episodes = [for (var e = 1; e <= 100; e++) _episode(e)];

    testWidgets('only the rows near the screen are built', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      await pumpDpad(
        tester,
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: _longSeason(episodes),
      );
      // A row is about 100 high: the 1080 screen and the 1000 of cache below
      // it hold some twenty, wherever the list is.
      final built = _builtRows(episodes);
      expect(built, inInclusiveRange(1, 25), reason: '$built of 100 rows built at the top');

      final scrollable = tester.state<ScrollableState>(find.byType(Scrollable).first);
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent / 2);
      await tester.pumpAndSettle();
      final middle = _builtRows(episodes);
      expect(middle, inInclusiveRange(1, 35), reason: '$middle of 100 rows built half-way down');
      expect(find.text('1. Episode 1', skipOffstage: false), findsNothing, reason: 'the top is let go');

      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('100. Episode 100'), findsOneWidget);
      expect(_builtRows(episodes), lessThanOrEqualTo(35));
    });

    testWidgets('down walks to the last, each row brought into view clear of the chrome', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      await pumpDpad(
        tester,
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: _longSeason(episodes),
      );
      Focus.of(tester.element(find.text('1. Episode 1'))).requestFocus();
      await tester.pumpAndSettle();
      final seen = <int>[?_inFocus(episodes)];
      for (var press = 0; press < 250 && seen.lastOrNull != episodes.length; press++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        final episode = _inFocus(episodes);
        if (episode != null && episode != seen.lastOrNull) {
          seen.add(episode);
          // On screen, below the chrome over the top.
          final row = tester.getRect(find.byElementPredicate(
            (element) => element == FocusManager.instance.primaryFocus!.context,
          ));
          expect(row.top, greaterThanOrEqualTo(100 - 0.5), reason: 'episode $episode under the chrome');
          expect(row.bottom, lessThanOrEqualTo(tvSize.height + 0.5), reason: 'episode $episode below the screen');
        }
      }
      expect(seen, [for (var e = 1; e <= 100; e++) e]);
      expect(_builtRows(episodes), lessThanOrEqualTo(35));
    });

    testWidgets('a phone\'s own keys are no remote: a row selected after one is not scrolled to', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      await pumpDpad(
        tester,
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: _longSeason(episodes),
      );
      // A touch, then the volume key: Flutter's highlight mode goes to keys,
      // but nothing is steering.
      await tester.tapAt(const Offset(4, 400));
      await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.highlightMode, FocusHighlightMode.traditional);

      final scrollable = tester.state<ScrollableState>(find.byType(Scrollable).first);
      final before = scrollable.position.pixels;
      // Built in the cache below the screen, not on it.
      final below = episodes.lastWhere(
        (episode) => find.text('${episode.episode}. ${episode.name}', skipOffstage: false).evaluate().isNotEmpty,
      );
      Focus.of(tester.element(find.text('${below.episode}. ${below.name}', skipOffstage: false))).requestFocus();
      await tester.pumpAndSettle();
      expect(scrollable.position.pixels, before, reason: 'the page stays where it is');
    });
  });
}
