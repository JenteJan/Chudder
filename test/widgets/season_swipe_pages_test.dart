// A show's episodes as a list on a phone: each season a page, swiped between
// sideways, with the season picker above saying which one is in front. The
// page still scrolls upright, a season's rows are built as they near the
// screen, and nothing changes in the row view, on a wider screen or by remote.

import 'package:flutter/material.dart';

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
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/widgets/shared/sliver_swipe_pages.dart';

import '../dpad/dpad_fakes.dart';
import '../dpad/dpad_walk.dart';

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

/// Three seasons: a long one between two short ones.
final _episodes = [
  for (final (season, count) in const [(1, 6), (2, 40), (3, 5)])
    for (var e = 1; e <= count; e++) _episode(season, e),
];

/// The show page's episode section with the page's state round it: a header
/// above to scroll away, the season the picker and the pages share.
class _Page extends StatefulWidget {
  const _Page({required this.view});

  final EpisodeDetailsViewType view;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  late EpisodeDetailsViewType view = widget.view;
  int? season = 1;

  @override
  Widget build(BuildContext context) {
    final inSeason = _episodes
        .where((e) => season == null || e.season == season)
        .toList();
    return CustomScrollView(
      slivers: [
        const SliverToBoxAdapter(
          child: SizedBox(height: 300, child: Text('Header')),
        ),
        ShowEpisodeSection(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          label: 'Episodes',
          allEpisodes: _episodes,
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
        const SliverToBoxAdapter(
          child: SizedBox(height: 400, child: Text('Below')),
        ),
      ],
    );
  }
}

const _phone = Size(412, 915);

/// The row of episode [episode] of [season]: "3. Episode 1-3".
Finder _ep(int season, int episode, {bool skipOffstage = true}) =>
    find.textContaining(
      RegExp('Episode $season-$episode\$'),
      skipOffstage: skipOffstage,
    );

AdaptiveLayoutModel _layout(Size size, InputDevice input) =>
    dpadLayout(size, television: false).copyWith(
      inputDevice: input,
      platform: size.width < 600
          ? TargetPlatform.android
          : TargetPlatform.windows,
    );

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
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

  Future<void> pumpPage(
    WidgetTester tester, {
    Size size = _phone,
    InputDevice input = InputDevice.touch,
    EpisodeDetailsViewType view = EpisodeDetailsViewType.list,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      dpadApp(
        overrides: overrides(),
        layout: _layout(size, input),
        child: _Page(view: view),
      ),
    );
    await _settle(tester);
  }

  int? season(WidgetTester tester) =>
      tester.state<_PageState>(find.byType(_Page)).season;

  testWidgets(
    'a swipe to the left brings the next season in, to the right the one before',
    (tester) async {
      await pumpPage(tester);
      expect(
        find.byType(SliverSwipePages),
        findsOneWidget,
        reason: 'the list is in pages on a phone',
      );
      await tester.ensureVisible(_ep(1, 1));
      await _settle(tester);

      await tester.fling(_ep(1, 2), const Offset(-300, 0), 1500);
      await _settle(tester);
      expect(season(tester), 2, reason: 'swiped on to the second season');
      expect(_ep(2, 1), findsOneWidget, reason: 'its rows are in front');
      expect(
        _ep(1, 1, skipOffstage: false),
        findsNothing,
        reason: 'the season swiped away is no longer built',
      );
      expect(
        find.descendant(
          of: find.byType(SeasonSelectionBox, skipOffstage: false),
          matching: find.text('Season 2', skipOffstage: false),
        ),
        findsOneWidget,
        reason: 'the picker names the season in front',
      );

      await tester.fling(_ep(2, 1), const Offset(300, 0), 1500);
      await _settle(tester);
      expect(season(tester), 1, reason: 'swiped back to the first');
      expect(_ep(1, 1), findsOneWidget);
    },
  );

