// Labels: the row on Home, a label's page, the page with all of them, the
// list to choose from, the menu and a film's own page - in every look and at
// every size.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/labels/label_contents.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/dashboard/dashboard_screen.dart';
import 'package:chudder/screens/labels/label_editor.dart';
import 'package:chudder/screens/labels/label_picker.dart';
import 'package:chudder/screens/labels/label_row.dart';
import 'package:chudder/screens/labels/label_screen.dart';
import 'package:chudder/screens/labels/labels_screen.dart';

import 'harness/screen_app.dart';

/// Ten in Watch later, some shows among them; two labels more, one of them
/// not on Home, and one deleted.
Future<({String kids, String scary})> fillLabels(ScreenRender r) async {
  final labels = r.container.read(labelsProvider.notifier);
  final kids = labels.create('Met de kinderen', icon: 'game');
  final scary = labels.create('Griezelen in het donker', icon: 'ghost', onHome: false);
  labels
    ..setItems(kWatchLaterId, [for (var i = 0; i < 8; i++) 'movie-$i', 'show-0', 'show-1'], inside: true)
    ..setItems(kids, ['movie-9', 'show-2', 'movie-3'], inside: true)
    ..setItems(scary, ['movie-5'], inside: true);
  labels.delete(labels.create('Vakantie', icon: 'airplane'));
  await r.settle();
  return (kids: kids, scary: scary);
}

const _film = LabelTarget(id: 'movie-3', name: 'Film');

void main() {
  renderScreen('labels', (r) async {
    await r.open('/dashboard');
    final ids = await fillLabels(r);
    final row = find.byType(LabelRow);
    expect(await r.scrollTo(row), isTrue);
    await r.capture('labels_home');

    await r.push(LabelRoute(labelId: kWatchLaterId));
    expect(find.byType(LabelScreen), findsOneWidget);
    await r.settle();
    await r.capture('labels_page');
    await r.scroll(4000);
    await r.capture('labels_page_end');

    await r.push(const LabelsRoute());
    expect(find.byType(LabelsScreen), findsOneWidget);
    await r.capture('labels_all');

    final context = r.tester.element(find.byType(LabelsScreen));
    showLabelPicker(context, _film);
    await r.settle();
    await r.capture('labels_picker');
    Navigator.of(context, rootNavigator: true).pop();
    await r.settle();

    showLabelEditor(context, r.container.read(labelsProvider).label(ids.kids)!);
    await r.settle();
    await r.capture('labels_editor');
    Navigator.of(context, rootNavigator: true).pop();
    await r.settle();

    await r.push(DetailsRoute(id: 'movie-3'));
    await r.settle();
    await r.capture('labels_film');
  });

  renderScreen('an empty label', (r) async {
    await r.open('/dashboard');
    expect(find.byType(DashboardScreen), findsOneWidget);
    await r.push(LabelRoute(labelId: kWatchLaterId));
    await r.capture('labels_empty');
  });
}
