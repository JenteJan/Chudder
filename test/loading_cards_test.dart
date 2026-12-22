// The loading card closes by itself and takes nothing else along, and what
// waits for it comes up over the page that was opened after it.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/item_base_model/loading_cards.dart';

void main() {
  final navigator = GlobalKey<NavigatorState>();

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(navigatorKey: navigator, home: const Text('home')));
    unawaited(LoadingCards.show(context: navigator.currentContext!, builder: (_) => const Text('loading')));
    await tester.pumpAndSettle();
    expect(find.text('loading'), findsOneWidget);
  }

  testWidgets('a question asked while it loads outlives the card under it', (tester) async {
    await open(tester);
    String? answer;
    unawaited(
      showDialog<String>(
        context: navigator.currentContext!,
        builder: (context) => TextButton(onPressed: () => Navigator.pop(context, 'yes'), child: const Text('question')),
      ).then((value) => answer = value),
    );
    await tester.pumpAndSettle();

    LoadingCards.closeAll();
    await tester.pumpAndSettle();
    expect(find.text('loading'), findsNothing);
    await tester.tap(find.text('question'));
    await tester.pumpAndSettle();
    expect(answer, 'yes');
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('closing when it is gone already leaves the page alone', (tester) async {
    await open(tester);
    LoadingCards.closeAll();
    LoadingCards.closeAll();
    await tester.pumpAndSettle();
    LoadingCards.closeAll();
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('what waits for the card comes after the page opened behind it', (tester) async {
    await open(tester);
    var settled = false;
    unawaited(LoadingCards.settled().then((_) => settled = true));
    await tester.pump(const Duration(seconds: 5));
    expect(settled, isFalse);

    LoadingCards.closeAll();
    unawaited(navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Text('player'))));
    await tester.pump();
    expect(settled, isFalse);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    expect(settled, isTrue);
    expect(find.text('player'), findsOneWidget);
  });

  testWidgets('nothing loading: no wait', (tester) async {
    var settled = false;
    unawaited(LoadingCards.settled().then((_) => settled = true));
    await tester.pump();
    expect(settled, isTrue);
  });
}
