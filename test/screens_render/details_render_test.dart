// The details pages: a film, a show (seasons and episodes), a season, an
// episode, a person, a collection, an album and an artist - at the top, and a
// film and a show scrolled down to what is under the header.

import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/shared/media/components/music_play_button.dart';

import 'harness/screen_app.dart';

void main() {
  const pages = {
    'details_movie': ('movie-0', 'The Lantern Keeper'),
    'details_series': ('show-0', 'The Night Ferry'),
    'details_season': ('season-0-2', 'The Night Ferry'),
    'details_episode': ('ep-0-2-3', 'Passenger Manifest'),
    'details_person': ('person-0', 'Maya Lindqvist'),
    'details_collection': ('boxset-0', 'The Northlight Collection'),
    'details_album': ('album-0-0', 'Harbour Songs'),
    'details_artist': ('artist-0', 'The Paper Lanterns'),
  };
  for (final MapEntry(key: screen, value: (id, title)) in pages.entries) {
    renderScreen(screen, (r) async {
      await r.open('/details?id=$id');
      expect(find.textContaining(title), findsWidgets);
      await r.capture(screen);
      // A season's page names its season, not only the show.
      if (screen == 'details_season') expect(find.text('Season 2'), findsWidgets);
      // On a remote a music page opens on its Play, lit the look's way.
      if (r.size.isTv && (screen == 'details_album' || screen == 'details_artist')) {
        final focused = FocusManager.instance.primaryFocus?.context;
        expect(focused?.findAncestorWidgetOfExactType<MusicPlayButton>(), isNotNull,
            reason: '$screen should open with Play selected');
      }
      if (screen == 'details_movie' || screen == 'details_series' || screen == 'details_collection') {
        await r.scroll(r.size.size.height * 0.8);
        await r.capture('${screen}_lower');
      }
    });
  }
}
