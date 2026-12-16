// The downloads folder's bookmark is a macOS thing: only macOS answers the
// pigeon. Closing the app elsewhere called it anyway, and every close on
// Windows logged a SEVERE PlatformException.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/sync_folder_bookmark.dart';

const _prefix = 'dev.flutter.pigeon.uk_jentejan_chudder.directory_bookmark.DirectoryBookmark.';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final asked = <String>[];

  setUp(() {
    asked.clear();
    for (final method in ['saveDirectory', 'resolveDirectory', 'closeDirectory']) {
      messenger.setMockMessageHandler('$_prefix$method', (message) async {
        asked.add(method);
        const codec = StandardMessageCodec();
        // A pigeon reply: a list holding the result.
        return codec.encodeMessage(<Object?>[method == 'resolveDirectory' ? '/Users/me/Movies' : null]);
      });
    }
  });

  tearDown(() {
    SyncFolderBookmark.debugSupported = null;
    for (final method in ['saveDirectory', 'resolveDirectory', 'closeDirectory']) {
      messenger.setMockMessageHandler('$_prefix$method', null);
    }
  });

  test('where there are no bookmarks, nothing is asked of the platform', () async {
    SyncFolderBookmark.debugSupported = false;
    await SyncFolderBookmark.close();
    expect(await SyncFolderBookmark.resolve(), isNull);
    expect(await SyncFolderBookmark.save('D:/Downloads'), 'D:/Downloads');
    expect(asked, isEmpty);
  });

  test('closing on a platform without them does not throw', () async {
    SyncFolderBookmark.debugSupported = false;
    for (final method in ['saveDirectory', 'resolveDirectory', 'closeDirectory']) {
      messenger.setMockMessageHandler('$_prefix$method', null);
    }
    // No handler at all, as on Windows: the call is never made.
    await expectLater(SyncFolderBookmark.close(), completes);
  });

  test('on macOS the folder is kept, opened and let go of', () async {
    SyncFolderBookmark.debugSupported = true;
    expect(await SyncFolderBookmark.save('/Users/me/Movies'), '/Users/me/Movies');
    expect(asked, ['closeDirectory', 'saveDirectory', 'resolveDirectory']);
    asked.clear();
    expect(await SyncFolderBookmark.resolve(), '/Users/me/Movies');
    await SyncFolderBookmark.close();
    expect(asked, ['resolveDirectory', 'closeDirectory']);
  });
}
