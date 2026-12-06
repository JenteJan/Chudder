import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/shared/media/expanding_text.dart';
import 'package:chudder/widgets/shared/safe_html.dart';

import '../dpad/dpad_walk.dart';
import '../helpers/rich_text_spans.dart';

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

  testWidgets('Markdown renders: bold, italics, links and lists, no marks left', (tester) async {
    await pump(
      tester,
      'A **bold** start and an *italic* turn.\n\n'
      '- first point\n- second point\n\n'
      'More at [the site](https://example.org).',
    );
    final all = drawnText(tester);
    expect(all, contains('bold'));
    expect(all, contains('second point'));
    expect(all, contains('the site'));
    for (final mark in ['**', '](', '- first']) {
      expect(all, isNot(contains(mark)), reason: mark);
    }
    expect(drawnStyleOf(tester, 'bold')?.fontWeight, FontWeight.bold);
    expect(drawnStyleOf(tester, 'italic')?.fontStyle, FontStyle.italic);
  });

  testWidgets('HTML overviews render as before', (tester) async {
    await pump(tester, '<p>An <b>HTML</b> overview with<br>a break and <i>style</i>.</p>');
    final all = drawnText(tester);
    expect(all, isNot(contains('<b>')));
    expect(drawnStyleOf(tester, 'HTML')?.fontWeight, FontWeight.bold);
  });

  testWidgets('plain text stays plain text', (tester) async {
    await pump(tester, 'A film about a < b & c > d, at 5*3 = 15.');
    final all = drawnText(tester);
    expect(all, contains('a < b & c > d'));
    expect(all, contains('5*3'));
  });

  testWidgets('scripts, frames and handlers stay out of Markdown as out of HTML', (tester) async {
    await pump(
      tester,
      'Before\n\n<script>steal()</script>\n\n<iframe src="javascript:alert(1)">frame text</iframe>\n\n'
      '<span onclick="steal()">After</span>',
    );
    final all = drawnText(tester);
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
      final color = drawnStyleOf(tester, text)?.color;
      expect(color, isNot(const Color(0xFF000000)), reason: text);
      expect(color, isNot(const Color(0xFFFF0000)), reason: text);
      expect(color, anyOf(isNull, theme.textTheme.bodyMedium?.color), reason: text);
      expect(drawnStyleOf(tester, text)?.background, isNull, reason: text);
    }
    // What is not a colour still applies.
    expect(drawnStyleOf(tester, 'white back')?.fontWeight, FontWeight.bold);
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
    var all = drawnText(tester);
    expect(all, contains('It ends bold'));
    expect(all, isNot(contains('*')));

    final short = '${'x' * 200} and the end.';
    await pumpDpad(
      tester,
      child: ExpandingText(key: UniqueKey(), text: short),
    );
    all = drawnText(tester);
    expect(all, contains('and the end.'));
    expect(all, isNot(contains('....')));
  });

  // Folded, the overview was cut at its 200th character of source, which
  // could fall inside a Markdown mark or an HTML tag and show the half.
  testWidgets('the folded overview is cut in its words, never in a mark or a tag', (tester) async {
    final filler = 'A long overview of the film. ' * 6; // 174 characters
    for (final text in [
      '$filler and then **a bold stretch that runs well past the fold** and more words after it, ${'on and on. ' * 6}',
      '$filler<b class="x">a bold stretch</b> that runs past the fold, <i>with more</i> after it, ${'on and on. ' * 6}',
    ]) {
      await pumpDpad(tester, child: ExpandingText(key: UniqueKey(), text: text));
      final all = drawnText(tester);
      for (final broken in ['*', '<', '>', 'class']) {
        expect(all, isNot(contains(broken)), reason: '$broken in $all');
      }
      expect(all, contains(' ....'));
      expect(drawnStyleOf(tester, 'a bold')?.fontWeight, FontWeight.bold);
    }
  });

  // Whether there is enough to fold is counted on the words: an HTML overview
  // a little over the length only in its tags has nothing more to show.
  testWidgets('an overview long only in its tags does not fold', (tester) async {
    final words = 'w' * 150;
    await pumpDpad(
      tester,
      child: ExpandingText(text: '<p><span style="font-weight: bold">$words</span> <a href="https://example.org">end</a></p>'),
    );
    final all = drawnText(tester);
    expect(all, contains('end'));
    expect(all, isNot(contains('....')));
  });

  test('a cut closes every tag it leaves open and keeps short ones whole', () {
    final cut = OverviewReading.cutHtml('<p>Some <b>bold <i>words</i> here</b> after</p>', 9);
    expect(cut, '<p>Some <b>bold...</b></p>');
    expect(OverviewReading.cutHtml('Short **one**', 100), OverviewReading.html('Short **one**'));
  });

  // Markdown inside an HTML block is left as it is, as web leaves it, so its
  // marks are words to the cut: a fold in the middle showed "**bold" with no
  // close.
  testWidgets('the fold never splits a mark the parser left in the words', (tester) async {
    final filler = 'A long overview of the film. ' * 6;
    await pumpDpad(
      tester,
      child: ExpandingText(text: '<div>\n$filler and then **a bold stretch that runs past the fold** and on.\n</div>'),
    );
    final all = drawnText(tester);
    expect(all, contains('and then ....'));
    expect(all, isNot(contains('*')));

    expect(
      OverviewReading.cutHtml('<div>\nSome words __then a long marked stretch__ after\n</div>', 25),
      '<div> Some words...</div>',
    );
    // snake_case is no mark: the cut stays in its words.
    expect(OverviewReading.cutHtml('<div>\nRun a_b and then c_d here\n</div>', 16), '<div> Run a_b and...</div>');
  });

  // A cut in the first word of a bold stretch or a link kept its first letters.
  test('a cut in the first word of a stretch goes back to before it', () {
    expect(OverviewReading.cutHtml('Plain words and **more bold words** after', 17), '<p>Plain words and...</p>');
    expect(OverviewReading.cutHtml('Plain words and [a link](https://example.org) after', 16), '<p>Plain words and...</p>');
    // Within one word across stretches there is nothing to go back to.
    expect(OverviewReading.cutHtml('Plain wor**ds** after', 10), '<p>Plain wor<strong>d...</strong></p>');
  });
}
