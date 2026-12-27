// Labels by hand: a film put in Watch later from its menu and out again with
// undo, a label made by typing its name, a name that is taken, one renamed,
// one deleted and put back, and a page whose label goes away.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/labels/label_contents.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/dashboard/dashboard_screen.dart';
import 'package:chudder/screens/labels/label_editor.dart';
import 'package:chudder/screens/labels/label_picker.dart';
import 'package:chudder/screens/labels/label_screen.dart';
import 'package:chudder/screens/labels/labels_screen.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';

import 'harness/screen_app.dart';

const _sizes = [ScreenSize.phone, ScreenSize.desktop];
const _film = LabelTarget(id: 'movie-1', name: 'Film');

LabelsNotifier _labels(ScreenRender r) => r.container.read(labelsProvider.notifier);
List<String> _of(ScreenRender r, String item) => r.container.read(labelsProvider).labelsOf(item).toList();

Future<void> _tap(ScreenRender r, Finder what) async {
  await r.tester.tap(what.first, warnIfMissed: false);
  await r.settle();
}

Future<void> _type(ScreenRender r, String text, {bool enter = false}) async {
  await r.tester.enterText(find.byType(EditableText).last, text);
  await r.settle(rounds: 3);
  if (!enter) return;
  await r.tester.testTextInput.receiveAction(TextInputAction.done);
  await r.settle();
}

void main() {
  renderScreen('labels: from a poster\'s menu', sizes: _sizes, (r) async {
    await r.open('/dashboard');
    final card = find.byWidgetPredicate((w) => w is PosterWidget && w.poster.id == 'movie-1');
    expect(await r.scrollTo(card), isTrue);
    await r.tester.ensureVisible(card.first);
    await r.settle();
    await r.tester.longPressAt(r.tester.getCenter(card.first));
    await r.settle();
    if (find.text('Labels').evaluate().isEmpty) {
      // With a mouse it is the other button.
      await r.tester.tapAt(r.tester.getCenter(card.first), buttons: 2);
      await r.settle();
    }
    await r.capture('labels_menu');
    await _tap(r, find.text('Watch later').last);
    expect(_of(r, 'movie-1'), [kWatchLaterId]);

    // The word about it offers the other labels.
    await _tap(r, find.text('Other labels'));
    expect(find.byType(LabelPicker), findsOneWidget);
  });

  renderScreen('labels: made by typing', sizes: _sizes, (r) async {
    await r.open('/dashboard');
    showLabelPicker(r.tester.element(find.byType(DashboardScreen)), _film);
    await r.settle();
    await _type(r, '  Voor   Tante Bé ', enter: true);
    final made = r.container.read(labelsProvider).named('voor tante be', watchLater: 'Watch later');
    expect(made?.name, 'Voor Tante Bé');
    expect(_of(r, 'movie-1'), [made!.id]);
    // Typed again, in other words the same: that one, not a second.
    await _type(r, 'VOOR TANTE BE', enter: true);
    expect(r.container.read(labelsProvider).labels, hasLength(2));
    final inPicker = find.descendant(of: find.byType(LabelPicker), matching: find.text('Voor Tante Bé'));
    // Its row takes the film out again, and does not move.
    await _tap(r, inPicker);
    expect(_of(r, 'movie-1'), isEmpty);
    expect(inPicker, findsOneWidget);
  });

  renderScreen('labels: a name', sizes: _sizes, (r) async {
    await r.open('/dashboard');
    final kids = _labels(r).create('Kids');
    final more = _labels(r).create('More');
    _labels(r).setItems(kids, ['movie-1', 'movie-2'], inside: true);
    _labels(r).setItems(more, ['movie-3'], inside: true);
    await r.settle();
    await r.push(const LabelsRoute());
    final context = r.tester.element(find.byType(LabelsScreen));
    MediaLabel? label(String id) => r.container.read(labelsProvider).label(id);

    // Counts once the sheet closes.
    showLabelEditor(context, label(more)!);
    await r.settle();
    await _type(r, 'Evening');
    expect(label(more)!.name, 'More');
    await _tap(r, find.text('Close'));
    expect(label(more)!.name, 'Evening');

    // One that is taken does not count, and offers to put the two together.
    showLabelEditor(context, label(more)!);
    await r.settle();
    await _type(r, 'KIDS');
    await r.capture('labels_name_taken');
    await _tap(r, find.textContaining('Combine with'));
    expect(label(more), isNull);
    expect(r.container.read(labelsProvider).contents(kids).map((film) => film.key).toSet(), {
      'movie-1',
      'movie-2',
      'movie-3',
    });
    expect(find.text('KIDS'), findsNothing);
  });

  renderScreen('labels: deleted and put back', sizes: _sizes, (r) async {
    await r.open('/dashboard');
    final kids = _labels(r).create('Kids');
    _labels(r).setItems(kids, ['movie-1'], inside: true);
    await r.settle();
    await r.push(const LabelsRoute());
    await r.push(LabelRoute(labelId: kids));
    expect(find.byType(LabelScreen), findsOneWidget);
    _labels(r).delete(kids);
    await r.settle();
    expect(find.byType(LabelScreen), findsNothing, reason: 'its page goes with it');
    expect(find.byType(LabelsScreen), findsOneWidget);
    expect(await r.scrollTo(find.text('Restore')), isTrue);
    await r.scroll(400);
    await _tap(r, find.text('Restore'));
    expect(r.container.read(labelsProvider).contents(kids).single.key, 'movie-1');
  });

  renderScreen('labels: deleted from the page over its own', sizes: _sizes, (r) async {
    await r.open('/dashboard');
    final kids = _labels(r).create('Kids');
    await r.push(LabelRoute(labelId: kids));
    await r.push(const LabelsRoute());
    _labels(r).delete(kids);
    await r.settle();
    expect(find.byType(LabelsScreen), findsOneWidget, reason: 'the page on top stays');
    expect(find.byType(LabelScreen, skipOffstage: false), findsNothing, reason: 'the one under it does not');
  });
}
