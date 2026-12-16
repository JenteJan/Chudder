// A show's episodes as a list: the player's compact rows - a small still,
// "3. Title", how long, two lines of summary and a play button - instead of a
// card with a full-width still per episode.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/shared/media/episode_details_list.dart';
import 'package:chudder/screens/video_player/components/player_side_panel.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('details_series_list', sizes: [ScreenSize.phone, ScreenSize.desktop], (r) async {
    await r.open('/details?id=show-0');
    final toList = find.byTooltip('List', skipOffstage: false);
    await r.tester.ensureVisible(toList.first);
    // The page is a sliver list: a jump lays it out again on the next frame,
    // not at once as a single scrolled box did.
    await r.tester.pump();
    await r.tester.tap(toList.first);
    await r.settle();
    expect(find.byType(EpisodeDetailsList), findsOneWidget);
    await r.tester.ensureVisible(find.byType(EpisodeDetailsList));
    await r.settle(rounds: 4);
    await r.capture('details_series_list');

    final stills = find.descendant(of: find.byType(EpisodeDetailsList), matching: find.byType(PlayerPanelStill));
    expect(stills, findsWidgets);
    // A still the size of the player's, not the width of the screen.
    expect(r.tester.getSize(stills.first).width, lessThan(200));
    expect(
      find.descendant(of: find.byType(EpisodeDetailsList), matching: find.byIcon(Icons.more_vert_rounded)),
      findsNothing,
    );
  });
}
