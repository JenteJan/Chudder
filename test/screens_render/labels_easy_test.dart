// Labels made easy to find: titles added from the label itself, a label made
// of a library's filters, filters changed on its page, labels in the search,
// and a library narrowed to one - in every look and at every size.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/labels/label_book.dart';
import 'package:chudder/models/labels/label_contents.dart';
import 'package:chudder/models/labels/label_rule.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/models/library_search/search_kind.dart';
import 'package:chudder/providers/labels/label_items_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/labels/label_actions.dart';
import 'package:chudder/screens/labels/label_card.dart';
import 'package:chudder/screens/labels/label_rule_editor.dart';
import 'package:chudder/screens/labels/label_screen.dart';
import 'package:chudder/screens/labels/labels_screen.dart';
import 'package:chudder/screens/library_search/widgets/library_label_chip.dart';
import 'package:chudder/screens/library_search/widgets/search_labels.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';

import 'harness/screen_app.dart';

LabelsNotifier _labels(ScreenRender r) => r.container.read(labelsProvider.notifier);

Future<void> _tap(ScreenRender r, Finder what) async {
  await r.tester.ensureVisible(what.first);
  await r.settle(rounds: 3);
  await r.tester.tap(what.first, warnIfMissed: false);
  await r.settle();
}

void main() {
  renderScreen('labels: titles added from the label', (r) async {
    await r.open('/dashboard');
    await r.push(LabelRoute(labelId: kWatchLaterId));
    await r.settle();
    await r.capture('easy_empty');
    await _tap(r, find.text('Add titles'));
    await r.capture('easy_add');
    expect(find.text('New in your library'), findsOneWidget);
    await _tap(r, find.text('Add'));
    expect(r.container.read(labelsProvider).contents(kWatchLaterId), hasLength(1));
    expect(find.text('In it'), findsOneWidget, reason: 'the window stays, for the next one');
  });

  renderScreen('labels: filters', (r) async {
    await r.open('/dashboard');
    final id = _labels(r).create('Eng', icon: 'ghost');
    await r.settle();
    await r.push(LabelRoute(labelId: id));
    await r.settle();
    await _tap(r, find.text('Filters'));
    expect(find.byType(LabelRuleEditor), findsOneWidget);
    await _tap(r, find.descendant(of: find.byType(LabelRuleEditor), matching: find.text('Not watched')));
    await r.settle();
    await r.capture('easy_filters');
    expect(r.container.read(labelsProvider).label(id)!.rule?.watched, LabelRuleWatched.unwatched);
    await _tap(r, find.text('Done'));
    await r.settle();
    await r.capture('easy_filtered');
    final contents = r.container.read(labelContentsProvider((id: id, row: false)))!;
    expect(contents.items, isNotEmpty);
    expect(contents.items.any((item) => item.userData.played), isFalse);
    expect(find.byType(PosterWidget), findsWidgets);

    // The filters stand on the page itself, and each opens only its own.
    expect(find.text('Filters'), findsOneWidget);
    await r.tester.tap(
      find.descendant(of: find.byType(LabelScreen), matching: find.text('Not watched')).first,
      warnIfMissed: false,
    );
    await r.settle();
    await r.capture('easy_one_filter');
    final editor = find.byType(LabelRuleEditor);
    expect(find.descendant(of: editor, matching: find.text('Started')), findsOneWidget);
    expect(find.descendant(of: editor, matching: find.text('Year')), findsNothing);
    await _tap(r, find.descendant(of: editor, matching: find.text('Favorites')));
    await _tap(r, find.text('Done'));
    expect(r.container.read(labelsProvider).label(id)!.rule?.favourite, isTrue);
    if (r.size != ScreenSize.tv) {
      await _tap(r, find.text('Undo'));
    } else {
      _labels(r).setRule(id, LabelRule().withWatched(LabelRuleWatched.unwatched));
      await r.settle();
    }
    expect(r.container.read(labelsProvider).label(id)!.rule?.favourite, isFalse);

    // The row on Home has an order of its own, chosen here.
    expect(r.container.read(labelsProvider).label(id)!.homeSort, LabelSort.daily);
    await _tap(r, find.text('Home: Random, different every day'));
    await r.capture('easy_home_order');
    expect(find.text('Highest rated'), findsOneWidget);
    await _tap(r, find.text('Highest rated'));
    await r.settle();
    expect(r.container.read(labelsProvider).label(id)!.homeSort, LabelSort.rating);
    expect(r.container.read(labelsProvider).label(id)!.sort, LabelSort.added);

    // One taken out by hand stays out.
    final out = LabelTitles.idsOf(contents.items).first;
    final undo = _labels(r).setItems(id, [out], inside: false);
    await r.settle();
    List<String> now() => LabelTitles.idsOf(r.container.read(labelContentsProvider((id: id, row: false)))!.items);
    expect(now(), isNot(contains(out)));
    undo();
    await r.settle();
    expect(now(), contains(out));
  });

  renderScreen('labels: a copy, and what was taken out', (r) async {
    await r.open('/dashboard');
    final id = _labels(r).create('Eng', rule: LabelRule().withWatched(LabelRuleWatched.unwatched));
    _labels(r)
      ..setItems(id, ['movie-1'], inside: true)
      ..setItems(id, ['movie-2'], inside: false, titles: {'movie-2': LabelTitle.of(name: 'Gone', year: 1999)});
    await r.settle();
    await r.push(LabelRoute(labelId: id));
    await r.settle();
    final page = r.tester.element(find.byType(LabelScreen));
    final label = r.container.read(labelsProvider).label(id)!;

    showTakenOut(page, label);
    await r.settle();
    await r.capture('easy_taken_out');
    expect(find.text('Gone'), findsOneWidget);
    await _tap(r, find.text('Gone'));
    expect(r.container.read(labelsProvider).takenOut(id), isEmpty);
    expect(r.container.read(labelsProvider).mark(id, 'movie-2'), isNull);
    Navigator.of(r.tester.element(find.text('Taken out by you'))).pop();
    await r.settle();

    copyLabel(page, label);
    await r.settle();
    final copy = r.container.read(labelsProvider).named('Eng copy', watchLater: 'Watch later')!;
    expect(copy.rule, label.rule);
    expect(copy.onHome, isFalse);
    expect(r.container.read(labelsProvider).contains(copy.id, 'movie-1'), isTrue);
    expect(r.tester.widgetList<LabelScreen>(find.byType(LabelScreen)).last.labelId, copy.id);
  });

  renderScreen('labels: in a library', (r) async {
    await r.open('/dashboard');
    _labels(r).setItems(kWatchLaterId, ['movie-1', 'movie-2'], inside: true);
    await r.push(LibrarySearchRoute(parentId: const ['lib-movies']));
    await r.settle(rounds: 20);
    await _tap(r, find.byType(LibraryLabelChip));
    await r.capture('easy_library');
    expect(find.text('New label with filters'), findsOneWidget);
    expect(find.text('My labels'), findsOneWidget);
    await _tap(r, find.text('Watch later'));
    await r.settle(rounds: 20);
    final shown = {for (final poster in r.tester.widgetList<PosterWidget>(find.byType(PosterWidget))) poster.poster.id};
    expect(shown, {'movie-1', 'movie-2'});

    if (find.text('My labels').evaluate().isEmpty) await _tap(r, find.byType(LibraryLabelChip));
    await _tap(r, find.text('My labels'));
    expect(find.byType(LabelsScreen), findsOneWidget);
  });

  renderScreen('labels: a library\'s filters', sizes: const [ScreenSize.phone, ScreenSize.desktop], (r) async {
    await r.open('/dashboard');
    await r.push(LibrarySearchRoute(parentId: const ['lib-movies'], favourites: true));
    await r.settle(rounds: 20);
    await _tap(r, find.byType(LibraryLabelChip));
    await _tap(r, find.text('Make a label of these filters'));
    await r.capture('easy_make');
    await r.tester.enterText(find.byType(EditableText).last, 'Mooiste');
    await r.settle();
    await _tap(r, find.text('Create label'));
    await r.settle();
    expect(find.byType(LabelScreen), findsOneWidget);
    final label = r.container.read(labelsProvider).named('Mooiste', watchLater: 'Watch later')!;
    expect(label.rule?.favourite, isTrue);
    expect(label.rule?.series, isFalse);
    expect(find.byType(PosterWidget), findsWidgets);
  });

  renderScreen('labels: in the search', (r) async {
    await r.open('/search');
    _labels(r).create('Griezelen');
    await r.settle();
    await r.capture('easy_search');
    // All of them in a line, before anything is typed.
    expect(find.descendant(of: find.byType(SearchLabelChips), matching: find.text('Griezelen')), findsOneWidget);
    expect(find.descendant(of: find.byType(SearchLabelChips), matching: find.text('Manage')), findsOneWidget);
    // A television has its own keyboard.
    if (r.size == ScreenSize.tv) return;
    await r.tester.enterText(find.byType(EditableText).first, 'griez');
    await r.settle(rounds: 20);
    await r.capture('easy_search_typed');
    expect(find.descendant(of: find.byType(SearchLabelChips), matching: find.text('Griezelen')), findsOneWidget);
    expect(find.descendant(of: find.byType(SearchLabelChips), matching: find.text('Watch later')), findsNothing);
    expect(find.text('Manage'), findsNothing);
    // Labels alone, as cards.
    final page = r.container.read(librarySearchProvider(const Key('EmptySearch')).notifier);
    page.setSearchKind(SearchKind.labels);
    await r.settle(rounds: 20);
    expect(find.byType(LabelCard), findsOneWidget);
    await r.tester.enterText(find.byType(EditableText).first, '');
    await r.settle(rounds: 20);
    page.setSearchKind(SearchKind.labels);
    await r.settle(rounds: 20);
    await r.capture('easy_search_labels');
    expect(find.byType(LabelCard), findsNWidgets(2));
  });
}
