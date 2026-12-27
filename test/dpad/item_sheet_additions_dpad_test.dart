// The item menu's newer entries, by remote: "Watch trailer" for a film with a
// trailer - at once when its page knew, after the server's answer when not,
// never when it has none; "Remove from Continue watching" for something
// half-watched; "Hide series from Next up" on an episode, and back.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/providers/hidden_series_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/util/trailers.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

MovieModel _film(String id, {UserData userData = const UserData()}) => MovieModel(
  originalTitle: 'Film',
  premiereDate: DateTime(2020),
  sortName: 'Film',
  status: '',
  name: 'Film $id',
  id: id,
  overview: const OverviewModel(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: userData,
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: false,
  canDelete: false,
);

/// Not an administrator; may change [collections] or not.
class _Account extends User {
  _Account({required this.collections});
  final bool collections;

  @override
  AccountModel? build() => AccountModel(
    name: 'viewer',
    id: 'user',
    avatar: '',
    lastUsed: DateTime(2026),
    credentials: CredentialsModel(),
    policy: UserPolicy(
      enableCollectionManagement: collections,
      authenticationProviderId: '',
      passwordResetProviderId: '',
    ),
  );
}

/// No downloads: the item menu asks whether the item is on the device.
class _NoSync extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoSync() : super(SyncSettingsModel());

  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A lookup that answers when the test says so.
class _SlowLookup extends TrailerLookup {
  _SlowLookup(super.ref);

  final answer = Completer<ItemTrailers?>();

  @override
  Future<ItemTrailers?> lookup(String itemId) => answer.future;
}

Future<List<Override>> _overrides({required Override lookup, User Function() user = AdminUser.new}) async {
  SharedPreferences.setMockInitialValues({});
  return [
    userProvider.overrideWith(user),
    videoPlayerProvider.overrideWith(IdlePlayer.new),
    sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
    syncProvider.overrideWith((ref) => _NoSync()),
    lookup,
  ];
}

Future<void> _openSheet(WidgetTester tester, ItemBaseModel item, List<Override> overrides) =>
    openDpad(tester, (context) => showItemActionsSheet(context, context as WidgetRef, item), overrides: overrides);

void main() {
  testWidgets('a trailer its page already knew is in the menu at once, and in reach', (tester) async {
    await _openSheet(
      tester,
      _film('known'),
      await _overrides(
        lookup: trailerLookupProvider.overrideWith(
          (ref) =>
              TrailerLookup(ref)
                ..remember(const BaseItemDto(id: 'known', type: BaseItemKind.movie, localTrailerCount: 1)),
        ),
      ),
    );
    expect(find.text('Watch trailer'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(BottomSheet));
  });

  testWidgets('a trailer still to be asked for joins the menu when the server answers', (tester) async {
    late _SlowLookup slow;
    await _openSheet(
      tester,
      _film('asked'),
      await _overrides(lookup: trailerLookupProvider.overrideWith((ref) => slow = _SlowLookup(ref))),
    );
    expect(find.text('Watch trailer'), findsNothing);
    slow.answer.complete(const ItemTrailers(hasLocal: true));
    await tester.pumpAndSettle();
    expect(find.text('Watch trailer'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(BottomSheet));
  });

  group('entries that have somewhere to go', () {
    Future<void> open(WidgetTester tester, ItemBaseModel item, {User Function() user = AdminUser.new}) async =>
        _openSheet(
          tester,
          item,
          await _overrides(lookup: trailerLookupProvider.overrideWith(TrailerLookup.new), user: user),
        );
    ItemBaseModel of(BaseItemKind type) =>
        ItemBaseModel.fromBaseDto(BaseItemDto(id: 'item', name: 'Item', type: type, parentId: 'parent'), null);

    // A film's parent page was the film again, a book's an empty book.
    for (final type in [BaseItemKind.movie, BaseItemKind.book, BaseItemKind.boxset, BaseItemKind.playlist]) {
      testWidgets('no parent to open for a ${type.name}', (tester) async {
        await open(tester, of(type));
        expect(find.text('Open parent'), findsNothing);
      });
    }

    for (final type in [BaseItemKind.season, BaseItemKind.folder]) {
      testWidgets('the parent of a ${type.name}', (tester) async {
        await open(tester, of(type));
        expect(find.text('Open parent'), findsOneWidget);
      });
    }

    testWidgets('a collection for who may change them, administrator or not', (tester) async {
      await open(tester, _film('mine'), user: () => _Account(collections: true));
      expect(find.text('Boxset'), findsOneWidget);
    });

    testWidgets('and not for anyone else', (tester) async {
      await open(tester, _film('mine'), user: () => _Account(collections: false));
      expect(find.text('Boxset'), findsNothing);
    });
  });

  test('a file is handed to another app anywhere but on Linux, which has no way to', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      expect(DeviceCan.shareFiles, platform != TargetPlatform.linux, reason: platform.name);
    }
  });

  testWidgets('a film without a trailer has no entry', (tester) async {
    await _openSheet(
      tester,
      _film('none'),
      await _overrides(
        lookup: trailerLookupProvider.overrideWith(
          (ref) =>
              TrailerLookup(ref)..remember(const BaseItemDto(id: 'none', type: BaseItemKind.movie, remoteTrailers: [])),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Watch trailer'), findsNothing);
  });

  testWidgets('a half-watched episode: remove from Continue watching, and hide its show and put it back', (
    tester,
  ) async {
    final episode = EpisodeModel(
      seriesName: 'Show',
      season: 1,
      episode: 2,
      episodeEnd: null,
      name: 'Two',
      id: 'show-1-2',
      overview: const OverviewModel(),
      parentId: 'show',
      playlistId: null,
      images: null,
      childCount: null,
      primaryRatio: null,
      userData: const UserData(progress: 40, playbackPositionTicks: 100),
      parentImages: null,
      mediaStreams: MediaStreamsModel(versionStreams: const []),
      canDownload: null,
      canDelete: null,
    );
    late WidgetRef pageRef;
    await openDpad(tester, (context) {
      pageRef = context as WidgetRef;
      showItemActionsSheet(context, pageRef, episode);
    }, overrides: await _overrides(lookup: trailerLookupProvider.overrideWith(TrailerLookup.new)));
    expect(find.text('Remove from Continue watching'), findsOneWidget);
    expect(find.text('Hide series from Next up'), findsOneWidget);
    expect(find.text('Watch trailer'), findsNothing, reason: 'an episode has no trailer entry');
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(BottomSheet));

    Focus.of(tester.element(find.text('Hide series from Next up'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(pageRef.read(hiddenSeriesIdsProvider), {'show'});

    // Opened again, the entry puts the show back.
    showItemActionsSheet(tester.element(find.byType(Scaffold).first), pageRef, episode);
    await tester.pumpAndSettle();
    expect(find.text('Show series in Next up again'), findsOneWidget);
    Focus.of(tester.element(find.text('Show series in Next up again'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(pageRef.read(hiddenSeriesIdsProvider), isEmpty);
    // The notices' time, and the push of the change to the account.
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('something played to the end or never started offers no removal', (tester) async {
    await _openSheet(
      tester,
      _film('watched', userData: const UserData(played: true)),
      await _overrides(lookup: trailerLookupProvider.overrideWith(TrailerLookup.new)),
    );
    expect(find.text('Remove from Continue watching'), findsNothing);
    expect(find.text('Hide series from Next up'), findsNothing, reason: 'a film has no show');
  });
}
