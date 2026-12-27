// The easy ways into labels by remote: the filters of a label, the window
// that adds titles, and the panel with labels in a library's filter row -
// everything in them within reach, and back out again.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/labels/label_rule_editor.dart';
import 'package:chudder/screens/labels/label_screen.dart';
import 'package:chudder/screens/library_search/widgets/search_labels.dart';

import '../screens_render/harness/screen_app.dart';
import 'dpad_walk.dart';

const _tv = [ScreenSize.tvSmall];

T? _around<T extends Widget>() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<T>();

bool _focused(String text) {
  final at = FocusManager.instance.primaryFocus?.context;
  return at != null && find.descendant(of: find.byElementPredicate((e) => e == at), matching: find.text(text)).evaluate().isNotEmpty;
}

void main() {
  renderScreen('labels by remote: filters', sizes: _tv, (r) async {
    await r.open('/dashboard');
    final id = r.container.read(labelsProvider.notifier).create('Eng');
    await r.settle();
    await r.push(LabelRoute(labelId: id));
    await r.settle();
    showLabelFilters(
      r.tester.element(find.byType(LabelScreen)),
      r.container.read(labelsProvider).label(id)!,
    );
    await r.settle();
    expect(_focused('Movies'), isTrue, reason: 'it opens on the first choice');
    await press(r, LogicalKeyboardKey.select);
    expect(r.container.read(labelsProvider).label(id)!.rule, isNull, reason: 'a kind alone is no filter yet');
    final walk = await walkDpad(r.tester);
    walk.expectAllReachable(within: find.byType(LabelRuleEditor));
  });

  renderScreen('labels by remote: adding titles', sizes: _tv, (r) async {
    await r.open('/dashboard');
    await r.push(LabelRoute(labelId: kWatchLaterId));
    await r.settle();
    expect(_focused('Add titles'), isTrue, reason: 'an empty label opens on how to fill it');
    await press(r, LogicalKeyboardKey.select);
    await r.settle();
    final walk = await walkDpad(r.tester);
    walk.expectStartsInside(find.byType(Dialog));
    walk.expectAllReachable(within: find.byType(Dialog));
  });

  renderScreen('labels by remote: on the Search tab', sizes: _tv, (r) async {
    await r.open('/search');
    await r.settle();
    for (var i = 0; i < 4 && _around<SearchLabelChips>() == null; i++) {
      await press(r, LogicalKeyboardKey.arrowDown);
    }
    expect(_around<SearchLabelChips>(), isNotNull, reason: 'down passes the labels');
    await press(r, LogicalKeyboardKey.select);
    await r.settle();
    expect(find.byType(LabelScreen), findsOneWidget);
  });
}
