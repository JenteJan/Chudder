// "Settings changed on another device" once per run of changes, and not
// again for the same part soon after.

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/settings_sync/sync_notice.dart';
import 'package:chudder/util/settings_transfer.dart';

void main() {
  test('a burst of changes is said once, together', () {
    fakeAsync((async) {
      final said = <(Set<SettingsSection>, List<String>)>[];
      final gate = SyncNoticeGate(
        onNotice: (sections, by) => said.add((sections, by)),
        clock: () => DateTime(2026).add(async.elapsed),
      );
      gate.add({SettingsSection.subtitles}, 'Phone');
      async.elapse(const Duration(seconds: 2));
      gate.add({SettingsSection.player}, 'Phone');
      async.elapse(const Duration(seconds: 2));
      gate.add({SettingsSection.subtitles}, 'Laptop');
      async.elapse(const Duration(seconds: 2));
      expect(said, isEmpty, reason: 'still changing');
      async.elapse(const Duration(seconds: 2));
      expect(said, hasLength(1));
      expect(said.single.$1, {SettingsSection.subtitles, SettingsSection.player});
      expect(said.single.$2, ['Phone', 'Laptop']);
      gate.dispose();
    });
  });

  test('the same part is not said again for a while; another part is', () {
    fakeAsync((async) {
      final said = <Set<SettingsSection>>[];
      final gate = SyncNoticeGate(
        onNotice: (sections, _) => said.add(sections),
        clock: () => DateTime(2026).add(async.elapsed),
      );
      gate.add({SettingsSection.subtitles}, 'Phone');
      async.elapse(const Duration(seconds: 5));
      gate.add({SettingsSection.subtitles}, 'Phone');
      async.elapse(const Duration(minutes: 5));
      expect(said, [
        {SettingsSection.subtitles},
      ]);
      gate.add({SettingsSection.subtitles, SettingsSection.home}, 'Phone');
      async.elapse(const Duration(seconds: 5));
      expect(said.last, {SettingsSection.home});
      async.elapse(const Duration(minutes: 15));
      gate.add({SettingsSection.subtitles}, 'Phone');
      async.elapse(const Duration(seconds: 5));
      expect(said.last, {SettingsSection.subtitles}, reason: 'long enough after');
      expect(said, hasLength(3));
      gate.dispose();
    });
  });
}
