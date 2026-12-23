// An overview without anything to render is shown as the text it is, looking
// just as it did through the HTML package.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';

import 'package:chudder/widgets/shared/safe_html.dart';

void main() {
  const plain = 'Two brothers find a map in the attic. Nobody believes them, least of all their aunt, until the '
      'house next door is gone one morning. What follows takes them further than the end of the street.';
  const style = TextStyle(fontSize: 16, height: 1.5);

  Future<Size> sizeOf(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Align(alignment: Alignment.topLeft, child: SizedBox(width: 400, child: child))),
    ));
    await tester.pumpAndSettle();
    return tester.getSize(find.byWidget(child));
  }

  testWidgets('plain words take the same room, without the HTML package', (tester) async {
    final before = await sizeOf(tester, SafeHtml(OverviewReading.html(plain), textStyle: style));
    expect(find.byType(HtmlWidget), findsOneWidget);
    final after = await sizeOf(tester, SafeHtml.overview(plain, textStyle: style));
    expect(find.byType(HtmlWidget), findsNothing);
    expect(after, before);
  });

  testWidgets('anything to render still goes through it', (tester) async {
    for (final text in ['Some *marked* words', 'One<br>two', 'Salt &amp; pepper', '- a list']) {
      await sizeOf(tester, SafeHtml.overview(text));
      expect(find.byType(HtmlWidget), findsOneWidget, reason: text);
    }
  });

  test('cut at the same place either way', () {
    for (final length in [1, 5, 20, 47, 100, 150, 199]) {
      final html = OverviewReading.cutHtml(plain, length, ' ....');
      expect(OverviewReading.words(plain, length, ' ....'), OverviewReading.plain(html), reason: '$length');
    }
    expect(OverviewReading.words(plain, 1000), plain);
  });
}
