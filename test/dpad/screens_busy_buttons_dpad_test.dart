// Buttons on the app's screens that wait on something: a second press while
// they wait does nothing, and the remote's selection stays on the button
// that was pressed instead of falling off it.

import 'dart:async';

import 'package:flutter/services.dart';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/fake/fake_jellyfin_open_api.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/boxset_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/collections_provider.dart';
import 'package:chudder/providers/related_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/screens/collections/add_to_collection.dart';
import 'package:chudder/screens/collections/collection_add_titles.dart';
import 'package:chudder/screens/control_panel/widgets/auth_link_dialog.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/filled_button_await.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
import '../helpers/look_capture.dart';
import 'dpad_fakes.dart';
import 'dpad_walk.dart';

ItemBaseModel _item(String id) => ItemBaseModel(
  name: 'Title $id',
  id: id,
  overview: const OverviewModel(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  canDelete: null,
  canDownload: null,
  jellyType: null,
);

MovieModel _movie(String id) => MovieModel(
  originalTitle: id,
  premiereDate: DateTime(2000),
  sortName: id,
  status: '',
  name: 'Title $id',
  id: id,
  overview: const OverviewModel(productionYear: 2000),
  parentId: null,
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

BoxSetModel _boxSet(String id) => BoxSetModel(
  name: 'Collection $id',
  id: id,
  overview: const OverviewModel(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  canDelete: null,
  canDownload: null,
);

class _Related extends RelatedNotifier {
  _Related(Ref ref) : super(ref: ref);

  @override
  Future<Response<List<ItemBaseModel>>> relatedContent(String itemId) async =>
      Response(http.Response('', 200), [for (var i = 0; i < 3; i++) _movie('similar-$i')]);
}

/// A server that holds every add to a collection until [release].
class _SlowService extends JellyService {
  _SlowService(Ref ref) : super(ref, FakeJellyfinOpenApi());

  final adds = <Completer<Response>>[];

  @override
  Future<Response> collectionsCollectionIdItemsPost({required String? collectionId, required List<String>? ids}) {
    final completer = Completer<Response>();
    adds.add(completer);
    return completer.future;
  }
}

class _SlowApi extends JellyApi {
  static _SlowService? last;

  @override
  JellyService build() => last = _SlowService(ref);
}

class _Collections extends BoxSetNotifier {
  _Collections(super.ref);

  @override
  Future<void> setItems(List<ItemBaseModel> items, {bool refresh = false}) async {
    state = state.copyWith(
      items: items,
      isLoading: false,
      collections: {
        _boxSet('in'): true,
        _boxSet('out'): false,
        _boxSet('also in'): true,
        _boxSet('a much longer name for a collection'): false,
      },
    );
  }
}

void main() {
  testWidgets('sharing a login link twice while the first is open shares it once', (tester) async {
    final shares = <MethodCall>[];
    final pending = Completer<Object?>();
    const channel = MethodChannel('dev.fluttercommunity.plus/share');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) {
      shares.add(call);
      return pending.future;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

    await openDpad(
      tester,
      (context) => openAuthLinkDialog(
        context,
        serverUrl: 'https://media.example.com',
        user: AccountModel(
          name: 'admin',
          id: 'user',
          avatar: '',
          lastUsed: DateTime(2026),
          credentials: CredentialsModel(),
        ),
      ),
    );
    final share = find.widgetWithText(LookAwaitButton, 'Share login link');
    expect(share, findsOneWidget, reason: 'sharing waits on the share sheet');
    await tester.tap(share);
    await tester.pump();
    await tester.tap(share);
    await tester.pump();
    expect(shares, hasLength(1));
    expect(find.descendant(of: share, matching: find.byType(LookSpinner)), findsOneWidget);

    pending.complete('dev.fluttercommunity.plus/share/unavailable');
    await tester.pump();
    await tester.pump();
    expect(find.descendant(of: share, matching: find.byType(LookSpinner)), findsNothing);
  });

  testWidgets('adding a title to a collection keeps the remote on its row while it waits', (tester) async {
    await loadLookCaptureFonts(tester);
    await openDpad(
      tester,
      (context) => showAddTitlesToCollection(context, collection: _item('collection'), members: [_item('member')]),
      overrides: [
        ...playerFakes,
        relatedUtilityProvider.overrideWith((ref) => _Related(ref)),
        jellyApiProvider.overrideWith(_SlowApi.new),
      ],
    );
    final row = find.ancestor(of: find.text('Title similar-0'), matching: find.byType(FocusButton)).first;
    focusNodeIn(row).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 300));
    expect(_SlowApi.last!.adds, hasLength(1));
    expect(find.descendant(of: row, matching: find.byType(LookSpinner)), findsOneWidget);
    expect(focusNodeIn(row).hasFocus, isTrue, reason: 'the row kept the selection while it waits');

    // A second press while it waits sends nothing more.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 300));
    expect(_SlowApi.last!.adds, hasLength(1));

    _SlowApi.last!.adds.single.complete(Response(http.Response('', 204), null));
    await tester.pump(const Duration(milliseconds: 300));
    expect(focusNodeIn(row).hasFocus, isTrue);
    await lookCaptureAfter(tester, 'titles');
  });

  testWidgets('the collection dialog: one right edge for every row, as tall as its rows, a full-size close', (
    tester,
  ) async {
    await loadLookCaptureFonts(tester);
    await openDpad(
      tester,
      (context) => addItemToCollection(context, [_item('a'), _item('b')]),
      overrides: [...playerFakes, collectionsProvider.overrideWith((ref) => _Collections(ref))],
    );
    final rows = find.byType(LookChoiceRow);
    expect(rows, findsNWidgets(4));
    final rights = {for (final element in rows.evaluate()) tester.getRect(find.byWidget(element.widget)).right};
    expect(rights, hasLength(1), reason: 'every row ends where the others do');
    final marks = <double>{
      for (final element in rows.evaluate())
        tester
            .getRect(find.descendant(of: find.byWidget(element.widget), matching: find.byType(FocusButton)).first)
            .right,
    };
    expect(marks, hasLength(1), reason: 'the rows themselves, without the button beside them, end in one line');

    final dialog = tester.getRect(find.byType(AddToCollection));
    final lastRow = tester.getRect(rows.last);
    final close = find.widgetWithText(LookDialogAction, 'Close');
    expect(close, findsOneWidget);
    expect(tester.getSize(close).height, LookDialogAction.height);
    expect(tester.getRect(close).top - lastRow.bottom, lessThan(120), reason: 'no dead room under the rows');
    expect(dialog.height, lessThan(tvSize.height * 0.7));

    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(AddToCollection));
  });
}
