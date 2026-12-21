// The Search tab, empty and with results.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('search_empty', (r) async {
    await r.open('/search');
    await r.capture('search_empty');
  });

  renderScreen('search_results', (r) async {
    await r.open('/search');
    final field = find.byType(TextField);
    expect(field, findsWidgets);
    if (r.size.isTv) {
      // A remote types on the app's own keyboard: the field itself is read
      // only, so typing into it did nothing and both captures were the empty
      // page. The keyboard's done hands the text to the field's submit.
      final textField = r.tester.widget<TextField>(field.first);
      textField.controller!.text = 'the';
      textField.onSubmitted!('the');
      await r.settle(rounds: 16);
      expect(find.text('Deep Field'), findsNothing, reason: 'the TV search kept its query');
      await r.capture('search_results');
      return;
    }
    await r.tester.enterText(field.first, 'the');
    await r.settle(rounds: 16);
    await r.capture('search_typing');
    // Enter: the search is remembered; the results were already there.
    await r.tester.testTextInput.receiveAction(TextInputAction.search);
    await r.settle(rounds: 16);
    await r.capture('search_results');
  });

  // Under the grid: the people and studios the search matches, which the
  // server keeps out of the libraries and so out of the grid.
  renderScreen('search_extras', sizes: const [ScreenSize.phone, ScreenSize.desktop, ScreenSize.tv], (r) async {
    await r.open('/search');
    final textField = r.tester.widget<TextField>(find.byType(TextField).first);
    textField.controller!.text = 'the';
    textField.onSubmitted!('the');
    await r.settle(rounds: 16);
    expect(await r.scrollTo(find.text('Northlight Pictures')), isTrue, reason: 'the studios have a row');
    await r.settle(rounds: 4);
    expect(find.text('People'), findsOneWidget, reason: 'the people have a row');
    await r.capture('search_extras');
  });

  // Typing shows the results and nothing over them: the field has no list
  // of suggestions of its own (it asked the server for the same search again
  // and covered the grid it duplicated), on any size.
  renderScreen('search_no_dropdown', sizes: const [ScreenSize.phone, ScreenSize.desktop], (r) async {
    await r.open('/search');
    // The page's own panels, there before anything is typed.
    final panels = find.byType(LookPanel).evaluate().length;
    await r.tester.tap(find.byType(TextField).first);
    for (final text in ['t', 'th', 'the']) {
      await r.tester.enterText(find.byType(TextField).first, text);
      await r.tester.pump(const Duration(milliseconds: 80));
      expect(find.text('Series · 2019'), findsNothing, reason: 'no suggestion line while typing "$text"');
      expect(find.byType(LookPanel), findsNWidgets(panels), reason: 'no panel over the results');
    }
    await r.settle(rounds: 16);
    expect(find.text('Series · 2019'), findsNothing);
    expect(find.byType(LookPanel), findsNWidgets(panels));
    expect(find.byType(PosterWidget), findsWidgets, reason: 'the results are the grid');
    expect(
      FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>(),
      isNotNull,
      reason: 'still typing',
    );
  });
}
