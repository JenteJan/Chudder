// Right from the play button on a film's artwork is what stands beside the
// row's own play button: Watch later, and after it the version picker on a
// film with two versions.
// Nothing stands on the artwork button's line, and the remote went past the
// whole header to the Related row.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/screens/labels/label_actions.dart';
import 'package:chudder/screens/shared/media/components/media_play_button.dart';
import 'package:chudder/screens/shared/media/components/track_picker_button.dart';

import '../screens_render/harness/screen_app.dart';

void main() {
  renderScreen('details_artwork_right', sizes: [ScreenSize.tv], (r) async {
    final film = r.cat.byId['movie-0']!;
    final source = film.mediaSources!.first;
    r.cat.byId['movie-0'] = film.copyWith(
      // Not started, as in the report: a film with progress has its restart
      // button beside the row's play, and right goes there.
      userData: film.userData?.copyWith(playbackPositionTicks: 0, playedPercentage: 0),
      mediaSources: [
        source.copyWith(id: 'movie-0', name: '4K HEVC'),
        source.copyWith(id: 'movie-0-720', name: '720p'),
      ],
    );
    await r.open('/details?id=movie-0');
    await r.settle(rounds: 8);

    bool holds(Finder target) {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused == null) return false;
      return find.descendant(of: target, matching: find.byWidget(focused.widget)).evaluate().isNotEmpty;
    }

    final plays = find.byType(MediaPlayButton);
    expect(plays, findsNWidgets(2), reason: 'one on the artwork, one in the row');
    // Which is which by where they stand: the artwork's is the higher.
    final ordered = [plays.at(0), plays.at(1)]
      ..sort((a, b) => r.tester.getTopLeft(a).dy.compareTo(r.tester.getTopLeft(b).dy));
    final (artwork, row) = (ordered[0], ordered[1]);
    expect(holds(artwork), isTrue, reason: 'the page opens on the artwork play button');

    final versions = find.byWidgetPredicate(
      (w) => w is TrackPickerButton && w.kind == TrackPickerKind.version && !w.standIn,
    );
    expect(versions, findsOneWidget);

    await press(r, LogicalKeyboardKey.arrowRight);
    expect(
      holds(find.byType(WatchLaterButton)),
      isTrue,
      reason: 'right lands on ${FocusManager.instance.primaryFocus}',
    );
    await press(r, LogicalKeyboardKey.arrowRight);
    expect(holds(versions), isTrue, reason: 'right lands on ${FocusManager.instance.primaryFocus}');

    // And back: left past Watch later is the row's play button, not the
    // artwork's, as it would be from anywhere else on the row.
    await press(r, LogicalKeyboardKey.arrowLeft);
    await press(r, LogicalKeyboardKey.arrowLeft);
    expect(holds(row), isTrue, reason: 'left lands on ${FocusManager.instance.primaryFocus}');
  });
}
