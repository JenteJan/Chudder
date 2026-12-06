import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;

import 'package:chudder/wrappers/players/mpv_contexts.dart';

void main() {
  late Directory directory;

  setUp(() => directory = Directory.systemTemp.createTempSync('mpv_contexts_test'));
  tearDown(() => directory.deleteSync(recursive: true));

  test('a later isolate of the same process gets the contexts the earlier one still held', () {
    final earlier = MpvContextList.forProcess(directory, '100-555')..takeLeftovers();
    earlier
      ..add(0x1000)
      ..add(0x2000)
      ..add(0x3000)
      ..remove(0x2000);

    final later = MpvContextList.forProcess(directory, '100-555');
    expect(later.takeLeftovers(), unorderedEquals([0x1000, 0x3000]));
    // Taken once: the next isolate after this one does not release them again.
    expect(MpvContextList.forProcess(directory, '100-555').takeLeftovers(), isEmpty);
  });

  test('a context disposed before the isolate ended is not a leftover', () {
    final earlier = MpvContextList.forProcess(directory, '100-555')..takeLeftovers();
    earlier
      ..add(0x1000)
      ..remove(0x1000);

    expect(File(path.join(directory.path, '100-555')).existsSync(), isFalse);
    expect(MpvContextList.forProcess(directory, '100-555').takeLeftovers(), isEmpty);
  });

  test('another process its contexts are never touched, and its list goes', () {
    MpvContextList.forProcess(directory, '100-555')
      ..takeLeftovers()
      ..add(0x1000);
    // The same pid, started later: a different process.
    final next = MpvContextList.forProcess(directory, '100-777');
    expect(next.takeLeftovers(), isEmpty);
    expect(directory.listSync(), isEmpty);
  });

  test('a missing list or a damaged line yields nothing to release', () {
    expect(MpvContextList.forProcess(Directory(path.join(directory.path, 'none')), '1-1').takeLeftovers(), isEmpty);
    File(path.join(directory.path, '1-1')).writeAsStringSync('12\nnot an address\n0\n');
    expect(MpvContextList.forProcess(directory, '1-1').takeLeftovers(), [12]);
  });
}
