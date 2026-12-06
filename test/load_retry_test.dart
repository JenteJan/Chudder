// A load that has not come in after five seconds: a slow transcode is
// waited on, not opened again from scratch.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/lib_mpv.dart';

void main() {
  test('mpv still has the file open: wait on it', () {
    expect(nextLoadRetry(pastCap: false, idleActive: 'no'), LoadRetry.keepWaiting);
  });

  test('mpv has nothing open: open it again', () {
    expect(nextLoadRetry(pastCap: false, idleActive: 'yes'), LoadRetry.reopen);
  });

  test('mpv cannot be asked (the web): open it again, as before', () {
    expect(nextLoadRetry(pastCap: false, idleActive: null), LoadRetry.reopen);
  });

  test('after a minute of tries, give up either way', () {
    expect(nextLoadRetry(pastCap: true, idleActive: 'no'), LoadRetry.giveUp);
    expect(nextLoadRetry(pastCap: true, idleActive: 'yes'), LoadRetry.giveUp);
  });
}
