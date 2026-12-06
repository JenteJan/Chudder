// The album and artist a piece of music belongs to. Jellyfin's ParentId is
// the folder an item sits in: an album's parent is a folder on disk, not its
// artist, so "show artist" from an album opened that folder instead.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:chudder/models/items/album_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/specific_parent.dart';

void main() {
  group('album', () {
    test('leads to its album artist, not the folder it sits in', () {
      final album = AlbumModel.fromBaseDto(
        const dto.BaseItemDto(
          id: 'album',
          name: 'Album',
          type: dto.BaseItemKind.musicalbum,
          parentId: 'folder',
          albumArtist: 'Artist',
          albumArtists: [dto.NameGuidPair(name: 'Artist', id: 'artist')],
          artists: ['Artist'],
        ),
        null,
      );
      expect(album.artistId, 'artist');
      expect(album.parentBaseModel.id, 'artist');
      expect(album.parentBaseModel.name, 'Artist');
    });

    test('falls back to its artists when it names no album artist', () {
      final album = AlbumModel.fromBaseDto(
        const dto.BaseItemDto(
          id: 'album',
          name: 'Album',
          parentId: 'folder',
          artistItems: [dto.NameGuidPair(name: 'Artist', id: 'artist')],
        ),
        null,
      );
      expect(album.parentBaseModel.id, 'artist');
    });

    test('uses the parent only when it names no artist at all', () {
      final album = AlbumModel.fromBaseDto(const dto.BaseItemDto(id: 'album', name: 'Album', parentId: 'folder'), null);
      expect(album.parentBaseModel.id, 'folder');
    });
  });

  group('track', () {
    const track = dto.BaseItemDto(
      id: 'track',
      name: 'Track',
      type: dto.BaseItemKind.audio,
      parentId: 'disc-folder',
      albumId: 'album',
      album: 'Album',
      artistItems: [dto.NameGuidPair(name: 'Guest', id: 'guest')],
    );

    test('leads to its album, not the folder it sits in', () {
      final audio = AudioModel.fromBaseDto(track, null);
      expect(audio.albumId, 'album');
      expect(audio.parentBaseModel.id, 'album');
    });

    test('opens its album artist, or its own artist when there is none', () {
      final withAlbumArtist = AudioModel.fromBaseDto(
        track.copyWith(
          albumArtists: const [dto.NameGuidPair(name: 'Artist', id: 'artist')],
        ),
        null,
      );
      expect(withAlbumArtist.artistModel?.id, 'artist');
      expect(AudioModel.fromBaseDto(track, null).artistModel?.id, 'guest');
    });
  });

  test('a specific id wins over the parent, and an empty one counts as missing', () {
    expect(specificParentId('album', 'folder'), 'album');
    expect(specificParentId('', 'folder'), 'folder');
    expect(specificParentId(null, ''), isNull);
    expect(const dto.BaseItemDto(parentId: 'folder').albumArtistId, 'folder');
  });
}
