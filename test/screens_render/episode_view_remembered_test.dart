// The show page's row/list choice was the page's own and gone with it: every
// show opened as a row again, and so did the app after a restart. It is a
// setting now, kept per kind of device, and the next show opens as the last
// one was left.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/shared/media/episode_details_list.dart';
import 'package:chudder/util/settings_fields.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('episode_view_is_remembered', sizes: const [ScreenSize.phone, ScreenSize.desktop], (r) async {
    await r.open('/details?id=show-0');
    expect(r.container.read(clientSettingsProvider).episodeViewType, EpisodeDetailsViewType.row);
    expect(find.byType(EpisodeDetailsList, skipOffstage: false), findsNothing);

    final listSwitch = find.byTooltip('List', skipOffstage: false).first;
    await r.tester.ensureVisible(listSwitch);
    await r.settle();
    await r.tester.tap(listSwitch);
    await r.settle();
    expect(r.container.read(clientSettingsProvider).episodeViewType, EpisodeDetailsViewType.list);

    // Another show, opened afresh: as the last one was left.
    await r.go('/details?id=show-1');
    expect(r.container.read(clientSettingsProvider).episodeViewType, EpisodeDetailsViewType.list);
    expect(await r.scrollTo(find.byType(EpisodeDetailsList)), isTrue, reason: 'the next show opened as a row again');
  });

  test('the choice is stored, and read back after a restart', () {
    final stored = jsonDecode(
      jsonEncode(ClientSettingsModel.defaultModel().copyWith(episodeViewType: EpisodeDetailsViewType.list).toJson()),
    );
    expect(stored['episodeViewType'], 'list');
    expect(ClientSettingsModel.fromJson(stored).episodeViewType, EpisodeDetailsViewType.list);
    // Settings stored before there was a choice open as a row.
    final older = Map<String, dynamic>.from(stored)..remove('episodeViewType');
    expect(ClientSettingsModel.fromJson(older).episodeViewType, EpisodeDetailsViewType.row);
  });

  test('a television keeps its own choice, phones share theirs', () {
    expect(SettingFields.episodeView.scope, SettingScope.deviceKind);
    expect(SettingFields.all, contains(SettingFields.episodeView));
  });
}
