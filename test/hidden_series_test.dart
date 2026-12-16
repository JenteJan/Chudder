// Shows hidden from Next up: the one filter every row goes through, the list
// merged per show across devices, the export carrying it, and a show coming
// back by itself once a new episode is added.

import 'dart:convert';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/home_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/hidden_series_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/hidden_series.dart';
import 'package:chudder/util/settings_transfer.dart';

import 'dpad/dpad_fakes.dart';

EpisodeModel _episode(String show, int number) => EpisodeModel(
  seriesName: show,
  season: 1,
  episode: number,
  episodeEnd: null,
  name: '$show $number',
  id: '$show-$number',
  overview: const OverviewModel(),
  parentId: show,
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

MovieModel _film(String id) => MovieModel(
  originalTitle: id,
  premiereDate: DateTime(2020),
  sortName: id,
  status: '',
  name: id,
  id: id,
  overview: const OverviewModel(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: false,
  canDelete: false,
);

void main() {
  group('the filter', () {
    final rows = <ItemBaseModel>[_episode('a', 1), _film('film'), _episode('b', 3)];

    test('leaves out the hidden shows\' episodes, nothing else', () {
      expect(withoutHiddenSeries(rows, {'a'}).map((item) => item.id), ['film', 'b-3']);
    });

    test('hands the same list back when nothing in it is hidden', () {
      expect(identical(withoutHiddenSeries(rows, {'c'}), rows), isTrue);
      expect(identical(withoutHiddenSeries(rows, const {}), rows), isTrue);
    });

    test('the home rows: resume, next up and the combined row alike', () {
      final home = HomeModel(resumeVideo: rows, nextUp: [_episode('a', 2)], continueWatching: rows);
      final filtered = home.withoutHidden({'a'});
      expect(filtered.resumeVideo.map((item) => item.id), ['film', 'b-3']);
      expect(filtered.nextUp, isEmpty);
      expect(filtered.continueWatching.map((item) => item.id), ['film', 'b-3']);
      expect(identical(home.withoutHidden({'z'}), home), isTrue);
    });
  });

  test('merged per show, the latest choice winning', () {
    final hidden = HiddenSeries(userId: 'u', id: 'a', name: 'A', at: DateTime.utc(2026, 1, 1));
    final putBack = HiddenSeries(userId: 'u', id: 'a', name: 'A', at: DateTime.utc(2026, 2, 1), hidden: false);
    final other = HiddenSeries(userId: 'u', id: 'b', name: 'B', at: DateTime.utc(2026, 1, 5));
    final merged = HiddenSeries.merge([hidden, other], [putBack]);
    expect(merged.firstWhere((entry) => entry.id == 'a').hidden, isFalse);
    expect(merged.firstWhere((entry) => entry.id == 'b').hidden, isTrue);
    expect(HiddenSeries.merge([putBack], [hidden]).single.hidden, isFalse);
    expect(HiddenSeries.fromMap(hidden.toMap())?.key, 'u:a');
  });

  test('the list is a part of the settings export, to take or leave on import', () async {
    SharedPreferences.setMockInitialValues({
      hiddenSeriesKey: jsonEncode([
        {'userId': 'u', 'id': 'a', 'name': 'A', 'savedAt': '2026-01-01T00:00:00.000Z', 'hidden': true},
      ]),
    });
    final from = await SharedPreferences.getInstance();
    final bundle = SettingsBundle.decode(SettingsBundle.collect(from, device: 'test').encode())!;
    expect(bundle.sections.keys, contains(SettingsSection.hiddenSeries));

    SharedPreferences.setMockInitialValues({});
    final into = await SharedPreferences.getInstance();
    await bundle.writeTo(into, {SettingsSection.app});
    expect(into.getString(hiddenSeriesKey), isNull, reason: 'left out when its box is not ticked');
    await bundle.writeTo(into, {SettingsSection.hiddenSeries});
    expect(into.getString(hiddenSeriesKey), contains('"a"'));
  });

  test('hiding and putting back, for the signed-in account only', () async {
    SharedPreferences.setMockInitialValues({
      hiddenSeriesKey: jsonEncode([
        {'userId': 'someone-else', 'id': 'z', 'name': 'Z', 'savedAt': '2026-01-01T00:00:00.000Z', 'hidden': true},
      ]),
    });
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences), userProvider.overrideWith(AdminUser.new)],
    );
    addTearDown(container.dispose);
    expect(container.read(hiddenSeriesIdsProvider), isEmpty);
    container.read(hiddenSeriesProvider.notifier).hide('a', 'A');
    expect(container.read(hiddenSeriesIdsProvider), {'a'});
    expect(container.read(hiddenSeriesListProvider).single.name, 'A');
    container.read(hiddenSeriesProvider.notifier).unhide('a');
    expect(container.read(hiddenSeriesIdsProvider), isEmpty);
    // Kept as put back, so the choice travels; and stored.
    final stored = jsonDecode(preferences.getString(hiddenSeriesKey)!) as List;
    expect(stored.map((entry) => '${entry['id']}:${entry['hidden']}'), unorderedEquals(['z:true', 'a:false']));
  });

  test('a hidden show comes back by itself once an episode is added after it was hidden', () async {
    SharedPreferences.setMockInitialValues({
      hiddenSeriesKey: jsonEncode([
        {'userId': 'user', 'id': 'old', 'name': 'Old', 'savedAt': '2026-03-01T00:00:00.000Z', 'hidden': true},
        {'userId': 'user', 'id': 'new', 'name': 'New', 'savedAt': '2026-03-01T00:00:00.000Z', 'hidden': true},
      ]),
    });
    final service = _Episodes({'old': DateTime.utc(2026, 2, 1), 'new': DateTime.utc(2026, 4, 1)});
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
        userProvider.overrideWith(AdminUser.new),
        jellyApiProvider.overrideWith(() => _Api(service)),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(hiddenSeriesProvider.notifier);
    await notifier.bringBackNewEpisodes([_episode('old', 4), _episode('new', 2), _film('film')]);
    expect(container.read(hiddenSeriesIdsProvider), {'old'});
    expect(service.asked, unorderedEquals(['old', 'new']));
    // Not asked again straight away for the same rows.
    await notifier.bringBackNewEpisodes([_episode('old', 4)]);
    expect(service.asked, hasLength(2));
  });
}

/// The server, as far as a show's newest episode goes.
class _Episodes implements JellyService {
  _Episodes(this.newest);

  final Map<String, DateTime> newest;
  final List<String> asked = [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #itemsGet) return super.noSuchMethod(invocation);
    final show = invocation.namedArguments[#parentId] as String;
    asked.add(show);
    return Future.value(
      Response(
        http.Response('', 200),
        ServerQueryResult(
          items: const [],
          sources: [BaseItemDto(id: '$show-latest', dateCreated: newest[show])],
        ),
      ),
    );
  }
}

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;
  @override
  JellyService build() => service;
}
