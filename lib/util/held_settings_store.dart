import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

import 'package:chudder/util/settings_transfer.dart';

/// Keeps the app's settings from being written to disk on every step of a
/// slider.
///
/// On Windows and Linux everything stored is one file, written whole and on
/// the UI's own thread each time anything in it changes: about 6 ms on
/// Windows, and dragging the volume did that for every step of the mouse.
///
/// The first change is written at once, as always; what follows within
/// [hold] of a write is kept until that is over, the last value only. The
/// app reads its settings from memory, which has every change right away,
/// so only the file is behind - and [flush] brings it up to date when the
/// app leaves the screen or is closed.
class HeldSettingsStore extends SharedPreferencesStorePlatform with WidgetsBindingObserver {
  HeldSettingsStore(this._store);

  static const hold = Duration(milliseconds: 500);

  static HeldSettingsStore? _installed;

  /// Puts itself in front of the store where writing is that slow. Before
  /// anything is read from it.
  static void install() {
    if (kIsWeb || _installed != null) return;
    if (defaultTargetPlatform != TargetPlatform.windows && defaultTargetPlatform != TargetPlatform.linux) return;
    final store = _installed = HeldSettingsStore(SharedPreferencesStorePlatform.instance);
    SharedPreferencesStorePlatform.instance = store;
    WidgetsBinding.instance.addObserver(store);
  }

  /// Writes what is still held. To be waited for before the app quits.
  static Future<void> flushInstalled() async => _installed?.flush();

  /// The settings a slider can be behind. Accounts and everything else the
  /// app keeps are written as they come.
  static final Set<String> _heldKeys = {
    for (final section in const [
      SettingsSection.app,
      SettingsSection.home,
      SettingsSection.player,
      SettingsSection.subtitles,
      SettingsSection.syncPlay,
      SettingsSection.books,
      SettingsSection.photos,
    ])
      'flutter.${section.key}',
  };

  final SharedPreferencesStorePlatform _store;
  final Map<String, ({String type, Object value})> _held = {};

  /// What the file has, to leave a value that is no news alone.
  final Map<String, Object> _written = {};
  final Set<Future<bool>> _underWay = {};
  Timer? _timer;

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    if (!_heldKeys.contains(key)) return _store.setValue(valueType, key, value);
    if (_timer != null) {
      _held[key] = (type: valueType, value: value);
      return Future.value(true);
    }
    if (_written[key] == value) return Future.value(true);
    _timer = Timer(hold, _holdOver);
    return _write(valueType, key, value);
  }

  void _holdOver() {
    _timer = null;
    if (_held.isEmpty) return;
    // Still changing: the next write is as far away as this one was.
    _timer = Timer(hold, _holdOver);
    _writeHeld();
  }

  void _writeHeld() {
    final held = Map.of(_held);
    _held.clear();
    for (final MapEntry(:key, :value) in held.entries) {
      if (_written[key] != value.value) unawaited(_write(value.type, key, value.value));
    }
  }

  Future<bool> _write(String type, String key, Object value) async {
    _written[key] = value;
    final write = _store.setValue(type, key, value);
    _underWay.add(write);
    var done = false;
    try {
      return done = await write;
    } finally {
      _underWay.remove(write);
      if (!done && _written[key] == value) _written.remove(key);
    }
  }

  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    _writeHeld();
    try {
      await Future.wait(_underWay.toList());
    } catch (_) {
      // Whoever set the value hears of it.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) unawaited(flush());
  }

  void _forgetAll() {
    _held.clear();
    _written.clear();
  }

  @override
  Future<bool> remove(String key) {
    _held.remove(key);
    _written.remove(key);
    return _store.remove(key);
  }

  @override
  Future<bool> clear() {
    _forgetAll();
    return _store.clear();
  }

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) {
    _forgetAll();
    return _store.clearWithParameters(parameters);
  }

  @override
  Future<Map<String, Object>> getAll() => _read(_store.getAll);

  @override
  Future<Map<String, Object>> getAllWithParameters(GetAllParameters parameters) =>
      _read(() => _store.getAllWithParameters(parameters));

  Future<Map<String, Object>> _read(Future<Map<String, Object>> Function() read) async {
    await flush();
    final all = await read();
    for (final key in _heldKeys) {
      final value = all[key];
      if (value != null) _written[key] = value;
    }
    return all;
  }
}
