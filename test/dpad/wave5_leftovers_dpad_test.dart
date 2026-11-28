// Leftovers of the wave-5 dialogs review: one close glyph, one panel title,
// list rows on one measure, the keyboard's word keys in sentence case,
// destructive menu entries in red, and the library's "fetching" panel that
// could not be cancelled.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations_en.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/widgets/keyboard/alpha_numeric_keyboard.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/modal_side_sheet.dart';
import 'package:chudder/widgets/shared/sortable_item_list.dart';

import '../helpers/look_capture.dart';
import 'dpad_walk.dart';

const _libraryKey = ValueKey('library');

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// No server to hear watched states from.
class _NoUserDataUpdates extends StateNotifier<UserDataUpdate?> implements UserDataUpdatesNotifier {
  _NoUserDataUpdates() : super(null);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A page holding a library's notifier, as the library screen does.
Future<(BuildContext, LibrarySearchNotifier, ProviderContainer)> _libraryPage(WidgetTester tester) async {
  late BuildContext pageContext;
  late WidgetRef pageRef;
  await pumpDpad(
    tester,
    overrides: [userDataUpdatesProvider.overrideWith((ref) => _NoUserDataUpdates())],
    child: Consumer(
      builder: (context, ref, _) {
        pageContext = context;
        pageRef = ref;
        ref.watch(librarySearchProvider(_libraryKey));
        return const Center(child: Text('The page'));
      },
    ),
  );
  final container = ProviderScope.containerOf(pageContext);
  return (pageContext, pageRef.read(librarySearchProvider(_libraryKey).notifier), container);
}

EpisodeModel _episode({String name = 'Passenger Manifest'}) => EpisodeModel(
  seriesName: 'The Night Ferry',
  season: 2,
  episode: 3,
  episodeEnd: null,
  name: name,
  id: 'ep',
  overview: const OverviewModel(),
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
  group('the library\'s fetching panel', () {
    testWidgets('its close cancels: the wait ends, the panel goes, the page under it stays', (tester) async {
      final (context, notifier, container) = await _libraryPage(tester);
      final never = Completer<List<int>>();
      var told = false;
      int? doneAt;
      List<int>? answer = const [1];
      unawaited(
        notifier.showLoadingOverlay(context, callBack: never.future, onCancel: () => told = true).then((value) {
          answer = value;
          doneAt = 1;
        }),
      );
      await _settle(tester);
      await lookCaptureAfter(tester, 'wave5x');
      expect(find.byType(LookCloseButton), findsOneWidget);
      expect(container.read(librarySearchProvider(_libraryKey)).fetchingItems, isTrue);
      // The remote starts on its one stop.
      final walk = await walkDpad(tester);
      walk.expectStartsInside(find.byType(LookCloseButton));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _settle(tester);
      expect(doneAt, 1, reason: 'a cancelled wait used to never end');
      expect(answer, isNull);
      expect(told, isTrue);
      expect(find.byType(LookCloseButton), findsNothing);
      expect(find.text('The page'), findsOneWidget, reason: 'only the panel closes');
      expect(container.read(librarySearchProvider(_libraryKey)).fetchingItems, isFalse);
    });

    testWidgets('work that finishes closes the panel once and answers its result', (tester) async {
      final (context, notifier, _) = await _libraryPage(tester);
      final work = Completer<List<int>>();
      List<int>? answer;
      unawaited(notifier.showLoadingOverlay(context, callBack: work.future).then((value) => answer = value));
      await _settle(tester);
      expect(find.byType(LookCloseButton), findsOneWidget);
      work.complete([1, 2]);
      await _settle(tester);
      expect(answer, [1, 2]);
      expect(find.byType(LookCloseButton), findsNothing);
      expect(find.text('The page'), findsOneWidget);
    });

    testWidgets('work already done before the panel is drawn still closes it', (tester) async {
      final (context, notifier, _) = await _libraryPage(tester);
      List<int>? answer;
      unawaited(notifier.showLoadingOverlay(context, callBack: Future.value([7])).then((value) => answer = value));
      await _settle(tester);
      expect(answer, [7]);
      expect(find.byType(LookCloseButton), findsNothing);
      expect(find.text('The page'), findsOneWidget);
    });
  });

  testWidgets('a menu: a destructive entry is red, and an entry without an icon keeps its neighbours\' line', (
    tester,
  ) async {
    await openDpad(
      tester,
      (context) => showModalBottomSheet<void>(
        context: context,
        builder: (context) => ListView(
          shrinkWrap: true,
          children: [
            ItemActionButton(label: const Text('Rename'), icon: const Icon(Icons.edit_outlined), action: () {}),
            ItemActionButton(label: const Text('Plain'), action: () {}),
            ItemActionButton(
              label: const Text('Remove'),
              icon: const Icon(Icons.delete_outline),
              danger: true,
              action: () {},
            ),
          ].listTileItems(context, useIcons: true),
        ),
      ),
    );
    await lookCaptureAfter(tester, 'wave5x');
    final left = {
      for (final label in ['Rename', 'Plain', 'Remove']) label: tester.getTopLeft(find.text(label)).dx,
    };
    expect(left['Plain'], left['Rename']);
    expect(left['Remove'], left['Rename']);
    final error = Theme.of(tester.element(find.text('Remove'))).colorScheme.error;
    final removeStyle = DefaultTextStyle.of(tester.element(find.text('Remove'))).style;
    expect(removeStyle.color, error);
    expect(DefaultTextStyle.of(tester.element(find.text('Rename'))).style.color, isNot(error));
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(BottomSheet));
  });

