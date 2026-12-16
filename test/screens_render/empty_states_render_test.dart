// The app's one empty state where a page has nothing to show: a search that
// found nothing says what it looked for and offers nothing to play, and a
// guide without channels says so instead of spinning for good.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/widgets/shared/empty_state.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('library search without results', sizes: const [ScreenSize.desktop], (r) async {
    await r.open('/dashboard');
    await r.push(LibrarySearchRoute(parentId: const ['lib-movies'], query: 'zzqxv'));
    await r.settle();
    // What was searched for, not a bare "no items".
    expect(find.text('Nothing found for “zzqxv”'), findsOneWidget);
    expect(find.text('No items to show'), findsNothing);
    // And nothing to play: play and shuffle are gone with the posters.
    expect(find.byTooltip('Play items'), findsNothing);
    expect(find.text('Shuffle and play items'), findsNothing);
  });

  renderScreen('live tv without channels', sizes: const [ScreenSize.desktop], (r) async {
    r.cat.byId.removeWhere((_, item) => item.type == BaseItemKind.tvchannel);
    await r.open('/libraries/live-tv?viewId=lib-livetv');
    expect(find.byType(EmptyState), findsOneWidget);
    expect(find.byType(LookSpinner), findsNothing, reason: 'no channels is an answer, not a wait');
  });
}
