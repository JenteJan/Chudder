import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;

/// The id of the item something belongs to: its show, album or artist.
///
/// Jellyfin's ParentId is the folder an item sits in, which need not be that
/// item - an album's parent is usually a folder on disk, not its artist - and
/// Jellyfin 12 leaves it out unless asked for. So the specific id the server
/// gives (SeriesId, AlbumId, AlbumArtists) comes first, and the parent only
/// stands in when that is missing. An empty id counts as missing.
String? specificParentId(String? specific, String? parentId) {
  if (specific != null && specific.isNotEmpty) return specific;
  if (parentId != null && parentId.isNotEmpty) return parentId;
  return null;
}

extension SpecificParentIds on dto.BaseItemDto {
  /// The ids of the artists an album or track is filed under: its album
  /// artists, or its artists when it names no album artist.
  List<String> get albumArtistIdList {
    List<String> ids(List<dto.NameGuidPair>? pairs) =>
        pairs?.map((pair) => pair.id).nonNulls.where((id) => id.isNotEmpty).toList() ?? const [];
    final albumArtistIds = ids(albumArtists);
    return albumArtistIds.isNotEmpty ? albumArtistIds : ids(artistItems);
  }

  /// The artist an album belongs to, with its parent folder only as the last
  /// resort.
  String? get albumArtistId => specificParentId(albumArtistIdList.firstOrNull, parentId);

  /// The album a track belongs to, with its parent folder only as the last
  /// resort.
  String? get trackAlbumId => specificParentId(albumId, parentId);
}
