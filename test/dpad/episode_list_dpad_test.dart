// A show's episode list by remote: every row and its play button is a stop,
// and down walks from one episode to the next.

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

void main() {
  testWidgets('every episode and its play button, by remote', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final episodes = [for (var e = 1; e <= 4; e++) _episode(e)];
    final opened = <String>[];
    await pumpDpad(
      tester,
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
      child: SingleChildScrollView(
        child: EpisodeDetailsList(
          episodes: episodes,
          selectedEpisode: episodes[1],
          onEpisodeTap: (episode) => opened.add(episode.id),
          onPlayEpisode: (episode) => opened.add('play ${episode.id}'),
        ),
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
      child: SingleChildScrollView(
        child: EpisodeDetailsList(
          episodes: episodes,
          selectedEpisode: episodes[0],
          onEpisodeTap: (_) {},
          onPlayEpisode: (_) {},
        ),
      ),
    );

    // Which episode the focused stop belongs to, read from the text under it.
    int? inFocus() {
      final context = FocusManager.instance.primaryFocus?.context;
      if (context == null) return null;
      for (final episode in episodes) {
        final under = find.descendant(
          of: find.byElementPredicate((element) => element == context),
          matching: find.textContaining(episode.name),
        );
        if (under.evaluate().isNotEmpty) return episode.episode;
      }
      return null;
    }

    Focus.of(tester.element(find.textContaining(episodes.first.name).first)).requestFocus();
    await tester.pumpAndSettle();
    final seen = <int>[?inFocus()];
    for (var press = 0; press < 10 && seen.lastOrNull != episodes.length; press++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final episode = inFocus();
      if (episode != null && episode != seen.lastOrNull) seen.add(episode);
    }
    expect(seen, [1, 2, 3, 4]);
  });
}