  testWidgets('a sortable list\'s words start where the action rows\' do, with and without a checkbox', (tester) async {
    await pumpDpad(
      tester,
      size: const Size(800, 600),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LookActionRow(title: 'Action', onTap: () {}),
          LookActionRow(title: 'With icon', leading: const Icon(Icons.star), onTap: () {}),
          SortableItemList<String>(
            items: const ['Plain one', 'Plain two'],
            itemBuilder: (item) => Text(item),
            onReorder: (_) {},
            onIncludeChange: (_) {},
          ),
          SortableItemList<String>(
            items: const ['Ticked', 'Unticked'],
            included: const ['Ticked'],
            itemBuilder: (item) => Text(item),
            onReorder: (_) {},
            onIncludeChange: (_) {},
          ),
        ],
      ),
    );
    await lookCaptureAfter(tester, 'wave5x');
    double x(String text) => tester.getTopLeft(find.text(text)).dx;
    expect(x('Plain one'), x('Action'));
    expect(x('Ticked'), x('With icon'));
    for (final row in find.byType(SortableItemList<String>).evaluate()) {
      final first = find.descendant(of: find.byWidget(row.widget), matching: find.byType(Text)).first;
      expect(
        tester.getSize(find.ancestor(of: first, matching: find.byType(ConstrainedBox)).first).height,
        greaterThanOrEqualTo(48),
      );
    }
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(SortableItemList<String>).last);
  });

  testWidgets('the on-screen keyboard\'s word keys are in the app\'s sentence case', (tester) async {
    await pumpDpad(
      tester,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: SizedBox(
          width: 900,
          height: 420,
          child: AlphaNumericKeyboard(
            onCharacter: (_) {},
            onBackspace: () {},
            onCursor: (_) {},
            onClear: () {},
            onDone: () {},
          ),
        ),
      ),
    );
    await lookCaptureAfter(tester, 'wave5x');
    expect(find.text('Space'), findsOneWidget);
    expect(find.text('Clear'), findsOneWidget);
    expect(find.text('SPACE'), findsNothing);
    expect(find.text('CLEAR'), findsNothing);
  });

  testWidgets('a side sheet names itself in the panels\' title and closes with the one close', (tester) async {
    await openDpad(
      tester,
      (context) => showModalSideSheet(
        context,
        header: const Text('Chapters'),
        closeButton: true,
        content: const SizedBox(height: 40),
      ),
      size: const Size(1600, 900),
    );
    await lookCaptureAfter(tester, 'wave5x');
    final title = tester.element(find.text('Chapters'));
    expect(DefaultTextStyle.of(title).style.fontWeight, LookPanel.titleStyle(title).fontWeight);
    expect(DefaultTextStyle.of(title).style.fontSize, LookPanel.titleStyle(title).fontSize);
    expect(find.byType(LookCloseButton), findsOneWidget);
    expect(find.byType(CloseButton), findsNothing);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(Sheet));
  });

  test('an episode reads "S2 E3", joined to its name with the app\'s one separator', () {
    final l10n = AppLocalizationsEn();
    final episode = _episode();
    expect(episode.seasonEpisodeLabel(l10n), 'S2 E3');
    expect(episode.label(l10n), 'S2 E3 · Passenger Manifest');
    expect(episode.subTextCombined(l10n), 'S2 E3 · Passenger Manifest');
    expect(episode.episodeLabel(l10n), 'S2 E3 · Passenger Manifest');
    expect(episode.fullName(l10n), 'E3 · Passenger Manifest');
  });

  test('one cross in the app: no boxed or circled close glyphs, no Material close/clear icons', () {
    // The circled cross stays where it is a status or a decline/remove
    // action's own icon, not a close.
    const allowedCircled = {
      'lib/screens/seerr/widgets/seerr_status_style.dart',
      'lib/screens/seerr/seerr_media_management.dart',
      'lib/screens/seerr/widgets/seerr_requests_sheet.dart',
    };
    final offenders = <String>[];
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final path = file.path.replaceAll('\\', '/');
      if (!path.endsWith('.dart')) continue;
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        final boxed = line.contains('.close_square');
        final circled = line.contains('.close_circle') && !allowedCircled.contains(path);
        final material = RegExp(r'Icons\.(close|clear)\b(?!_)').hasMatch(line);
        if (boxed || circled || material) offenders.add('$path:${i + 1}: ${line.trim()}');
      }
    }
    expect(offenders, isEmpty, reason: 'use LookCloseButton / LookCloseButton.glyph');
  });
}
