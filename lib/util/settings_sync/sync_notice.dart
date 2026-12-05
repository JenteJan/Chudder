import 'dart:async';

import 'package:chudder/util/settings_transfer.dart';

/// Decides when "settings changed on another device" is worth saying.
///
/// Said for every sync that took something, it came in runs: someone working
/// through the settings on the phone sent a change every few seconds, and a
/// television on the same profile announced each one as it arrived. Now the
/// changes are gathered until they have been quiet for [settle] and said
/// once, together; and a part already announced is not announced again
/// within [quiet] - the person knows by then that it is being changed.
class SyncNoticeGate {
  SyncNoticeGate({
    required this.onNotice,
    this.settle = const Duration(seconds: 3),
    this.quiet = const Duration(minutes: 15),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Says it: the parts changed, and the devices that changed them.
  final void Function(Set<SettingsSection> sections, List<String> by) onNotice;

  final Duration settle;
  final Duration quiet;
  final DateTime Function() _clock;

  final Set<SettingsSection> _pending = {};
  final Set<String> _by = {};
  final Map<SettingsSection, DateTime> _told = {};
  Timer? _timer;

  /// [sections] were taken from the profile, changed by [by] (empty when
  /// the device is not known).
  void add(Set<SettingsSection> sections, String by) {
    if (sections.isEmpty) return;
    _pending.addAll(sections);
    if (by.isNotEmpty) _by.add(by);
    _timer?.cancel();
    _timer = Timer(settle, _flush);
  }

  void _flush() {
    final now = _clock();
    final fresh = {
      for (final section in _pending)
        if (_told[section] case final told when told == null || now.difference(told) >= quiet) section,
    };
    for (final section in fresh) {
      _told[section] = now;
    }
    final by = _by.toList();
    _pending.clear();
    _by.clear();
    if (fresh.isNotEmpty) onNotice(fresh, by);
  }

  void dispose() => _timer?.cancel();
}
