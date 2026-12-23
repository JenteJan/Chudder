import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/user_provider.dart';

/// The shape of the file. One of any other version is ignored.
const _schema = 1;

/// How many favourites are kept: more than the page's first screens show.
const _maxItems = 200;

final favouritesSnapshotProvider = Provider<FavouritesSnapshot>(FavouritesSnapshot.new);

/// The Favourites page as it was the last time the server answered, beside
/// Home's in the app's cache and kept the same way ([HomeSnapshotStore]): what
/// the server said of each thing, per account, so the page opens on it while
/// the server is asked again.
class FavouritesSnapshot {
  FavouritesSnapshot(this._ref);

  final Ref _ref;

  String? _lastWritten;

  Future<File?> _fileFor(String owner) async {
    final folder = await _ref.read(homeSnapshotProvider).resolveFolder();
    return folder == null ? null : File(p.join(folder.path, 'favourites-${snapshotFileName(owner)}.json'));
  }

  String? get _owner => homeSnapshotOwner(_ref.read(userProvider));

  /// Last time's favourites in the page's order, or null when there are none
  /// to use. Never fails.
  Future<List<ItemBaseModel>?> read() async {
    final owner = _owner;
    if (kIsWeb || owner == null) return null;
    try {
      final file = await _fileFor(owner);
      if (file == null) return null;
      final items = await compute(_readItems, (file.path, owner));
      if (items == null || _owner != owner) return null;
      return [for (final item in items) ItemBaseModel.fromBaseDto(item, _ref)];
    } catch (_) {
      return null;
    }
  }

  /// Keeps [items], asked for as [owner]: an answer that comes in after
  /// another account has signed in is not that account's.
  Future<void> write(String? owner, List<BaseItemDto> items) async {
    if (kIsWeb || owner == null || _owner != owner) return;
    final file = await _fileFor(owner);
    if (file == null) return;
    final encoded = <String>[];
    final byId = {for (final item in items.take(_maxItems)) ?item.id: item};
    await encodeSnapshotItemsBetweenFrames(
      byId.keys,
      (id) => encoded.add(HomeSnapshotStore.encodeItem(byId[id]!)),
      stillWanted: () => _owner == owner,
    );
    // Signed out or changed meanwhile: whose they are is no longer known.
    if (_owner != owner) return;
    final content = '{"schema":$_schema,"owner":${jsonEncode(owner)},"items":[${encoded.join(',')}]}';
    if (content == _lastWritten) return;
    if (await writeSnapshotFile(file, content)) _lastWritten = content;
  }

  /// Deletes [user]'s: signing out leaves nothing of the account behind.
  Future<void> forget(AccountModel? user) async {
    final owner = homeSnapshotOwner(user);
    if (owner == null || kIsWeb) return;
    _lastWritten = null;
    try {
      final file = await _fileFor(owner);
      if (file != null && await file.exists()) await file.delete();
    } catch (_) {}
  }
}

/// Reads and decodes a file, away from the screen's thread.
List<BaseItemDto>? _readItems((String path, String owner) request) {
  final file = File(request.$1);
  if (!file.existsSync() || file.lengthSync() > kHomeSnapshotMaxBytes) return null;
  final root = jsonDecode(file.readAsStringSync());
  if (root is! Map<String, dynamic> || root['schema'] != _schema || root['owner'] != request.$2) return null;
  return [
    for (final item in (root['items'] as List).whereType<Map<String, dynamic>>()) BaseItemDto.fromJson(item),
  ];
}
