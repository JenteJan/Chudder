// The rest of the labels' design: a label that stops filling itself, filters
// that leave out, several titles at once, the keys of a keyboard, emptying,
// and what a screen reader says.

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/labels/label_rule.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/labels/label_items_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/labels/label_editor.dart';
import 'package:chudder/screens/labels/label_picker.dart';
import 'package:chudder/screens/labels/label_rule_editor.dart';
import 'package:chudder/screens/labels/label_screen.dart';
import 'package:chudder/screens/shared/media/components/poster_image.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';

import 'harness/screen_app.dart';

LabelsNotifier _labels(ScreenRender r) => r.container.read(labelsProvider.notifier);
Set<String> _in(ScreenRender r, String label) => {
  for (final entry in r.container.read(labelsProvider).contents(label)) entry.key,
};

Future<void> _tap(ScreenRender r, Finder what) async {
  await r.tester.ensureVisible(what.first);
  await r.settle(rounds: 3);
  await r.tester.tap(what.first, warnIfMissed: false);
  await r.settle();
}

final _menu = find.byWidgetPredicate(
  (widget) => widget is Icon && (widget.icon == IconsaxPlusLinear.more || widget.icon == Icons.more_vert_rounded),
);

/// The editor's own list, to its end or back to its start.
Future<void> _scrollEditor(ScreenRender r, {required bool end}) async {
  final list = r.tester.state<ScrollableState>(
    find.descendant(of: find.byType(LabelRuleEditor), matching: find.byType(Scrollable)).first,
  );
  for (var i = 0; i < 4; i++) {
    list.position.jumpTo(end ? list.position.maxScrollExtent : 0);
    await r.settle(rounds: 2);
  }
}

T? _around<T extends Widget>() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<T>();

