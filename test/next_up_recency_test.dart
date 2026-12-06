// Where a show opens: the episode watched last, by when - not the highest
// number watched.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/enum_models.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';

final _today = DateTime(2026, 12, 5, 20);
final _yesterday = DateTime(2026, 12, 4, 20);

EpisodeModel _ep(int season, int episode, {DateTime? lastPlayed, bool played = false, double progress = 0}) =>
    EpisodeModel(
      seriesName: 'Show',
      season: season,
      episode: episode,
      episodeEnd: null,
      name: 'S${season}E$episode',
      id: 's${season}e$episode',
      overview: const OverviewModel(),
      parentId: 'show',
      playlistId: null,
      images: null,
      childCount: null,
      primaryRatio: null,
      userData: UserData(lastPlayed: lastPlayed, played: played, progress: progress),
      parentImages: null,
      mediaStreams: MediaStreamsModel(versionStreams: const []),
      canDownload: null,
      canDelete: null,
      location: ItemLocation.filesystem,
    );

List<EpisodeModel> _show(Map<String, EpisodeModel> watched) => [
      for (var season = 1; season <= 3; season++)
        for (var episode = 1; episode <= 10; episode++)
          watched['s${season}e$episode'] ?? _ep(season, episode),
    ];

void main() {
  test('finished S3E7 just now: S3E8, though S2E6 was left half watched yesterday', () {
    final episodes = _show({
      's2e6': _ep(2, 6, lastPlayed: _yesterday, progress: 40),
      's3e7': _ep(3, 7, lastPlayed: _today, played: true),
    });
    expect(episodes.nextUp?.id, 's3e8');
  });

  test('on shuffle: today\'s half-watched S1 episode over a later one from yesterday', () {
    final episodes = _show({
      's2e4': _ep(2, 4, lastPlayed: _yesterday, played: true),
      's1e3': _ep(1, 3, lastPlayed: _today, progress: 30),
    });
    expect(episodes.nextUp?.id, 's1e3');
  });

  test('a rewatch goes on to the next episode, seen or not', () {
    final episodes = _show({
      for (var e = 1; e <= 10; e++) 's1e$e': _ep(1, e, lastPlayed: _yesterday, played: true),
    })
      ..[1] = _ep(1, 2, lastPlayed: _today, played: true);
    expect(episodes.nextUp?.id, 's1e3');
  });

  test('after the last episode, the first one not seen', () {
    final episodes = _show({
      's1e1': _ep(1, 1, lastPlayed: _yesterday, played: true),
      's3e10': _ep(3, 10, lastPlayed: _today, played: true),
    });
    expect(episodes.nextUp?.id, 's1e2');
  });

  test('nothing watched: the first episode', () {
    expect(_show({}).nextUp?.id, 's1e1');
  });
}
