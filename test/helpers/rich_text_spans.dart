import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

/// Every text span drawn, with the style it ends up with.
List<(String, TextStyle?)> drawnSpans(WidgetTester tester) {
  final found = <(String, TextStyle?)>[];
  for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
    void visit(InlineSpan span, TextStyle? inherited) {
      if (span is! TextSpan) return;
      final style = inherited?.merge(span.style) ?? span.style;
      if (span.text case final text? when text.isNotEmpty) found.add((text, style));
      for (final child in span.children ?? const <InlineSpan>[]) {
        visit(child, style);
      }
    }

    visit(rich.text, null);
  }
  return found;
}

/// All the words drawn, run together.
String drawnText(WidgetTester tester) => drawnSpans(tester).map((span) => span.$1).join();

/// The style the first span holding [text] is drawn in.
TextStyle? drawnStyleOf(WidgetTester tester, String text) =>
    drawnSpans(tester).firstWhere((span) => span.$1.contains(text)).$2;
