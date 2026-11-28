// Home: the banner over continue watching, next up and the latest rows, in
// every look and at every size - at the top, and scrolled to the rows.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('home', (r) async {
    await r.open('/dashboard');
    expect(find.text('Continue Watching'), findsWidgets);
    await r.capture('home');
    await r.scroll(r.size.size.height * 0.7);
    await r.capture('home_rows');
    // The bar a phone slides in over the page.
    if (r.size.layoutMode == LayoutMode.single) {
      await r.scroll(-r.size.size.height);
      r.tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
      await r.settle();
      expect(find.byKey(const Key('navigation_drawer')), findsOneWidget);
      await r.capture('home_drawer');
    }
  });
}
