// A run of jumps in the player keeps one toast and one way back: Undo goes
// to where the run began, not one step back, and the toast is moved on
// rather than stacked.

import 'package:flutter/material.dart';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/seek_undo_provider.dart';

import 'dpad/dpad_walk.dart';

class _Film {
  Duration position = const Duration(minutes: 10);
  String? item = 'film';
  final seeks = <Duration>[];

  SeekUndo undo() => SeekUndo(
    position: () => position,
    seekTo: (target) {
      seeks.add(target);
      position = target;
    },
    itemId: () => item,
  );
}

void main() {
  test('a run of jumps undoes to where it began, in one go', () {
    fakeAsync((async) {
      final film = _Film();
      final undo = film.undo();
      undo.seek(const Duration(minutes: 40));
      async.elapse(const Duration(seconds: 6));
      undo.seek(const Duration(minutes: 70));
      // Each seek starts the window again: 6 + 6 s is past the first one's.
      async.elapse(const Duration(seconds: 6));
      undo.seek(const Duration(minutes: 69), opensUndo: false);
      async.elapse(const Duration(seconds: 9));
      expect(undo.origin, const Duration(minutes: 10));
      expect(undo.undo(), isTrue);
      expect(film.position, const Duration(minutes: 10));
      expect(undo.undo(), isFalse, reason: 'one undo for the run');
    });
  });

  test('the window closes ten seconds after the last seek', () {
    fakeAsync((async) {
      final undo = _Film().undo();
      undo.seek(const Duration(minutes: 40));
      async.elapse(SeekUndo.window + const Duration(milliseconds: 1));
      expect(undo.undo(), isFalse);
    });
  });

  test('skips open no undo; a short jump neither', () {
    final film = _Film();
    final undo = film.undo();
    undo.seek(const Duration(minutes: 30), opensUndo: false);
    undo.seek(const Duration(minutes: 30, seconds: 20));
    expect(undo.origin, isNull);
    undo.clear();
  });

  test('no way back into another film', () {
    fakeAsync((async) {
      final film = _Film();
      final undo = film.undo();
      undo.seek(const Duration(minutes: 40));
      film.item = 'next';
      expect(undo.undo(), isFalse);
      expect(film.position, const Duration(minutes: 40));
    });
  });

  test('a skip goes to the player as one of a run of seeks, a jump as an exact seek', () {
    final exact = <Duration>[];
    final paced = <Duration>[];
    final undo = SeekUndo(
      position: () => const Duration(minutes: 10),
      seekTo: exact.add,
      scrubTo: paced.add,
      itemId: () => 'film',
    );
    undo.seek(const Duration(minutes: 10, seconds: 30), opensUndo: false, scrub: true);
    undo.seek(const Duration(minutes: 40));
    expect(paced, [const Duration(minutes: 10, seconds: 30)]);
    expect(exact, [const Duration(minutes: 40)]);
  });

  testWidgets('one toast for the run, moved on and taken down by Undo', (tester) async {
    final film = _Film();
    final undo = film.undo();
    await tester.pumpWidget(dpadApp(child: const SizedBox.expand(), size: const Size(1280, 800)));
    final context = tester.element(find.byType(SizedBox).last);
    undo.seek(const Duration(minutes: 40), context: context);
    await tester.pump(const Duration(milliseconds: 400));
    undo.seek(const Duration(minutes: 70), context: context);
    await tester.pump(const Duration(milliseconds: 400));
    undo.seek(const Duration(minutes: 90), context: context);
    await tester.pump(const Duration(milliseconds: 400));
    // A remote is in hand: Back is the way back, and the toast says so.
    expect(find.textContaining('Back returns to'), findsOneWidget);
    expect(find.textContaining('1:30:00'), findsOneWidget);
    expect(find.textContaining('10:00'), findsOneWidget);
    expect(undo.undo(), isTrue);
    await tester.pumpAndSettle();
    expect(find.textContaining('Back returns to'), findsNothing);
    expect(film.position, const Duration(minutes: 10));
  });
}
