// Specials the server knows of but the library lacks are left off a show's
// page unless asked for. A Specials season is often nothing but these, and
// they filled "All" with episodes that could not be played. Missing episodes
// of the show's own seasons still show, and so do the specials that are there.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/providers/items/series_details_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/details_screens/show_detail_screen.dart';
import 'package:chudder/screens/shared/media/episode_details_list.dart';
import 'package:chudder/screens/shared/media/episode_posters.dart';
import 'package:chudder/screens/shared/media/season_row.dart';
import 'package:chudder/util/settings_fields.dart';

import 'harness/screen_app.dart';

const _missingSpecials = ['Behind the Breakwater', 'Christmas at the Quay', 'The Lost Pilot'];

SeriesModel _show(ScreenRender r, String id) => r.container.read(seriesDetailsProvider(id))!;

List<String> _names(Iterable<EpisodeModel> episodes) => [for (final episode in episodes) episode.name];

List<String> _seasonNames(SeriesModel show) => [for (final season in show.seasons ?? const []) season.name];

/// The page's episodes as a list, every season at once - "All", as the
/// season picker sets it. Returns the seasons the picker offers; none when
/// there is only one season, and so no picker.
Future<Set<int>> _showAll(ScreenRender r) async {
  expect(await r.scrollTo(find.byType(EpisodeDetailsList)), isTrue);
  r.tester.widget<ShowEpisodeSection>(find.byType(ShowEpisodeSection)).onSeasonChanged(null);
  await r.settle();
  final picker = find.byType(SeasonSelectionBox, skipOffstage: false);
  if (picker.evaluate().isEmpty) return const {};
  return r.tester.widget<SeasonSelectionBox>(picker.first).episodes.episodesBySeason.keys.toSet();
}

void main() {
  ClientSettingsModel asList(ClientSettingsModel s) => s.copyWith(episodeViewType: EpisodeDetailsViewType.list);

  renderScreen('missing_specials_hidden', sizes: const [ScreenSize.desktop], (r) async {
    r.cat.addSpecialsShows();
    await r.open('/details?id=show-specials-missing', settings: asList);
    expect(r.container.read(clientSettingsProvider).showMissingSpecials, isFalse, reason: 'hidden by default');

    final show = _show(r, 'show-specials-missing');
    expect(_names(show.availableEpisodes!), [
      'Pilot Light',
      'Slack Tide',
      'Lost Reel',
    ], reason: 'no missing specials, the missing regular episode kept');
    expect(_seasonNames(show), ['Season 1'], reason: 'a Specials season of nothing but missing ones is gone');
    expect(find.widgetWithText(SeasonPoster, 'Specials', skipOffstage: false), findsNothing);

    expect(await _showAll(r), isEmpty, reason: 'one season left, so no picker with Specials in it');
    for (final name in _missingSpecials) {
      expect(find.textContaining(name, findRichText: true, skipOffstage: false), findsNothing, reason: name);
    }
    expect(
      find.textContaining('Lost Reel', findRichText: true, skipOffstage: false),
      findsWidgets,
      reason: 'a missing regular episode shows',
    );

    // The show with one special present: that one stays, and so does its season.
    await r.push(DetailsRoute(id: 'show-specials-some'));
    final some = _show(r, 'show-specials-some');
    expect(_names(some.availableEpisodes!), ['Making Tidewater', 'Pilot Light', 'Slack Tide', 'Lost Reel']);
    expect(_seasonNames(some), ['Specials', 'Season 1']);
    expect(_names(some.seasons!.first.episodes), ['Making Tidewater'], reason: 'the Specials season itself');
    expect(some.nextUp?.name, 'Pilot Light', reason: 'next up is not a special');
  });

  renderScreen('missing_specials_shown', sizes: const [ScreenSize.desktop], (r) async {
    r.cat.addSpecialsShows();
    await r.open('/details?id=show-specials-missing', settings: (s) => asList(s).copyWith(showMissingSpecials: true));
    final show = _show(r, 'show-specials-missing');
    expect(_names(show.availableEpisodes!), [
      'Behind the Breakwater',
      'Christmas at the Quay',
      'Pilot Light',
      'Slack Tide',
      'Lost Reel',
    ]);
    expect(_seasonNames(show), ['Specials', 'Season 1']);
    expect(show.nextUp?.name, 'Pilot Light');

    expect(await _showAll(r), {0, 1});
    expect(find.textContaining('Behind the Breakwater', findRichText: true, skipOffstage: false), findsWidgets);

    // Hidden again from Settings, with the page still open: it follows.
    r.container.read(clientSettingsProvider.notifier).setShowMissingSpecials(false);
    await r.settle();
    expect(_seasonNames(_show(r, 'show-specials-missing')), ['Season 1']);
    expect(find.textContaining('Behind the Breakwater', findRichText: true, skipOffstage: false), findsNothing);
  });

  test('the choice is stored, travels with the profile, and is off for older settings', () {
    final stored = jsonDecode(
      jsonEncode(ClientSettingsModel.defaultModel().copyWith(showMissingSpecials: true).toJson()),
    );
    expect(stored['showMissingSpecials'], isTrue);
    expect(ClientSettingsModel.fromJson(stored).showMissingSpecials, isTrue);
    final older = Map<String, dynamic>.from(stored)..remove('showMissingSpecials');
    expect(ClientSettingsModel.fromJson(older).showMissingSpecials, isFalse);

    expect(SettingFields.all, contains(SettingFields.missingSpecials));
    expect(SettingFields.missingSpecials.scope, SettingScope.shared);
  });
}
