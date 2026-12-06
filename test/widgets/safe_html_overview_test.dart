import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/shared/media/expanding_text.dart';
import 'package:chudder/widgets/shared/safe_html.dart';

import '../dpad/dpad_walk.dart';

/// Overviews as jellyfin-web reads them: Markdown, with HTML let through. The
/// HTML ones rendered here and the Markdown ones showed their asterisks.
void main() {
  Future<void> pump(WidgetTester tester, String text) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(body: SafeHtml.overview(text)),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Every text span drawn, with the style it ends up with.
  List<(String, TextStyle?)> spans(WidgetTester tester) {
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

  TextStyle? styleOf(WidgetTester tester, String text) => spans(tester).firstWhere((span) => span.$1.contains(text)).$2;

  testWidgets('Markdown renders: bold, italics, links and lists, no marks left', (tester) async {
    await pump(
      tester,
      'A **bold** start and an *italic* turn.\n\n'
      '- first point\n- second point\n\n'
      'More at [the site](https://example.org).',
    );
    final all = spans(tester).map((span) => span.$1).join();
    expect(all, contains('bold'));
    expect(all, contains('second point'));
    expect(all, contains('the site'));
    for (final mark in ['**', '](', '- first']) {
      expect(all, isNot(contains(mark)), reason: mark);
    }
    expect(styleOf(tester, 'bold')?.fontWeight, FontWeight.bold);
    expect(styleOf(tester, 'italic')?.fontStyle, FontStyle.italic);
  });

  testWidgets('HTML overviews render as before', (tester) async {
    await pump(tester, '<p>An <b>HTML</b> overview with<br>a break and <i>style</i>.</p>');
    final all = spans(tester).map((span) => span.$1).join();
    expect(all, isNot(contains('<b>')));
    expect(styleOf(tester, 'HTML')?.fontWeight, FontWeight.bold);
  });

  testWidgets('plain text stays plain text', (tester) async {
    await pump(tester, 'A film about a < b & c > d, at 5*3 = 15.');
    final all = spans(tester).map((span) => span.$1).join();
    expect(all, contains('a < b & c > d'));
    expect(all, contains('5*3'));
  });

  testWidgets('scripts, frames and handlers stay out of Markdown as out of HTML', (tester) async {
    await pump(
      tester,
      'Before\n\n<script>steal()</script>\n\n<iframe src="javascript:alert(1)">frame text</iframe>\n\n'
      '<span onclick="steal()">After</span>',
    );
    final all = spans(tester).map((span) => span.$1).join();
    expect(all, contains('Before'));
    expect(all, contains('After'));
    for (final hidden in ['steal', 'frame text', 'javascript']) {
      expect(all, isNot(contains(hidden)), reason: hidden);
    }
  });

  testWidgets('colours the text brings are left out, so it stays readable', (tester) async {
    await pump(
      tester,
      '<span style="color: #000000">black</span> <font color="red">red</font> '
      '<span style="background-color: white; font-weight: bold">white back</span> <mark>marked</mark>',
    );
    final theme = ThemeData.dark();
    for (final text in ['black', 'red', 'white back', 'marked']) {
      final color = styleOf(tester, text)?.color;
      expect(color, isNot(const Color(0xFF000000)), reason: text);
      expect(color, isNot(const Color(0xFFFF0000)), reason: text);
      expect(color, anyOf(isNull, theme.textTheme.bodyMedium?.color), reason: text);
      expect(styleOf(tester, text)?.background, isNull, reason: text);
    }
    // What is not a colour still applies.
    expect(styleOf(tester, 'white back')?.fontWeight, FontWeight.bold);
    expect(
      find.descendant(
        of: find.byType(SafeHtml),
        matching: find.byWidgetPredicate((widget) => widget is DecoratedBox || widget is ColoredBox),
      ),
      findsNothing,
    );
  });

  test('HTML in Markdown goes through as it is', () {
    expect(SafeHtml.overviewHtml('<p>Already <b>HTML</b></p>'), contains('<b>HTML</b>'));
    expect(SafeHtml.overviewHtml('**bold**'), contains('<strong>bold</strong>'));
  });

  // Open, the overview stopped one character short of its end, which cut a
  // closing tag or asterisk in half; one just too short to fold lost its last
  // twenty characters without a "....".
  testWidgets('the overview shows all of itself, open or too short to fold', (tester) async {
    final long = '${'A long overview of the film. ' * 12}It ends **bold**';
    await pumpDpad(tester, child: ExpandingText(text: long));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    var all = spans(tester).map((span) => span.$1).join();
    expect(all, contains('It ends bold'));
    expect(all, isNot(contains('*')));

    final short = '${'x' * 200} and the end.';
    await pumpDpad(
      tester,
      child: ExpandingText(key: UniqueKey(), text: short),
    );
    all = spans(tester).map((span) => span.$1).join();
    expect(all, contains('and the end.'));
    expect(all, isNot(contains('....')));
  });
}
