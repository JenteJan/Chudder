import 'dart:async';
import 'dart:developer';

import 'package:flutter/foundation.dart';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/util/update_checker.dart';

part 'update_provider.freezed.dart';
part 'update_provider.g.dart';

final hasNewUpdateProvider = Provider<bool>((ref) {
  final latestRelease = ref.watch(updateProvider).latestRelease;
  final lastViewedVersion = ref.watch(clientSettingsProvider.select((value) => value.lastViewedUpdate));

  final latestVersion = latestRelease?.version;

  if (latestVersion == null || lastViewedVersion == null) {
    return false;
  }

  return latestVersion != lastViewedVersion;
});

@Riverpod(keepAlive: true)
class Update extends _$Update {
  final updateChecker = UpdateChecker();

  /// How long what was answered is good for.
  static const _every = Duration(hours: 12);

  Timer? _timer;
  DateTime? _answered;

  @override
  UpdatesModel build() {
    ref.listen(
        clientSettingsProvider.select((value) => value.checkForUpdates), (previous, next) => toggleUpdateChecker(next));
    final checkForUpdates = ref.read(clientSettingsProvider.select((value) => value.checkForUpdates));

    ref.onDispose(() => _timer?.cancel());

    // Half a minute in. This is a call to GitHub that used to go out on the
    // first frame, beside the requests the dashboard was waiting on.
    if (checkForUpdates) _timer = Timer(const Duration(seconds: 30), _check);

    return UpdatesModel();
  }

  void toggleUpdateChecker(bool checkForUpdates) {
    _timer?.cancel();
    if (checkForUpdates) {
      _answered = null;
      _check();
    }
  }

  /// Looks at the clock every half hour rather than waiting out [_every],
  /// which a computer that sleeps would stretch to days. A check that failed
  /// is made again at the next look.
  void _check() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(minutes: 30), (_) => _fetchIfDue());
    _fetchIfDue();
  }

  Future<void> _fetchIfDue() async {
    final answered = _answered;
    if (answered != null && clock.now().difference(answered).abs() < _every) return;
    try {
      final latest = await updateChecker.fetchRecentReleases();
      // Nothing is GitHub refusing: what was known stays.
      if (latest.isEmpty || !ref.mounted) return;
      _answered = clock.now();
      state = UpdatesModel(lastRelease: latest);
    } catch (e) {
      log('Checking for updates failed: $e');
    }
  }
}

@Freezed(toJson: false, fromJson: false)
abstract class UpdatesModel with _$UpdatesModel {
  const UpdatesModel._();

  factory UpdatesModel({
    @Default([]) List<ReleaseInfo> lastRelease,
  }) = _UpdatesModel;

  ReleaseInfo? get latestRelease => lastRelease.firstWhereOrNull((value) => value.isNewerThanCurrent);
}
