// mpv's own log for a QA run: only with CHUDDER_MPV_LOG set, one file per
// context.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/mpv_contexts.dart';

void main() {
  test('nothing is written without a folder', () {
    expect(mpvLogFile(null, 1), isNull);
    expect(mpvLogFile('', 1), isNull);
  });

  test('each context its own file in the folder', () {
    final sep = Platform.pathSeparator;
    expect(mpvLogFile('D:${sep}qa', 1), 'D:${sep}qa${sep}mpv-$pid-1.log');
    expect(mpvLogFile('D:${sep}qa', 2), isNot(mpvLogFile('D:${sep}qa', 1)));
  });

  test('the log goes in with the options a context gets before its render context', () {
    expect(earlyMpvOptions(windows: false), isEmpty);
    expect(earlyMpvOptions(windows: false, logFile: 'x.log'), {'log-file': 'x.log'});
    // Only the interop the D3D11 decoder uses; the rest cost render context time.
    expect(earlyMpvOptions(windows: true), {'gpu-hwdec-interop': 'd3d11va'});
  });
}
