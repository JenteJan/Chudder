// The player's options sheet offers Download for an item that can be
// downloaded: by remote it is a stop like every other row, OK on it starts
// the download, and before the app knows whether the item is downloaded
// already the row does nothing rather than start a second download.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/video_player_options_sheet.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

/// A user the server lets download.
class _Downloader extends User {
  @override
  AccountModel? build() => AccountModel(
    name: 'viewer',
    id: 'user',
    avatar: '',
    lastUsed: DateTime(2026),
    credentials: CredentialsModel.internal(),
    policy: const UserPolicy(enableContentDownloading: true, authenticationProviderId: '', passwordResetProviderId: ''),
  );
}

/// Downloads nothing; says whether the film is downloaded when [answer]
/// completes, and counts what it is asked.
class _Sync extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _Sync(this.answer) : super(SyncSettingsModel());

  final Completer<SyncedItem?> answer;
  int lookups = 0;
  final added = <String>[];

  @override
  Future<SyncedItem?> getSyncedItem(String? id) {
    lookups++;
    return answer.future;
  }

  @override
  Future<void> addSyncItem(BuildContext? context, ItemBaseModel item) async => added.add(item.id);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _film = MovieModel(
  originalTitle: 'Film',
  premiereDate: DateTime(2019),
  sortName: 'Film',
  status: '',
  name: 'Film',
  id: 'film',
  overview: const OverviewModel(),
  userData: const UserData(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: true,
  canDelete: null,
);

Future<_Sync> _open(WidgetTester tester, {required bool answered}) async {
  SharedPreferences.setMockInitialValues({});
  final answer = Completer<SyncedItem?>();
  if (answered) answer.complete(null);
  final sync = _Sync(answer);
  await openDpad(
    tester,
    (context) => showDialog(
      context: context,
      builder: (context) => Dialog(
        child: SizedBox(
          width: 452,
          child: VideoOptions(controller: ScrollController(), minimizePlayer: () {}),
        ),
      ),
    ),
    overrides: [
      videoPlayerProvider.overrideWith(IdlePlayer.new),
      userProvider.overrideWith(_Downloader.new),
      sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
      syncProvider.overrideWith((ref) => sync),
      playBackModel.overrideWith(
        (ref) => DirectPlaybackModel(
          item: _film,
          media: const Media(url: 'film'),
          mediaStreams: _film.mediaStreams,
        ),
      ),
    ],
  );
  return sync;
}

Finder get _downloadRow => find.widgetWithText(LookActionRow, 'Download');

Future<void> _pressOk(WidgetTester tester) async {
  focusNodeIn(find.descendant(of: _downloadRow, matching: find.byType(Focus)).first).requestFocus();
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Download is a stop by remote, and OK on it downloads the film', (tester) async {
    final sync = await _open(tester, answered: true);
    expect(_downloadRow, findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(VideoOptions));
    expect(sync.lookups, 1, reason: 'asked once, not on every rebuild of the sheet');

    await _pressOk(tester);
    expect(sync.added, ['film']);
  });

  testWidgets('before the app knows whether it is downloaded, the row does nothing', (tester) async {
    final sync = await _open(tester, answered: false);
    expect(_downloadRow, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(sync.added, isEmpty);
    expect(tester.widget<LookActionRow>(_downloadRow).onTap, isNull);
    sync.answer.complete(null);
  });
}
