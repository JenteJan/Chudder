// The player's error, in place of its controls once a film will not open:
// a remote starts on "Retry", reaches "Close", and either does what it says.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_riverpod/misc.dart';

import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/local_playback_model.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_error_view.dart';
import 'package:chudder/util/local_file_access.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

class _RetryPlayer extends VideoPlayerNotifier {
  _RetryPlayer(super.ref);

  static int retries = 0;
  static bool retryOffered = true;

  @override
  bool get canRetryAfterError => retryOffered;

  @override
  Future<bool> retryAfterError() async {
    retries++;
    return true;
  }
}

final _film = EpisodeModel(
  seriesName: 'Show',
  season: 1,
  episode: 1,
  episodeEnd: null,
  name: 'Episode 1',
  id: 'show-1-1',
  overview: const OverviewModel(),
  parentId: 'show',
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: null,
  canDelete: null,
);

/// A local file that would not play, read as [failure] when the error shows.
List<Override> _localFile(LocalReadFailure? failure) => [
      localFileAccessProvider.overrideWithValue(LocalFileAccess(supported: false, fileProbeSync: (_) => failure)),
      playBackModel.overrideWith(
        (ref) => LocalPlaybackModel(
          entry: LocalMediaEntry(path: '/films/Sintel.2010.mkv', addedAt: DateTime(2026)),
          item: _film,
          media: const Media(url: '/films/Sintel.2010.mkv'),
          syncedItem: SyncedItem(id: 'local-1', userId: 'user'),
        ),
      ),
    ];

/// The error over a page of its own, pushed the way the player is.
Future<void> _pumpError(WidgetTester tester, {List<Override>? model}) async {
  await pumpDpad(
    tester,
    overrides: [
      userProvider.overrideWith(AdminUser.new),
      videoPlayerProvider.overrideWith(_RetryPlayer.new),
      ...?model,
      if (model == null)
        playBackModel.overrideWith(
          (ref) => DirectPlaybackModel(
            item: _film,
            media: const Media(url: 'film'),
          ),
        ),
      mediaPlaybackProvider.overrideWith(
        (ref) => MediaPlaybackModel(state: VideoPlayerState.fullScreen, errorPlaying: true),
      ),
    ],
    child: Builder(
      builder: (context) => Center(
        child: TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const Material(color: Colors.black, child: PlayerErrorView()),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() {
    _RetryPlayer.retries = 0;
    _RetryPlayer.retryOffered = true;
  });

  testWidgets('a remote starts on Retry, reaches Close, and OK on Retry tries again', (tester) async {
    await _pumpError(tester);
    expect(find.text('Error playing file'), findsOneWidget);
    expect(find.text('The player could not open this video.'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byKey(PlayerErrorView.retryKey));
    walk.expectAllReachable(within: find.byType(PlayerErrorView), except: {'(no label)'});
    await expectPress(
      tester,
      from: find.byKey(PlayerErrorView.retryKey),
      key: LogicalKeyboardKey.arrowRight,
      to: find.byKey(PlayerErrorView.closeKey),
    );

    focusNodeIn(find.byKey(PlayerErrorView.retryKey)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 300));
    expect(_RetryPlayer.retries, 1);
  });

  group('a local file says why it did not play', () {
    for (final (failure, text) in [
      (LocalReadFailure.missing, 'The file is no longer where it was.'),
      (LocalReadFailure.noAccess, 'Chudder is not allowed to read this file.'),
      (null, 'The file is there, but it could not be played.'),
      (LocalReadFailure.failed, 'The file is there, but it could not be played.'),
    ]) {
      testWidgets(failure?.name ?? 'reads fine (damaged or unsupported)', (tester) async {
        await _pumpError(tester, model: _localFile(failure));
        expect(find.text('Error playing file'), findsOneWidget);
        expect(find.textContaining(text), findsOneWidget);
        // A damaged file is not said to be moved, deleted or blocked.
        if (failure == null || failure == LocalReadFailure.failed) {
          expect(find.textContaining('moved'), findsNothing);
          expect(find.textContaining('allowed'), findsNothing);
        }
      });
    }
  });

  testWidgets('where another try cannot help, a remote starts on Close; Back leaves the player', (tester) async {
    _RetryPlayer.retryOffered = false;
    await _pumpError(tester);
    expect(find.byKey(PlayerErrorView.retryKey), findsNothing);
    expect(FocusManager.instance.primaryFocus, focusNodeIn(find.byKey(PlayerErrorView.closeKey)));

    await tester.binding.handlePopRoute();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(PlayerErrorView), findsNothing, reason: 'Back did not leave the player');
    expect(_RetryPlayer.retries, 0);
  });
}
