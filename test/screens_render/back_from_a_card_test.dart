// A page after a card on it was opened and left again: it is as it was, and
// asks the server for nothing, unless something changed on the page that was
// opened - then it asks once, without its spinner. With something cast, or the
// socket down, it always asks.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/items/movies_details_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/while_away.dart';
import 'package:chudder/screens/shared/media/components/poster_image.dart';

import 'harness/screen_app.dart';

class _Cast extends CastNotifier {
  _Cast(super.ref, CastConnectionStatus status) {
    state = CastState(status: status);
  }
}

Override _cast(CastConnectionStatus status) => castProvider.overrideWith((ref) => _Cast(ref, status));

/// What was asked for the page itself, not by the one opened over it.
int _askedFor(ScreenRender r, String id) => r.cat.requests
    .where((request) => request.$1.endsWith('Get') && (request.$2[#itemId] == id || request.$2[#parentId] == id))
    .length;

int _favouritesAsked(ScreenRender r) => r.cat.requests.where((request) => request.$2[#isFavorite] == true).length;

/// Presses a poster on the page, does [there] on the page it opens, and goes
/// back. The id of what was opened.
Future<String> _openAndBack(ScreenRender r, [Future<void> Function(String id)? there]) async {
  final posters = find.byType(PosterImage);
  expect(await r.scrollTo(posters), isTrue);
  final id = r.tester.widget<PosterImage>(posters.first).poster.id;
  final card = r.tester.element(posters.first);
  final navigator = Navigator.of(card);
  r.cat.requests.clear();
  await r.tester.tap(posters.first, warnIfMissed: false);
  await r.settle(rounds: 10);
  expect(TickerMode.getValuesNotifier(card).value.enabled, isFalse, reason: 'nothing opened');
  await there?.call(id);
  navigator.pop();
  await r.tester.pump();
  for (var i = 0; i < 16; i++) {
    await r.settle(rounds: 1);
    expect(find.byType(RefreshProgressIndicator), findsNothing);
  }
  return id;
}

void _mark(ScreenRender r, String id) =>
    r.container.read(userDataUpdatesProvider.notifier).note(id, const UserData(played: true));

void main() {
  renderScreen('back_on_a_film', sizes: [ScreenSize.tv], (r) async {
    await r.open('/details?id=movie-0', socketUp: true);
    await r.settle(rounds: 16);

    await _openAndBack(r);
    expect(_askedFor(r, 'movie-0'), 0, reason: 'nothing changed');

    // The card says for itself that it was watched.
    final id = await _openAndBack(r, (id) async => _mark(r, id));
    expect(_askedFor(r, 'movie-0'), 0);
    final related = r.container.read(movieDetailsProvider('movie-0'))!.related;
    expect(related.firstWhere((film) => film.id == id).userData.played, isTrue);

    // The page's own film, reached again over there.
    await _openAndBack(r, (_) async => _mark(r, 'movie-0'));
    expect(_askedFor(r, 'movie-0'), greaterThan(0));

    // Deleted, edited or put in a collection over there.
    await _openAndBack(r, (id) async => r.container.read(ownChangesProvider).count++);
    expect(_askedFor(r, 'movie-0'), greaterThan(0));

    // And once is enough.
    await _openAndBack(r);
    expect(_askedFor(r, 'movie-0'), 0);
  });

  renderScreen('back_on_a_collection', sizes: [ScreenSize.phone], (r) async {
    await r.open('/details?id=boxset-0', socketUp: true);
    await r.settle(rounds: 16);
    await _openAndBack(r);
    expect(_askedFor(r, 'boxset-0'), 0);
    await _openAndBack(r, (id) async => _mark(r, id));
    expect(_askedFor(r, 'boxset-0'), greaterThan(0));
  });

  renderScreen('back_on_the_favourites', sizes: [ScreenSize.tv], (r) async {
    await r.open('/favourites', socketUp: true);
    await r.settle(rounds: 16);
    await _openAndBack(r);
    expect(_favouritesAsked(r), 0);
    await _openAndBack(r, (id) async => _mark(r, id));
    expect(_favouritesAsked(r), greaterThan(0));
  });

  renderScreen('back_on_a_film_socket_down', sizes: [ScreenSize.tv], (r) async {
    await r.open('/details?id=movie-0');
    await r.settle(rounds: 16);
    await _openAndBack(r);
    expect(_askedFor(r, 'movie-0'), greaterThan(0));
  });

  renderScreen('back_on_a_film_while_casting', sizes: [ScreenSize.phone], (r) async {
    await r.open('/details?id=movie-0', socketUp: true, overrides: [_cast(CastConnectionStatus.connected)]);
    r.container.read(castProvider);
    await r.settle(rounds: 16);
    await _openAndBack(r);
    expect(_askedFor(r, 'movie-0'), greaterThan(0));
  });

  test('what this app has the server change', () {
    int sent(String method, String path) =>
        (OwnChanges()..sent(method, Uri.parse('https://example.org/jellyfin$path'))).count;
    expect(sent('DELETE', '/Items/1'), 1);
    expect(sent('POST', '/Items/1'), 1);
    expect(sent('POST', '/Items/RemoteSearch/Apply/1'), 1);
    expect(sent('POST', '/Collections/1/Items'), 1);
    expect(sent('DELETE', '/Playlists/1/Items'), 1);
    expect(sent('GET', '/Items/1'), 0);
    expect(sent('POST', '/Items/1/PlaybackInfo'), 0);
    expect(sent('POST', '/Items/RemoteSearch/Movie'), 0);
    expect(sent('DELETE', '/Videos/ActiveEncodings'), 0);
    expect(sent('POST', '/Sessions/Playing/Progress'), 0);
    expect(sent('POST', '/UserPlayedItems/1'), 0);
  });
}
