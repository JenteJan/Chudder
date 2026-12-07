// The wait the track picks at the start of a file make for mpv to have opened
// it (see MpvFileOpening).

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/mpv_file_opening.dart';

void main() {
  /// Whether [future] is done once everything queued so far has run.
  Future<bool> isDone(Future<void> future) async {
    var done = false;
    future.then((_) => done = true);
    await pumpEventQueue();
    return done;
  }

  test('with no file being opened a pick goes ahead at once', () async {
    final opening = MpvFileOpening();
    expect(opening.isOpening, isFalse);
    expect(await isDone(opening.untilOpened()), isTrue);
  });

  test('a pick waits for the file to be loaded, after its start', () async {
    final opening = MpvFileOpening()..begin();
    final pick = opening.untilOpened();
    expect(await isDone(pick), isFalse);
    opening.startFile();
    expect(await isDone(pick), isFalse);
    opening.fileLoaded();
    expect(await isDone(pick), isTrue);
    expect(opening.isOpening, isFalse);
  });

  test(
    'the file before, loaded late, does not count for the next one',
    () async {
      final opening = MpvFileOpening()
        ..begin()
        ..startFile()
        // The next load is asked for while the first is still opening.
        ..begin();
      final pick = opening.untilOpened();
      opening.fileLoaded();
      expect(await isDone(pick), isFalse);
      opening
        ..startFile()
        ..fileLoaded();
      expect(await isDone(pick), isTrue);
    },
  );

  test(
    'a pick asked for during one load waits for the load that replaced it',
    () async {
      final opening = MpvFileOpening()..begin();
      final early = opening.untilOpened();
      opening
        ..begin()
        ..startFile()
        ..fileLoaded();
      expect(await isDone(early), isTrue);
    },
  );

  test('a file that does not open holds a pick no longer than the timeout', () {
    fakeAsync((async) {
      final opening = MpvFileOpening()..begin();
      var done = false;
      opening
          .untilOpened(timeout: const Duration(seconds: 10))
          .then((_) => done = true);
      async.elapse(const Duration(seconds: 9));
      expect(done, isFalse);
      async.elapse(const Duration(seconds: 1));
      expect(done, isTrue);
    });
  });

  test('a player that goes away lets every pick go', () async {
    final opening = MpvFileOpening()
      ..begin()
      ..startFile();
    final pick = opening.untilOpened();
    opening.release();
    expect(await isDone(pick), isTrue);
  });
}
