// Overviews in the places that show a few clamped lines of one style -
// episode rows, banners, guides - read as their words. They were plain Text,
// and showed the asterisks of a Markdown overview and the tags of an HTML one.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/artist_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/login/login_screen_credentials.dart';
import 'package:chudder/screens/shared/media/episode_details_list.dart';
import 'package:chudder/widgets/shared/safe_html.dart';

import '../dpad/dpad_walk.dart';
import '../helpers/rich_text_spans.dart';

const _marked = '**Bold** start, <i>tagged</i> middle &amp; [a link](https://example.org) end.';

EpisodeModel _episode(int episode, String summary) => EpisodeModel(
  seriesName: 'Show',
  season: 1,
  episode: episode,
  episodeEnd: null,
  name: 'Episode $episode',
  id: 'show-1-$episode',
  overview: OverviewModel(summary: summary),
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
  group('OverviewReading.plain', () {
    test('marks and tags go, entities are decoded', () {
      expect(OverviewReading.plain(_marked), 'Bold start, tagged middle & a link end.');
    });

    test('paragraphs, breaks and list items keep their own lines', () {
      expect(
        OverviewReading.plain('One\nstill one.\n\nTwo<br>three\n\n- a\n- b'),
        'One still one.\nTwo\nthree\n• a\n• b',
      );
      expect(OverviewReading.plain('<p>First</p><p>Second</p>'), 'First\nSecond');
    });

    test('what SafeHtml drops stays out of the words too', () {
      final plain = OverviewReading.plain('Before <script>steal()</script><iframe>frame text</iframe> after');
      expect(plain, isNot(contains('steal')));
      expect(plain, isNot(contains('frame text')));
      expect(plain, startsWith('Before'));
      expect(plain, endsWith('after'));
    });

    test('plain text stays as it is', () {
      expect(OverviewReading.plain('  A film about a film.  '), 'A film about a film.');
      expect(OverviewReading.plain('A < b & c > d, 5*3 = 15'), 'A < b & c > d, 5*3 = 15');
      expect(OverviewReading.plain(''), '');
    });

    test('a string is read once, then kept', () {
      final text = '**Kept** ${DateTime.now().microsecondsSinceEpoch}';
      expect(identical(OverviewReading.plain(text), OverviewReading.plain(text)), isTrue);
      expect(identical(OverviewReading.html(text), OverviewReading.html(text)), isTrue);
    });
  });

  testWidgets('OverviewText keeps its clamp and ellipsis', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: OverviewText(_marked, maxLines: 2, overflow: TextOverflow.ellipsis)),
    );
    final text = tester.widget<Text>(find.byType(Text));
    expect(text.data, 'Bold start, tagged middle & a link end.');
    expect(text.maxLines, 2);
    expect(text.overflow, TextOverflow.ellipsis);
  });

  testWidgets('an episode row shows the summary as words, not marks', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final episodes = [_episode(1, _marked), _episode(2, 'Plain.')];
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
    final all = drawnText(tester);
    expect(all, contains('Bold start, tagged middle & a link end.'));
    for (final mark in ['**', '<i>', '&amp;', '](']) {
      expect(all, isNot(contains(mark)), reason: mark);
    }
  });

  // The login page's message was read as HTML only, so a Markdown one showed
  // its asterisks; jellyfin-web reads it as Markdown with HTML let through.
  testWidgets('the server login message reads Markdown and HTML', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ServerLoginMessage('**Welcome** to the server.<br><i>Be nice</i>'))),
    );
    await tester.pumpAndSettle();
    final all = drawnText(tester);
    expect(all, contains('Welcome'));
    expect(all, contains('Be nice'));
    for (final mark in ['**', '<br>', '<i>']) {
      expect(all, isNot(contains(mark)), reason: mark);
    }
    expect(drawnStyleOf(tester, 'Welcome')?.fontWeight, FontWeight.bold);
  });

  // An artist's line under its name in lists and banners is its overview, and
  // the native player's title card shows an item's overview as plain text:
  // both printed the marks and the tags.
  test('an artist line and the native player read the overview as words', () {
    const artist = ArtistModel(
      name: 'Artist',
      id: 'artist',
      overview: OverviewModel(summary: _marked),
      parentId: null,
      playlistId: null,
      images: null,
      childCount: null,
      primaryRatio: null,
      userData: UserData(),
    );
    expect(artist.subText, 'Bold start, tagged middle & a link end.');
    expect(artist.toSimpleItem(null).overview, 'Bold start, tagged middle & a link end.');
    expect(_episode(1, '').toSimpleItem(null).overview, '');
  });
}
