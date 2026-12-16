// The app's one empty state (EmptyState): what it says for a search and for
// filters, its actions pressed with a remote, and the rule that picks between
// loading, empty, error and content.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/widgets/shared/empty_state.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import 'dpad_walk.dart';

void main() {
  group('contentStateOf', () {
    test('content whenever there is some, even while more loads', () {
      expect(contentStateOf(isEmpty: false, loading: true), ContentState.content);
      expect(contentStateOf(isEmpty: false, loading: false, failed: true), ContentState.content);
    });

    test('with none: loading first, then the error, then empty', () {
      expect(contentStateOf(isEmpty: true, loading: true, failed: true), ContentState.loading);
      expect(contentStateOf(isEmpty: true, loading: false, failed: true), ContentState.error);
      expect(contentStateOf(isEmpty: true, loading: false), ContentState.empty);
    });

    test('an AsyncValue: loading without a value, an error only without one', () {
      bool none(List<int> list) => list.isEmpty;
      expect(contentStateOfAsync<List<int>>(const AsyncLoading(), isEmpty: none), ContentState.loading);
      expect(contentStateOfAsync<List<int>>(const AsyncData([]), isEmpty: none), ContentState.empty);
      expect(contentStateOfAsync<List<int>>(const AsyncData([1]), isEmpty: none), ContentState.content);
      expect(
        contentStateOfAsync<List<int>>(AsyncError(Exception('x'), StackTrace.empty), isEmpty: none),
        ContentState.error,
      );
    });
  });

  testWidgets('a search that found nothing says what was searched for', (tester) async {
    await pumpDpad(tester, child: Builder(builder: (context) => noResultsState(context, query: '  zzqxv ')));
    expect(find.text('Nothing found for “zzqxv”'), findsOneWidget);
    expect(find.text('Check the spelling, or try another word.'), findsOneWidget);
    expect(find.byType(LookButton), findsNothing, reason: 'no filters on, nothing to clear');
  });

  testWidgets('with filters on, a remote reaches and presses the way out of them', (tester) async {
    var cleared = 0;
    await pumpDpad(
      tester,
      child: Builder(builder: (context) => noResultsState(context, query: 'x', onClearFilters: () => cleared++)),
    );
    expect(find.text('Check the spelling, or search with fewer filters.'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(EmptyState));
    await tester.tap(find.text('Turn off filters'));
    await tester.pump();
    expect(cleared, 1);
  });

  testWidgets('filters without a query', (tester) async {
    await pumpDpad(tester, child: Builder(builder: (context) => noResultsState(context, onClearFilters: () {})));
    expect(find.text('Nothing matches these filters'), findsOneWidget);
  });

  testWidgets('every action is a stop for the remote, and select presses it', (tester) async {
    final pressed = <String>[];
    await pumpDpad(
      tester,
      child: EmptyState(
        icon: IconsaxPlusLinear.danger,
        title: 'Could not load',
        hint: 'Try again',
        actions: [
          EmptyStateAction(label: 'Retry', primary: true, onTap: () => pressed.add('retry')),
          EmptyStateAction(label: 'Connect', onTap: () => pressed.add('connect')),
        ],
      ),
    );
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(EmptyState));
    focusNodeIn(find.widgetWithText(LookButton, 'Connect')).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(pressed, ['connect']);
  });

  testWidgets('the switch shows the face the state picks', (tester) async {
    Future<void> show(ContentState state) => pumpDpad(
          tester,
          child: ContentStateSwitch(
            state: state,
            content: (_) => const Text('content'),
            empty: (_) => const Text('empty'),
          ),
        );
    await show(ContentState.content);
    expect(find.text('content'), findsOneWidget);
    await show(ContentState.empty);
    expect(find.text('empty'), findsOneWidget);
    await show(ContentState.error);
    expect(find.text('empty'), findsOneWidget, reason: 'the error falls back to the empty face');
    await show(ContentState.loading);
    expect(find.text('empty'), findsNothing);
    expect(find.text('content'), findsNothing);
  });
}
