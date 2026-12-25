// The check for a new version: twice a day, sooner after one that failed, and
// what was found is not forgotten when a later one fails.

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/update_provider.dart';
import 'package:chudder/util/update_checker.dart';

class _Checker extends UpdateChecker {
  int checks = 0;
  bool refused = false;
  bool offline = false;

  @override
  Future<List<ReleaseInfo>> fetchRecentReleases({int count = 5}) async {
    checks++;
    if (offline) throw StateError('no network');
    if (refused) return [];
    return [ReleaseInfo(version: '9.0.0', changelog: '', url: '', isNewerThanCurrent: true, downloads: const {})];
  }
}

class _Update extends Update {
  _Update(this._checker);
  final UpdateChecker _checker;

  @override
  UpdateChecker get updateChecker => _checker;
}

void main() {
  void run(void Function(FakeAsync clock, _Checker checker, ProviderContainer container) body) => fakeAsync((clock) {
        final checker = _Checker();
        final container = ProviderContainer(overrides: [
          updateProvider.overrideWith(() => _Update(checker)),
        ]);
        container.listen(updateProvider, (_, _) {});
        body(clock, checker, container);
        container.dispose();
      });

  test('half a minute after the start, then twice a day', () {
    run((clock, checker, _) {
      clock.elapse(const Duration(seconds: 29));
      expect(checker.checks, 0);
      clock.elapse(const Duration(seconds: 1));
      expect(checker.checks, 1);
      clock.elapse(const Duration(hours: 11));
      expect(checker.checks, 1);
      clock.elapse(const Duration(hours: 36));
      expect(checker.checks, 4);
    });
  });

  test('one that fails is made again soon, and what was known stays', () {
    run((clock, checker, container) {
      checker.offline = true;
      clock.elapse(const Duration(minutes: 1));
      checker.offline = false;
      clock.elapse(const Duration(minutes: 30));
      expect(checker.checks, 2);
      expect(container.read(updateProvider).latestRelease?.version, '9.0.0');

      checker.refused = true;
      clock.elapse(const Duration(hours: 13));
      expect(checker.checks, greaterThan(2));
      expect(container.read(updateProvider).latestRelease?.version, '9.0.0');
    });
  });
}
