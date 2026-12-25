// A season without a poster of its own is named once, in the app's language.
//
// Its card showed the show's poster with the server's name for the season on
// it, "Season 1", in a pill, and the app's "Seizoen 1" under it: the same
// label twice, in two languages. No other poster that borrows its show's
// picture carries a pill; the caption names the season.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/providers/sync/download_badge_provider.dart';
import 'package:chudder/screens/shared/media/season_row.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

import 'dpad/dpad_walk.dart';

SeasonModel _season({ImagesData? images, ImagesData? parentImages}) =>
    SeasonModel(
      parentImages: parentImages,
      seasonName: 'Season 1',
      episodeCount: 10,
      seriesId: 'show',
      season: 1,
      seriesName: 'Show',
      name: 'Season 1',
      id: 'season',
      overview: const OverviewModel(),
      parentId: 'show',
      playlistId: null,
      images: images,
      childCount: 10,
      primaryRatio: null,
      userData: const UserData(),
      canDelete: null,
      canDownload: null,
    );

Future<void> _pump(WidgetTester tester, SeasonModel season) async {
  final theme = FladderTheme.theme(
    FladderTheme.defaultScheme(Brightness.dark),
    DynamicSchemeVariant.tonalSpot,
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        downloadRowsProvider.overrideWith((ref) => Stream.value(DownloadRows(const []))),
      ],
      child: AdaptiveLayout(
        data: dpadLayout(tvSize),
        child: MaterialApp(
          theme: theme,
          locale: const Locale('nl'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 200,
                height: 360,
                child: SeasonPoster(season: season),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets(
    'a season on its show\'s poster is named once, in the app\'s language',
    (tester) async {
      await _pump(
        tester,
        _season(
          images: ImagesData(),
          parentImages: ImagesData(primary: ImageData(key: 'show-poster')),
        ),
      );
      expect(find.text('Season 1'), findsNothing);
      expect(find.text('Seizoen 1'), findsOneWidget);
    },
  );

  testWidgets(
    'a season with no picture at all says its name in the app\'s language',
    (tester) async {
      await _pump(tester, _season());
      expect(find.text('Season 1'), findsNothing);
      expect(find.text('Seizoen 1'), findsWidgets);
    },
  );
}
