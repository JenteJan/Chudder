// The player's format tag names the version being played. It read the item's
// streams, which are those of the version the page opened on, so a film
// started in its 4K version was tagged "SDR HD".

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/screens/video_player/components/media_info_tag.dart';

VersionStreamModel _version(int index, String id, int width, int height) =>
    VersionStreamModel(
      name: id,
      index: index,
      id: id,
      defaultAudioStreamIndex: null,
      defaultSubStreamIndex: -1,
      videoStreams: [
        VideoStreamModel(
          name: '',
          codec: 'hevc',
          isDefault: true,
          isExternal: false,
          index: 0,
          videoDoViTitle: null,
          videoRangeType: VideoRangeType.sdr,
          bitRate: null,
          width: width,
          height: height,
          frameRate: 24,
        ),
      ],
      audioStreams: const [],
      subStreams: const [],
    );

void main() {
  test(
    'the tag names the version that plays, not the one the page opened on',
    () {
      final onPage = MediaStreamsModel(
        defaultAudioStreamIndex: null,
        defaultSubStreamIndex: -1,
        versionStreams: [
          _version(0, '1080p', 1920, 804),
          _version(1, '4k', 3840, 1608),
        ],
      );
      final film = MovieModel(
        originalTitle: 'Versions',
        premiereDate: DateTime(2024),
        sortName: 'Versions',
        status: '',
        name: 'Versions',
        id: 'movie',
        overview: const OverviewModel(),
        userData: const UserData(),
        parentId: null,
        playlistId: null,
        images: null,
        childCount: null,
        primaryRatio: null,
        parentImages: null,
        mediaStreams: onPage,
        canDownload: null,
        canDelete: null,
      );
      final model = DirectPlaybackModel(
        item: film,
        media: const Media(url: 'stream'),
        mediaStreams: onPage.copyWith(versionStreamIndex: 1),
      );

      expect(MediaInfoTag.textOf(model.playingStreams), contains('4K'));
      expect(model.playingStreams?.resolutionText, '3840x1608');
    },
  );
}
