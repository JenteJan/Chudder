// A detail page scrolled: its title passed in under the back button and sat
// there, half covered, with nothing else saying what the page was. The top
// row now carries the name once the title has gone under it, and the title
// makes way. And a film without chapters says nothing about chapters: the
// heading that held its place was for a show's episodes, which differ.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';

import 'harness/screen_app.dart';

/// The top row's copy of the name, and how visible it is.
double _topRowTitle(ScreenRender r, String name) {
  final text = find.text(name, skipOffstage: false).evaluate().where((element) {
    var inLine = false;
    element.visitAncestorElements((ancestor) {
      if (ancestor.widget is DetailTitleLine) inLine = true;
      return !inLine;
    });
    return !inLine;
  });
  expect(text, isNotEmpty, reason: 'no name in the top row');
  final fade = find.ancestor(
    of: find.byElementPredicate((e) => e == text.first),
    matching: find.byType(AnimatedOpacity),
  );
  return (fade.evaluate().first.widget as AnimatedOpacity).opacity;
}

/// How visible the page's own title lines are.
List<double> _titleLines(ScreenRender r) => [
  for (final line in find.byType(DetailTitleLine, skipOffstage: false).evaluate())
    (find
                .descendant(of: find.byElementPredicate((e) => e == line), matching: find.byType(AnimatedOpacity))
                .evaluate()
                .first
                .widget
            as AnimatedOpacity)
        .opacity,
];

void main() {
  const sizes = [ScreenSize.phone, ScreenSize.desktop, ScreenSize.tv];

  renderScreen('title_hands_over_to_top_row', sizes: sizes, (r) async {
    await r.open('/details?id=show-0');
    final name = r.cat.get('show-0').name!;
    expect(_topRowTitle(r, name), 0, reason: 'the top row names the page over its own title');
    expect(_titleLines(r), everyElement(1.0));

    // A little way down: the title is still below the row.
    await r.scroll(40);
    expect(_topRowTitle(r, name), 0);
    expect(_titleLines(r), everyElement(1.0));

    // Far enough that the title has gone in under the back button.
    await r.scroll(r.size.size.height);

    expect(_topRowTitle(r, name), 1, reason: 'nothing names the page once its title is under the row');
    expect(_titleLines(r), everyElement(0.0), reason: 'the title still sits under the back button');
    await r.capture('title_scrolled');

    // Back to the top: the title is the page's again.
    await r.scroll(-10000);
    expect(_topRowTitle(r, name), 0);
    expect(_titleLines(r), everyElement(1.0));
  });

  // The name in the top row stands for the title up the page, and a tap on
  // it goes back there.
  renderScreen('top_row_title_scrolls_to_top', sizes: const [ScreenSize.phone, ScreenSize.desktop], (r) async {
    await r.open('/details?id=show-0');
    final name = r.cat.get('show-0').name!;
    await r.scroll(r.size.size.height * 2);
    expect(_topRowTitle(r, name), 1);
    final scrolled = Scrollable.of(find.byType(DetailTitleLine, skipOffstage: false).evaluate().first).position;
    expect(scrolled.pixels, greaterThan(0));

    await r.tester.tap(find.text(name).hitTestable().last);
    await r.settle();
    expect(scrolled.pixels, scrolled.minScrollExtent, reason: 'the tap left the page where it was');
    expect(_topRowTitle(r, name), 0);
    expect(_titleLines(r), everyElement(1.0));
  });

  renderScreen('film_without_chapters', sizes: sizes, (r) async {
    r.cat.byId['movie-0'] = r.cat.get('movie-0').copyWith(chapters: const []);
    await r.open('/details?id=movie-0');
    await r.scroll(r.size.size.height);
    expect(find.text('No chapters available', skipOffstage: false), findsNothing);
  });

  renderScreen('film_with_chapters', sizes: sizes, (r) async {
    await r.open('/details?id=movie-0');
    expect(await r.scrollTo(find.text('Chapters')), isTrue, reason: 'the chapters heading is gone');
  });
}
