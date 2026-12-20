// Files handed to the app from outside it: what each platform sends, read
// into one kind of file, and the queue they wait in until the app can play.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/services/external_open.dart';

void main() {
  group('what a platform sends', () {
    test('a path, a file address, a map with a name; nothing else', () {
      expect(ExternalFile.fromPlatform('/films/Sintel.2010.mkv'), const ExternalFile('/films/Sintel.2010.mkv'));
      expect(ExternalFile.fromPlatform('  "D:\\Films\\Sintel.mkv"  '), const ExternalFile('D:\\Films\\Sintel.mkv'));
      final fromUri = ExternalFile.fromPlatform(Uri.file('/films/Big Buck Bunny.mp4', windows: false).toString())!;
      expect(fromUri.location, Platform.isWindows ? '\\films\\Big Buck Bunny.mp4' : '/films/Big Buck Bunny.mp4');
      expect(
        ExternalFile.fromPlatform({'location': 'content://media/external/video/media/42', 'name': 'Holiday.mp4'}),
        const ExternalFile('content://media/external/video/media/42', displayName: 'Holiday.mp4'),
      );
      expect(ExternalFile.fromPlatform({'location': 'content://x/1', 'name': '  '})!.displayName, isNull);
      for (final nothing in [
        null,
        '',
        '   ',
        12,
        <String, Object?>{},
        <String, Object?>{'name': 'x.mkv'},
      ]) {
        expect(ExternalFile.fromPlatform(nothing), isNull, reason: '$nothing');
      }
    });

    test('playable: a video by its extension; a content address by the filter it came through', () {
      expect(const ExternalFile('/films/Sintel.mkv').playable, isTrue);
      expect(const ExternalFile('/films/SINTEL.M2TS').playable, isTrue);
      expect(const ExternalFile('/notes/todo.txt').playable, isFalse);
      expect(const ExternalFile('/music/song.flac').playable, isFalse);
      expect(const ExternalFile('content://downloads/7').playable, isTrue);
      expect(const ExternalFile('content://downloads/7', displayName: 'clip.webm').name, 'clip.webm');
      expect(const ExternalFile('/films/Sintel.mkv').name, 'Sintel.mkv');
    });
  });

  group('the command line', () {
    test('files only: flags, folders and names that are not there are left out', () {
      final files = {'/films/Sintel.mkv', '/films/Notes.txt'};
      final found = externalFilesFromArguments([
        '--htpc',
        '/films/Sintel.mkv',
        '--perf-window=0,0',
        '/films',
        '/films/Gone.mkv',
        '/films/Notes.txt',
      ], isFile: files.contains);
      // The text file is still handed over: the host says it cannot play it.
      expect(found.map((file) => file.location), ['/films/Sintel.mkv', '/films/Notes.txt']);
    });

    test('a real file on disk is found, a missing one is not', () {
      final dir = Directory.systemTemp.createTempSync('external_open');
      addTearDown(() => dir.deleteSync(recursive: true));
      final film = File('${dir.path}${Platform.pathSeparator}Sintel.2010.mkv')..writeAsStringSync('x');
      final found = externalFilesFromArguments([film.path, '${dir.path}${Platform.pathSeparator}gone.mkv', dir.path]);
      expect(found, [ExternalFile(film.path)]);
    });

    test('nothing for a start without files', () {
      expect(externalFilesFromArguments(const []), isEmpty);
      expect(externalFilesFromArguments(const ['--skipNotifications']), isEmpty);
    });
  });

  group('the queue', () {
    test('files wait, in order, each once, until taken', () async {
      final queue = ExternalOpenQueue();
      var arrivals = 0;
      queue.arrivals.listen((_) => arrivals++);
      expect(queue.isEmpty, isTrue);
      queue.add(const [ExternalFile('/a.mkv'), ExternalFile('/b.mp4')]);
      // The command line and the host both told of the first.
      queue.add(const [ExternalFile('/a.mkv')]);
      queue.add(const []);
      expect(arrivals, 1);
      expect(queue.takeAll(), const [ExternalFile('/a.mkv'), ExternalFile('/b.mp4')]);
      expect(queue.isEmpty, isTrue);
      expect(queue.takeAll(), isEmpty);
      // Taken, the same file can come again: opened a second time.
      queue.add(const [ExternalFile('/a.mkv')]);
      expect(arrivals, 2);
    });
  });

  group('the host channel', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(ExternalOpenChannel.channel, null));

    test('what the host held is taken at ready, what comes after through open', () async {
      if (!ExternalOpenChannel.supported) return;
      messenger.setMockMethodCallHandler(ExternalOpenChannel.channel, (call) async {
        if (call.method == 'ready') {
          return [
            '/films/Held.mkv',
            {'location': 'content://media/1', 'name': 'Phone.mp4'},
          ];
        }
        return null;
      });
      final queue = ExternalOpenQueue();
      await ExternalOpenChannel.attach(queue);
      expect(queue.takeAll(), const [
        ExternalFile('/films/Held.mkv'),
        ExternalFile('content://media/1', displayName: 'Phone.mp4'),
      ]);

      await messenger.handlePlatformMessage(
        ExternalOpenChannel.channel.name,
        ExternalOpenChannel.channel.codec.encodeMethodCall(const MethodCall('open', ['/films/Later.mp4'])),
        (_) {},
      );
      expect(queue.takeAll(), const [ExternalFile('/films/Later.mp4')]);
    });

    test('a host without the channel leaves the command line', () async {
      if (!ExternalOpenChannel.supported) return;
      final queue = ExternalOpenQueue()..add(const [ExternalFile('/films/Arg.mkv')]);
      await ExternalOpenChannel.attach(queue);
      expect(queue.takeAll(), const [ExternalFile('/films/Arg.mkv')]);
    });
  });
}
