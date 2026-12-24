import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/write_whole.dart';

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('write_whole'));
  tearDown(() => folder.deleteSync(recursive: true));

  test('who reads while it is written over and over never gets a half file', () async {
    final file = File('${folder.path}/data.json');
    String whole(int i) => '$i'.padRight(200000, 'x');
    await file.writeWhole(whole(0));
    var done = false;
    final writing = Future.wait([
      for (var i = 1; i < 40; i++) file.writeWhole(whole(i)),
    ]).whenComplete(() => done = true);
    var reads = 0;
    while (!done) {
      expect(file.readAsStringSync().length, 200000);
      reads++;
      await Future<void>.delayed(Duration.zero);
    }
    await writing;
    expect(reads, greaterThan(1));
    expect(folder.listSync().length, 1, reason: 'nothing is left beside it');
  });

  test('a folder that is gone still says so', () async {
    await expectLater(File('${folder.path}/gone/data.json').writeWhole('x'), throwsA(isA<FileSystemException>()));
  });

  test('a file somebody has open is written all the same', () async {
    final file = File('${folder.path}/data.json')..writeAsStringSync('old');
    final open = file.openSync();
    await file.writeWhole('new');
    open.closeSync();
    expect(file.readAsStringSync(), 'new');
    expect(folder.listSync().length, 1);
  });
}
