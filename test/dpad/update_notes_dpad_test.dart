// A release's notes in About, by remote: the release opens and closes, and
// every download under its notes is a stop - the notes themselves are text
// (markdown through SafeHtml) and take no stop of their own.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/settings/widgets/settings_update_information.dart';
import 'package:chudder/util/update_checker.dart';

import 'dpad_walk.dart';

void main() {
  testWidgets('release notes: the release and every download by remote', (
    tester,
  ) async {
    final release = ReleaseInfo(
      version: 'v9.9.9',
      changelog:
          '## Fixes\n\n- A **bold** fix\n- Another one\n\n```\ncode\n```',
      url: 'https://example.invalid/release',
      isNewerThanCurrent: true,
      downloads: const {
        'chudder-android.apk': 'https://example.invalid/a.apk',
        'chudder-windows-setup.exe': 'https://example.invalid/w.exe',
        'chudder-linux.AppImage': 'https://example.invalid/l.AppImage',
      },
    );
    await pumpDpad(
      tester,
      child: SingleChildScrollView(
        child: UpdateInformation(releaseInfo: release, expanded: true),
      ),
    );
    expect(find.textContaining('bold', findRichText: true), findsOneWidget);
    // On the release's own row, as arriving from the setting above it.
    Focus.of(tester.element(find.text('v9.9.9'))).requestFocus();
    await tester.pump();

    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(UpdateInformation));
  });
}
