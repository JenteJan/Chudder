// The launcher's Continue watching row stayed empty on a television: from
// Android 11 on, an app sees another app's content provider only when its
// manifest says it looks for it, so the television's programme provider was
// out of sight, the app took the row for missing, and never wrote it.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the manifest asks to see the television\'s programme provider', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    final queries = RegExp(r'<queries>([\s\S]*?)</queries>').firstMatch(manifest)?.group(1);
    expect(queries, isNotNull, reason: 'no <queries> in the manifest');
    expect(
      queries,
      contains('<provider android:authorities="android.media.tv"'),
      reason: 'without it the Continue watching row is never written',
    );
    expect(manifest, contains('com.android.providers.tv.permission.WRITE_EPG_DATA'));
  });
}
