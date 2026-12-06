import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:path_provider/path_provider.dart';

/// Which copy of the app this is on this computer: 0 for the first, 1 for a
/// second one opened beside it, and so on.
///
/// Two copies shared one device id, so the server took them for one device:
/// a second window could not join the first one's SyncPlay group, and each
/// got the other's messages. Every copy past the first now tells the server
/// a device id of its own (see [deviceIdForThisInstance]), the same one each
/// time it holds that place, so the server keeps one entry per window rather
/// than a new device on every start.
int instanceSlot = 0;

const _maxSlots = 8;

// Held open for as long as the app runs: that is the claim.
final List<RandomAccessFile> _held = [];

/// Claims the first free slot, before anything talks to the server. Only on
/// a computer: a phone or a television runs one copy.
Future<void> claimInstanceSlot() async {
  if (kIsWeb || !(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) return;
  try {
    final directory = await getApplicationCacheDirectory();
    for (var slot = 0; slot < _maxSlots; slot++) {
      final name = slot == 0 ? 'instance.lock' : 'instance-${slot + 1}.lock';
      final file = await File('${directory.path}/$name').open(mode: FileMode.append);
      try {
        await file.lock(FileLock.exclusive);
        _held.add(file);
        instanceSlot = slot;
        return;
      } on FileSystemException {
        await file.close();
      }
    }
  } catch (_) {
    // Without a lock the copy is taken for the first: as it always was.
  }
}

/// The device id this copy gives the server: the stored one for the first
/// copy, with the slot after it for any other.
String deviceIdForThisInstance(String deviceId) =>
    instanceSlot == 0 || deviceId.isEmpty ? deviceId : '$deviceId-${instanceSlot + 1}';