void main() {
  renderScreen('labels: filters off keeps the titles', (r) async {
    await r.open('/dashboard');
    final id = _labels(r).create('Eng', rule: LabelRule().withWatched(LabelRuleWatched.unwatched));
    await r.settle();
    await r.push(LabelRoute(labelId: id));
    await r.settle();
    final had = r.container.read(labelContentsProvider((id: id, row: false)))!.marked;
    expect(had, greaterThan(0));
    showLabelEditor(r.tester.element(find.byType(LabelScreen)), r.container.read(labelsProvider).label(id)!);
    await r.settle();
    await r.capture('design_fills');
    await _tap(r, find.text('Fills itself'));
    await r.settle();
    await r.capture('design_fills_off');
    expect(r.container.read(labelsProvider).label(id)!.rule, isNull);
    expect(_in(r, id), hasLength(had));
    await _tap(r, find.text('Fills itself'));
    expect(r.container.read(labelsProvider).label(id)!.rule?.watched, LabelRuleWatched.unwatched);
    expect(_in(r, id), isEmpty);
  });

  renderScreen('labels: the last filter cleared from its own chip', sizes: [ScreenSize.phone], (r) async {
    await r.open('/dashboard');
    final rule = LabelRule().withWatched(LabelRuleWatched.unwatched);
    final id = _labels(r).create('Eng', rule: rule);
    await r.settle();
    await r.push(LabelRoute(labelId: id));
    await r.settle();
    MediaLabel label() => r.container.read(labelsProvider).label(id)!;
    await _tap(r, find.descendant(of: find.byType(LabelScreen), matching: find.text('Not watched')));
    await _tap(r, find.descendant(of: find.byType(LabelRuleEditor), matching: find.text('Not watched')));
    expect(label().rule, rule, reason: 'they stand until its titles are known');
    await _tap(r, find.text('Done'));
    await r.settle();
    expect((label().rule, label().keptRule), (null, rule));
    expect(_in(r, id), isNotEmpty);
    await _tap(r, find.text('Undo'));
    expect(label().rule, rule);
  });

  renderScreen('labels: filters that leave out, with what they let in', (r) async {
    await r.open('/dashboard');
    final kids = _labels(r).create('Met de kinderen', icon: 'game');
    _labels(r).setItems(kids, ['movie-1', 'movie-2'], inside: true);
    final id = _labels(r).create('Eng', icon: 'ghost');
    await r.settle();
    await r.push(LabelRoute(labelId: id));
    await r.settle();
    showLabelFilters(r.tester.element(find.byType(LabelScreen)), r.container.read(labelsProvider).label(id)!);
    await r.settle();
    final editor = find.byType(LabelRuleEditor);
    LabelRule? rule() => r.container.read(labelsProvider).label(id)!.rule;
    final chip = find.descendant(of: editor, matching: find.text('Met de kinderen'));
    await _scrollEditor(r, end: true);
    await _tap(r, chip);
    expect(rule()?.labels, [kids]);
    await r.capture('design_filter_label');
    await _tap(r, chip);
    expect(rule()?.labels, isEmpty);
    expect(rule()?.notLabels, [kids]);
    await r.capture('design_filter_not');
    await _tap(r, find.descendant(of: editor, matching: find.text('Not Met de kinderen')));
    expect(rule(), isNull);
    await _tap(r, find.descendant(of: editor, matching: find.text('Over 120 min')));
    expect(rule()?.longer, 120);
    await _scrollEditor(r, end: false);
    await _tap(r, find.descendant(of: editor, matching: find.text('Not watched')));
    await r.capture('design_filters');
  });

  renderScreen('labels: several titles at once', sizes: [ScreenSize.phone, ScreenSize.desktop], (r) async {
    await r.open('/dashboard');
    final kids = _labels(r).create('Met de kinderen', icon: 'game');
    _labels(r)
      ..setItems(kids, ['movie-1'], inside: true)
      ..setItems(kWatchLaterId, [for (var i = 0; i < 8; i++) 'movie-$i'], inside: true);
    await r.settle();
    await r.push(LabelRoute(labelId: kWatchLaterId));
    await r.settle();
    await _tap(r, _menu.last);
    await _tap(r, find.text('Choose titles'));
    final posters = find.descendant(of: find.byType(LabelScreen), matching: find.byType(PosterImage));
    Finder poster(String id) => find.byWidgetPredicate((widget) => widget is PosterImage && widget.poster.id == id);
    expect(posters, findsWidgets);
    await _tap(r, poster('movie-1'));
    await _tap(r, poster('movie-2'));
    expect(find.text('2 selected'), findsOneWidget);
    await r.capture('design_choose');
    await _tap(r, find.byTooltip('Labels'));
    final row = tester<LookChoiceRow>(r, find.widgetWithText(LookChoiceRow, 'Met de kinderen'));
    expect((row.selected, row.partly), (false, true));
    await r.capture('design_partly');
    await _tap(r, find.widgetWithText(LookChoiceRow, 'Met de kinderen'));
    expect(_in(r, kids), {'movie-1', 'movie-2'});
    Navigator.of(r.tester.element(find.byType(LabelPicker)), rootNavigator: true).pop();
    await r.settle();
    await _tap(r, find.byTooltip('Take out of this label'));
    expect(_in(r, kWatchLaterId), hasLength(6));
    expect(find.text('2 selected'), findsNothing);
  });

  renderScreen('labels: several titles by remote', sizes: [ScreenSize.tvSmall], (r) async {
    await r.open('/dashboard');
    _labels(r).setItems(kWatchLaterId, [for (var i = 0; i < 6; i++) 'movie-$i'], inside: true);
    await r.settle();
    await r.push(LabelRoute(labelId: kWatchLaterId));
    await r.settle();
    await _tap(r, _menu.last);
    await _tap(r, find.text('Choose titles'));
    for (var i = 0; i < 8 && _around<PosterImage>() == null; i++) {
      await press(r, LogicalKeyboardKey.arrowDown);
    }
    final first = _around<PosterImage>()!.poster.id;
    await press(r, LogicalKeyboardKey.select);
    expect(_around<PosterImage>()?.selected, isTrue);
    expect(find.byType(LabelScreen), findsOneWidget);
    await r.capture('design_choose_remote');
    await r.tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await r.tester.pump(const Duration(milliseconds: 700));
    await r.tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await r.settle();
    await r.capture('design_choose_remote_menu');
    await _tap(r, find.text('Take out of this label'));
    expect(_in(r, kWatchLaterId), isNot(contains(first)));
    expect(find.byType(LabelScreen), findsOneWidget);
  });

  renderScreen('labels: W and L on the poster pointed at', sizes: [ScreenSize.desktop], (r) async {
    await r.open('/dashboard');
    _labels(r).setItems(kWatchLaterId, ['movie-1', 'movie-2'], inside: true);
    await r.settle();
    await r.push(LabelRoute(labelId: kWatchLaterId));
    await r.settle();
    final mouse = await r.tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await r.tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    expect(_in(r, kWatchLaterId), hasLength(2), reason: 'nothing is pointed at');
    final poster = find.byWidgetPredicate((widget) => widget is PosterImage && widget.poster.id == 'movie-1');
    await r.tester.ensureVisible(poster.first);
    await r.settle();
    await mouse.moveTo(r.tester.getCenter(poster.first));
    await r.settle(rounds: 3);
    await r.tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await r.settle();
    expect(find.byType(LabelPicker), findsOneWidget);
    await r.tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    expect(_in(r, kWatchLaterId), hasLength(2), reason: 'a window is over it');
    Navigator.of(r.tester.element(find.byType(LabelPicker)), rootNavigator: true).pop();
    await r.settle();
    await mouse.moveTo(r.tester.getCenter(poster.first) + const Offset(2, 2));
    await r.settle(rounds: 3);
    await r.tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await r.settle();
    expect(_in(r, kWatchLaterId), {'movie-2'});
  });

  renderScreen('labels: emptied', sizes: [ScreenSize.phone, ScreenSize.tvSmall], (r) async {
    await r.open('/dashboard');
    _labels(r).setItems(kWatchLaterId, ['movie-1', 'movie-2'], inside: true);
    await r.settle();
    await r.push(LabelRoute(labelId: kWatchLaterId));
    await r.settle();
    await _tap(r, _menu.last);
    await _tap(r, find.text('Empty label'));
    if (r.size == ScreenSize.phone) {
      expect(_in(r, kWatchLaterId), isEmpty);
      await _tap(r, find.text('Undo'));
      expect(_in(r, kWatchLaterId), hasLength(2));
    } else {
      expect(_in(r, kWatchLaterId), hasLength(2), reason: 'a remote is asked first');
      await r.capture('design_empty');
      await _tap(r, find.text('Empty label'));
      expect(_in(r, kWatchLaterId), isEmpty);
    }
  });

  renderScreen('labels: read out with the poster', sizes: [ScreenSize.phone], (r) async {
    final semantics = r.tester.ensureSemantics();
    await r.open('/dashboard');
    _labels(r).setItems(kWatchLaterId, ['movie-1'], inside: true);
    await r.settle();
    await r.push(LabelRoute(labelId: kWatchLaterId));
    await r.settle();
    final poster = find.descendant(of: find.byType(LabelScreen), matching: find.byType(PosterImage));
    await r.tester.ensureVisible(poster.first);
    await r.settle();
    final data = r.tester.getSemantics(poster.first).getSemanticsData();
    expect(data.hint, contains('Labels: Watch later'));
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    semantics.dispose();
  });
}

T tester<T extends Widget>(ScreenRender r, Finder what) => r.tester.widget<T>(what.first);
