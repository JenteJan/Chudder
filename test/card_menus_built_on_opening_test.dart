// The menu of an episode or a track is made when it is opened. Made with the
// row, every card of it asked the database whether it is downloaded.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide ConnectionState;

import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/sync/download_badge_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/media/episode_posters.dart';
import 'package:chudder/screens/shared/media/track_list.dart';
import 'package:chudder/widgets/shared/look_menu_button.dart';

import 'dpad/dpad_fakes.dart';
import 'dpad/dpad_walk.dart';
import 'providers/details_other/fake_jelly_service.dart';

class _Sync extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _Sync(this.asked) : super(SyncSettingsModel());

  final List<String?> asked;

  @override
  Future<SyncedItem?> getSyncedItem(String? id) async {
    asked.add(id);
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// One who may download.
class _Me extends AdminUser {
  @override
  AccountModel? build() => super.build()?.copyWith(policy: const UserPolicy(
        authenticationProviderId: '',
        passwordResetProviderId: '',
        isAdministrator: true,
        enableContentDownloading: true,
      ));

  @override
  String? createDownloadUrl(ItemBaseModel item) => null;
}

ItemBaseModel _item(String id, BaseItemKind type, String name) =>
    ItemBaseModel.fromBaseDto(BaseItemDto(id: id, type: type, name: name, canDownload: true), null);

void main() {
  final asked = <String?>[];
  setUp(asked.clear);

  Future<void> pump(WidgetTester tester, Widget child) => pumpDpad(
        tester,
        overrides: [
          syncProvider.overrideWith((ref) => _Sync(asked)),
          userProvider.overrideWith(_Me.new),
          videoPlayerProvider.overrideWith(IdlePlayer.new),
          connectivityStatusProvider.overrideWith(FakeOnline.new),
          offlineStateProvider.overrideWithValue(false),
          downloadRowsProvider.overrideWith((ref) => Stream.value(DownloadRows(const []))),
        ],
        child: ListView(children: [child]),
      );

  testWidgets('the tracks of an album', (tester) async {
    final tracks = [
      for (var i = 0; i < 30; i++)
        _item('t$i', BaseItemKind.audio, 'Track $i') as AudioModel,
    ];
    await pump(tester, TrackList(tracks: tracks));
    expect(find.text('Track 0'), findsOneWidget);
    expect(asked, isEmpty);

    await tester.tap(find.byType(LookMenuButton).first);
    await tester.pumpAndSettle();
    expect(find.text('Add to queue'), findsOneWidget);
    expect(asked, ['t0']);
  });

  testWidgets('the episodes of a season', (tester) async {
    final episodes = [
      for (var i = 0; i < 10; i++)
        _item('e$i', BaseItemKind.episode, 'Episode $i') as EpisodeModel,
    ];
    await pump(
      tester,
      EpisodePosters(contentPadding: EdgeInsets.zero, playEpisode: (_) {}, episodes: episodes),
    );
    expect(find.byType(EpisodePoster), findsWidgets);
    expect(asked, isEmpty);

    await tester.tap(find.byType(EpisodePoster).first, buttons: kSecondaryMouseButton, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('Open show'), findsWidgets);
    expect(asked, ['e0']);
  });
}
