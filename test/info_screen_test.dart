import 'package:flutter/material.dart';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/information_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/providers/items/information_provider.dart';
import 'package:chudder/screens/metadata/info_screen.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';

class _Information extends InformationNotifier {
  _Information(super.ref);

  void loading() => state = state.copyWith(loading: true);

  void loaded({InformationModel? model}) => state = state.copyWith(loading: false, model: model);

  @override
  Future<Response> getItemInformation(ItemBaseModel item) async {
    loading();
    return Response(http.Response('', 200), null);
  }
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
  canDownload: null,
  canDelete: null,
);

void main() {
  testWidgets('the spinner of the file information goes once it is in, and leaves the dialog its size', (tester) async {
    late _Information information;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [informationProvider.overrideWith((ref, id) => information = _Information(ref))],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(body: Center(child: ItemInfoScreen(item: _film))),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(LookSpinner), findsOneWidget);
    final size = tester.getSize(find.byType(ItemInfoScreen));

    // An answer with nothing in it: the dialog is as it was, without the
    // spinner - and nothing asks for another frame.
    information.loaded();
    await tester.pump();
    expect(find.byType(LookSpinner), findsOneWidget, reason: 'it fades out first');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.byType(LookSpinner), findsNothing);
    expect(tester.getSize(find.byType(ItemInfoScreen)), size);
    expect(tester.binding.hasScheduledFrame, isFalse);

    // Asked for again: it is back.
    information.loading();
    await tester.pump();
    expect(find.byType(LookSpinner), findsOneWidget);
  });
}