  testWidgets(
    'halfway through a swipe the next season stands beside the one going',
    (tester) async {
      await pumpPage(tester);
      await tester.ensureVisible(_ep(1, 1));
      await _settle(tester);
      final start = tester.getCenter(_ep(1, 2));
      final gesture = await tester.startGesture(start);
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(-20, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(
        _ep(2, 2),
        findsOneWidget,
        reason: 'the next season is built while it comes in',
      );
      final going = tester.getCenter(_ep(1, 2));
      final coming = tester.getCenter(_ep(2, 2));
      expect(
        going.dx,
        lessThan(start.dx - 150),
        reason: 'the season in front follows the finger',
      );
      expect(
        coming.dx - going.dx,
        closeTo(_phone.width, 1),
        reason: 'the next one a page to its right',
      );
      expect(coming.dy, closeTo(going.dy, 1), reason: 'at the same height');
      await gesture.up();
      await _settle(tester);
      expect(
        season(tester),
        1,
        reason: 'not past halfway and let go slowly: back to the first',
      );
      expect(_ep(2, 2, skipOffstage: false), findsNothing);
    },
  );

  testWidgets(
    'a short drag springs back, and the first season has nothing before it',
    (tester) async {
      await pumpPage(tester);
      await tester.ensureVisible(_ep(1, 1));
      await _settle(tester);
      await tester.drag(_ep(1, 2), const Offset(-60, 0));
      await _settle(tester);
      expect(
        season(tester),
        1,
        reason: 'a short, slow drag stays on the season',
      );
      await tester.fling(_ep(1, 2), const Offset(300, 0), 1500);
      await _settle(tester);
      expect(season(tester), 1, reason: 'nothing before the first season');
      expect(_ep(1, 1), findsOneWidget);
    },
  );

  testWidgets('a season picked in the picker slides its page in', (
    tester,
  ) async {
    await pumpPage(tester);
    await tester.tap(find.byType(SeasonSelectionBox));
    await _settle(tester);
    await tester.tap(find.text('Season 3').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.byType(SliverSwipePages),
      findsOneWidget,
      reason: 'still pages',
    );
    await _settle(tester);
    expect(season(tester), 3);
    expect(_ep(3, 1), findsOneWidget, reason: 'the picked season is in front');
    expect(_ep(1, 1, skipOffstage: false), findsNothing);
  });

  testWidgets(
    'a long season builds only the rows near the screen, and the page still scrolls upright',
    (tester) async {
      await pumpPage(tester);
      await tester.fling(_ep(1, 2), const Offset(-300, 0), 1500);
      await _settle(tester);
      expect(season(tester), 2);
      final built = find
          .textContaining(RegExp(r'Episode 2-\d+$'), skipOffstage: false)
          .evaluate()
          .length;
      expect(built, lessThan(40), reason: 'not all forty rows at once');
      expect(built, greaterThan(0));

      final scrollable = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      final before = scrollable.position.pixels;
      await tester.drag(_ep(2, 2), const Offset(0, -500));
      await _settle(tester);
      expect(
        scrollable.position.pixels,
        greaterThan(before + 300),
        reason: 'an upright drag scrolls the page',
      );
      expect(season(tester), 2, reason: 'and leaves the season alone');
    },
  );

  for (final (label, size, input) in [
    ('a wider window', const Size(1600, 900), InputDevice.pointer),
    ('a remote', _phone, InputDevice.dPad),
  ]) {
    testWidgets('$label keeps the one list', (tester) async {
      await pumpPage(tester, size: size, input: input);
      expect(find.byType(EpisodeDetailsList), findsOneWidget);
      expect(find.byType(SliverSwipePages), findsNothing);
    });
  }

  testWidgets('the row view is not in pages', (tester) async {
    await pumpPage(tester, view: EpisodeDetailsViewType.row);
    expect(find.byType(SliverSwipePages), findsNothing);
  });
}
