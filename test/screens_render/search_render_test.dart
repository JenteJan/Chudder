// The Search tab, empty and with results.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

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
    await r.capture('search_suggestions');
    // Enter: the suggestions close and the results fill the page.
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

  // The arrow keys and Enter open a suggestion, as a tap on it does. Enter on
  // the highlighted one used to only close the list.
  renderScreen('search_pick', sizes: const [ScreenSize.desktop], (r) async {
    await r.open('/search');
    await r.tester.enterText(find.byType(TextField).first, 'the');
    await r.settle(rounds: 16);
    expect(find.text('Series · 2019'), findsOneWidget, reason: 'the suggestions are up');
    await press(r, LogicalKeyboardKey.arrowDown);
    await press(r, LogicalKeyboardKey.enter);
    await r.settle(rounds: 8);
    expect(r.router.currentUrl, contains('details'));
  });

  // A press outside the field and its list closes the list: a click beside
  // it on a desktop, the finger that starts a scroll on a phone.
  renderScreen('search_suggestions_close', sizes: const [ScreenSize.phone, ScreenSize.desktop], (r) async {
    await r.open('/search');
    await r.tester.enterText(find.byType(TextField).first, 'the');
    await r.settle(rounds: 16);
    expect(find.text('Series · 2019'), findsOneWidget, reason: 'the suggestions are up');
    final screen = r.tester.getSize(find.byType(MaterialApp));
    // Low on the page, under the list: where a scroll of the results starts.
    final gesture = await r.tester.startGesture(Offset(screen.width / 2, screen.height - 40));
    await gesture.moveBy(const Offset(0, -120));
    await gesture.up();
    await r.settle(rounds: 8);
    expect(find.text('Series · 2019'), findsNothing, reason: 'the list stayed over the page');
  });
}
