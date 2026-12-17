import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/items/channel_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/tv_playback_model.dart';

/// The live TV progress bar prefers the programme progress of the channel
/// that plays; a channel without guide data showed the last channel's.
void main() {
  final refProvider = Provider<Ref>((ref) => ref);

  TvPlaybackModel channel(String id) {
    final now = DateTime.now();
    final model = ChannelModel(
      channelId: id,
      startDate: now,
      endDate: now,
      iCurrentProgram: null,
      name: id,
      id: id,
      overview: const OverviewModel(),
      parentId: null,
      playlistId: null,
      images: ImagesData(),
      childCount: null,
      primaryRatio: null,
      userData: const UserData(),
      canDownload: false,
      canDelete: false,
    );
    return TvPlaybackModel(channel: model, item: model);
  }

  const lastChannel = (position: Duration(minutes: 20), duration: Duration(hours: 1));

  test('a channel starting to play forgets the last channel\'s programme progress', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final ref = container.read(refProvider);
    container.read(liveProgrammeProgressProvider.notifier).state = lastChannel;

    final next = channel('next');
    next.startTracking(ref);
    addTearDown(next.stopTracking);
    expect(container.read(liveProgrammeProgressProvider), isNull);
  });

  test('live TV stopping forgets the programme progress', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final ref = container.read(refProvider);
    container.read(liveProgrammeProgressProvider.notifier).state = lastChannel;

    channel('last').stopTracking(ref);
    expect(container.read(liveProgrammeProgressProvider), isNull);
  });
}
