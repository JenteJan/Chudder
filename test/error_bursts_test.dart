// The crash log's gate for errors that repeat: the first of a kind through,
// its repeats counted and reported once a window.

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/error_bursts.dart';

StackTrace _stack(List<String> frames) => StackTrace.fromString(
  [
    for (final (i, frame) in frames.indexed)
      '#$i      $frame (package:x/x.dart:1:1)',
  ].join('\n'),
);

void main() {
  final floater = _stack([
    'RenderBox.size',
    'RenderFractionalTranslation.applyPaintTransform',
    'RenderObject.getTransformTo',
    'RenderBox.localToGlobal',
    '_FloaterState.getOverlayConstraints',
  ]);

  test(
    'the first is logged, repeats in the window are counted and reported once',
    () {
      fakeAsync((async) {
        final reports = <(String, int)>[];
        final bursts = ErrorBursts(
          onRepeats: (message, repeats) => reports.add((message, repeats)),
        );
        final signature = ErrorBursts.signatureOf(
          StateError('not laid out'),
          floater,
        );

        expect(
          bursts.admit(signature, 'not laid out'),
          isTrue,
          reason: 'the first one',
        );
        for (var i = 0; i < 300; i++) {
          expect(
            bursts.admit(signature, 'not laid out'),
            isFalse,
            reason: 'a repeat',
          );
          async.elapse(const Duration(milliseconds: 16));
        }
        // 300 frames is 4.8 s: the window is not over yet.
        expect(reports, isEmpty);
        async.elapse(const Duration(milliseconds: 300));
        expect(reports, [('not laid out', 300)]);

        // Still coming: counted on, not let through in full again.
        expect(bursts.admit(signature, 'not laid out'), isFalse);
        async.elapse(const Duration(seconds: 5));
        expect(reports.last, ('not laid out', 1));

        // A whole window without it: the next is news again.
        async.elapse(const Duration(seconds: 5));
        expect(reports, hasLength(2));
        expect(bursts.admit(signature, 'not laid out'), isTrue);
        bursts.dispose();
      });
    },
  );

  test(
    'another error, or the same one from somewhere else, is let through',
    () {
      fakeAsync((async) {
        final bursts = ErrorBursts(onRepeats: (_, _) {});
        final a = ErrorBursts.signatureOf(StateError('not laid out'), floater);
        final otherMessage = ErrorBursts.signatureOf(
          StateError('something else'),
          floater,
        );
        final otherPlace = ErrorBursts.signatureOf(
          StateError('not laid out'),
          _stack(['Somewhere.else']),
        );
        final otherKind = ErrorBursts.signatureOf(
          ArgumentError('not laid out'),
          floater,
        );
        expect(bursts.admit(a, 'a'), isTrue);
        expect(bursts.admit(otherMessage, 'b'), isTrue);
        expect(bursts.admit(otherPlace, 'c'), isTrue);
        expect(bursts.admit(otherKind, 'd'), isTrue);
        bursts.dispose();
      });
    },
  );

  test('a render box\'s id does not make the same error a new one', () {
    // A box built anew each frame has a new id each frame.
    expect(
      ErrorBursts.signatureOf(
        StateError(
          'RenderBox was not laid out: RenderFractionalTranslation#457da',
        ),
        floater,
      ),
      ErrorBursts.signatureOf(
        StateError(
          'RenderBox was not laid out: RenderFractionalTranslation#b4891',
        ),
        floater,
      ),
    );
    // Only the top of the stack counts: what called it further down may vary.
    expect(
      ErrorBursts.signatureOf(
        StateError('x'),
        _stack(['a', 'b', 'c', 'd', 'e']),
      ),
      ErrorBursts.signatureOf(
        StateError('x'),
        _stack(['a', 'b', 'c', 'd', 'f']),
      ),
    );
  });

  test(
    'past the number of kinds it follows, an error is let through unfollowed',
    () {
      fakeAsync((async) {
        final bursts = ErrorBursts(onRepeats: (_, _) {}, maxTracked: 2);
        expect(bursts.admit('a', 'a'), isTrue);
        expect(bursts.admit('b', 'b'), isTrue);
        expect(bursts.admit('c', 'c'), isTrue);
        expect(
          bursts.admit('c', 'c'),
          isTrue,
          reason: 'not followed, so never held back',
        );
        bursts.dispose();
      });
    },
  );
}
