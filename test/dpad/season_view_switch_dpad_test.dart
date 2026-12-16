// The show page's switch between the episode row and the episode list, by
// remote. On a d-pad the row hides the bar above it (the focus says where you
// are), so the switch stands at the end of the season choices under the row;
// in the list it is in the bar above, beside the season picker. Pressed, it
// keeps the focus on itself in its new place, and the list it opens is walked
// like any other.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/screens/details_screens/show_detail_screen.dart';
import 'package:chudder/screens/shared/media/episode_details_list.dart';
import 'package:chudder/screens/shared/media/episode_posters.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_body.dart';
import 'package:chudder/widgets/shared/focus_row.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

class _NoSync extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoSync() : super(SyncSettingsModel());

  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

EpisodeModel _episode(int season, int episode) => EpisodeModel(
  seriesName: 'Show',
  season: season,
  episode: episode,
  episodeEnd: null,
  name: 'Episode $season-$episode',
  id: 'show-$season-$episode',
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

/// The episode section the show page builds, with the page's state round it.
class _Page extends StatefulWidget {
  const _Page({required this.episodes});

  final List<EpisodeModel> episodes;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  EpisodeDetailsViewType view = EpisodeDetailsViewType.row;
  int? season = 1;

  @override
  Widget build(BuildContext context) {
    final inSeason = widget.episodes.where((e) => season == null || e.season == season).toList();
    return FocusTraversalGroup(
      policy: GlobalFallbackTraversalPolicy(),
      child: CustomScrollView(
        slivers: [
          ShowEpisodeSection(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            label: 'Episodes',
            allEpisodes: widget.episodes,
            seasonEpisodes: inSeason,
            seasons: const [],
            selectedEpisode: inSeason.first,
            selectedSeason: season,
            viewType: view,
            onViewTypeChanged: (value) => setState(() => view = value),
            onSeasonChanged: (value) => setState(() => season = value),
            onEpisodeSelected: (_) {},
            onPlayEpisode: (_) {},
          ),
        ],
      ),
    );
  }
}

Finder _segment(EpisodeDetailsViewType type) =>
    find.descendant(of: find.byType(EpisodeViewTypeButton), matching: find.byType(LookButton)).at(type.index);

bool _focusedIn(Finder finder) {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  final target = finder.evaluate().single;
  if (identical(focused, target)) return true;
  var found = false;
  (focused as Element).visitAncestorElements((ancestor) {
    found = identical(ancestor, target);
    return !found;
  });
  return found;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> _press(WidgetTester tester, EpisodeDetailsViewType type) async {
  focusNodeIn(_segment(type)).requestFocus();
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.select);
  await _settle(tester);
}

void main() {
  late SharedPreferences preferences;
  List<Override> overrides() => [
    sharedPreferencesProvider.overrideWithValue(preferences),
    syncProvider.overrideWith((ref) => _NoSync()),
    ...playerFakes,
  ];
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });

  for (final seasons in [2, 1]) {
    final label = seasons == 1 ? 'a show of one season' : 'a show of two seasons';
    final episodes = [
      for (var s = 1; s <= seasons; s++)
        for (var e = 1; e <= 4; e++) _episode(s, e),
    ];

    testWidgets('$label: the switch is reached from the row, and the row from it', (tester) async {
      await pumpDpad(
        tester,
        overrides: overrides(),
        child: _Page(episodes: episodes),
      );
      expect(find.byType(EpisodeViewTypeButton), findsOneWidget, reason: 'the switch is there on a d-pad');
      Focus.of(tester.element(find.textContaining('Episode 1-1').first)).requestFocus();
      await _settle(tester);
      final walk = await walkDpad(tester);
      for (final type in EpisodeDetailsViewType.values) {
        expect(
          walk.reached.contains(focusNodeIn(_segment(type))),
          isTrue,
          reason: '${type.name}\n${walk.moves.join('\n')}',
        );
      }
      // Under the row, as the season choices are: down from an episode, and
      // on along the seasons to the switch at their end.
      Focus.of(tester.element(find.textContaining('Episode 1-1').first)).requestFocus();
      await _settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await _settle(tester);
      if (seasons > 1) {
        expect(
          _focusedIn(find.ancestor(of: find.text('All'), matching: find.byType(FocusRow)).first),
          isTrue,
          reason: 'down from the row lands on the seasons',
        );
        for (var press = 0; press < 4 && !_focusedIn(find.byType(EpisodeViewTypeButton)); press++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await _settle(tester);
        }
      }
      expect(_focusedIn(find.byType(EpisodeViewTypeButton)), isTrue, reason: 'the switch follows the seasons');
      await expectPress(
        tester,
        from: _segment(EpisodeDetailsViewType.row),
        key: LogicalKeyboardKey.arrowUp,
        to: find.byType(EpisodePoster),
      );
    });

    testWidgets('$label: the switch keeps the focus both ways, and the list is walked', (tester) async {
      await pumpDpad(
        tester,
        overrides: overrides(),
        child: _Page(episodes: episodes),
      );
      await _press(tester, EpisodeDetailsViewType.list);
      expect(find.byType(EpisodeDetailsList), findsOneWidget, reason: 'the list is open');
      expect(_focusedIn(_segment(EpisodeDetailsViewType.list)), isTrue, reason: 'the focus stays on the switch');

      final walk = await walkDpad(tester);
      for (final e in episodes.where((e) => e.season == 1)) {
        expect(
          walk.reachedLabels.any((l) => l.contains(e.name)),
          isTrue,
          reason: '${e.name}\n${walk.moves.join('\n')}',
        );
      }
      expect(walk.reached.contains(focusNodeIn(_segment(EpisodeDetailsViewType.row))), isTrue);
      // The list starts under the switch.
      await expectPress(
        tester,
        from: _segment(EpisodeDetailsViewType.list),
        key: LogicalKeyboardKey.arrowDown,
        to: find.ancestor(of: find.textContaining('Episode 1-1').first, matching: find.byType(Focus)).last,
      );

      await _press(tester, EpisodeDetailsViewType.row);
      expect(find.byType(EpisodeDetailsList), findsNothing, reason: 'the row is back');
      expect(_focusedIn(_segment(EpisodeDetailsViewType.row)), isTrue, reason: 'the focus stays on the switch');
    });
  }
}
