import 'package:collection/collection.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;

extension MediaSourceChoice on List<dto.MediaSourceInfo>? {
  /// The version called [mediaSourceId], else the first one.
  ///
  /// Always by id, never by position: asked for one version, the server
  /// answers with that version alone, so the place it had in the item's list
  /// of versions points past the end of the answer - or at another version.
  dto.MediaSourceInfo? sourceFor(String? mediaSourceId) {
    final sources = this;
    if (sources == null || sources.isEmpty) return null;
    if (mediaSourceId == null || mediaSourceId.isEmpty) return sources.first;
    return sources.firstWhereOrNull((source) => source.id == mediaSourceId) ?? sources.first;
  }
}
