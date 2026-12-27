import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/home_snapshot_provider.dart' show snapshotFileName;
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/util/write_whole.dart';

/// Where this device keeps an account's labels, as text by key.
abstract class LabelsStorage {
  Future<Map<String, Object?>?> read(String owner);
  Future<void> write(String owner, Map<String, String> stored);
  Future<void> delete(String owner);

  /// What is here cannot be read: it is put away under another name, and not
  /// written over.
  Future<void> setAside(String owner);
}

/// The account's own copy, on the server.
abstract class LabelsRemote {
  /// Null when the server did not answer; empty when it has none.
  Future<Map<String, Object?>?> read();
  Future<bool> write(Map<String, String> stored);
}

final labelsStorageProvider = Provider<LabelsStorage>(
  (ref) => kIsWeb ? _PreferencesStorage(ref) : LabelsFileStorage(_supportFolder()),
);

final labelsRemoteProvider = Provider<LabelsRemote>(_JellyfinRemote.new);

/// In the app's own files, not its cache: what is labelled without a
/// connection is nowhere else until there is one.
Future<Directory?> _supportFolder() async {
  if (Platform.environment.containsKey('FLUTTER_TEST')) return null;
  try {
    return Directory(p.join((await getApplicationSupportDirectory()).path, 'labels'));
  } catch (_) {
    return null;
  }
}

class LabelsFileStorage implements LabelsStorage {
  LabelsFileStorage(this.folder);

  /// Null where nothing can be kept.
  final Future<Directory?> folder;

  /// Past this the text is read away from the screen's thread.
  static const _large = 64 * 1024;

  Future<File?> _file(String owner) async {
    final folder = await this.folder;
    return folder == null ? null : File(p.join(folder.path, '${snapshotFileName(owner)}.json'));
  }

  @override
  Future<Map<String, Object?>?> read(String owner) async {
    final file = await _file(owner);
    if (file == null || !await file.exists()) return null;
    final text = await file.readAsString();
    return text.length > _large ? compute(_decode, text) : _decode(text);
  }

  @override
  Future<void> write(String owner, Map<String, String> stored) async {
    final file = await _file(owner);
    if (file == null) return;
    await file.parent.create(recursive: true);
    final large = stored.values.fold(0, (length, text) => length + text.length) > _large;
    await file.writeWhole(large ? await compute(jsonEncode, stored) : jsonEncode(stored));
  }

  @override
  Future<void> setAside(String owner) async {
    final file = await _file(owner);
    if (file != null && await file.exists()) await file.rename('${file.path}.damaged');
  }

  @override
  Future<void> delete(String owner) async {
    final file = await _file(owner);
    if (file != null && await file.exists()) await file.delete();
  }
}

/// The browser has no files; its preferences hold a few megabytes.
class _PreferencesStorage implements LabelsStorage {
  _PreferencesStorage(this._ref);

  final Ref _ref;

  static String _key(String owner) => 'labels.$owner';

  @override
  Future<Map<String, Object?>?> read(String owner) async {
    final text = _ref.read(sharedPreferencesProvider).getString(_key(owner));
    return text == null ? null : _decode(text);
  }

  @override
  Future<void> write(String owner, Map<String, String> stored) =>
      _ref.read(sharedPreferencesProvider).setString(_key(owner), jsonEncode(stored));

  @override
  Future<void> delete(String owner) => _ref.read(sharedPreferencesProvider).remove(_key(owner));

  @override
  Future<void> setAside(String owner) async {
    final preferences = _ref.read(sharedPreferencesProvider);
    if (preferences.getString(_key(owner)) case final text?) {
      await preferences.setString('${_key(owner)}.damaged', text);
      await preferences.remove(_key(owner));
    }
  }
}

Map<String, Object?>? _decode(String text) {
  final value = jsonDecode(text);
  return value is Map<String, dynamic> ? value : throw const FormatException('no map of labels');
}

class _JellyfinRemote implements LabelsRemote {
  _JellyfinRemote(this._ref);

  final Ref _ref;

  @override
  Future<Map<String, Object?>?> read() => _ref.read(jellyApiProvider).getLabels();

  @override
  Future<bool> write(Map<String, String> stored) => _ref.read(jellyApiProvider).setLabels(stored);
}
