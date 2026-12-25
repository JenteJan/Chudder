// The question which quality to download at: there at once, however long the
// server takes to say how large the originals are, and nothing in it moves
// when the sizes come in.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter/services.dart';

import 'package:background_downloader/background_downloader.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_json_converter.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/models/syncing/database_item.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync/background_download_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/settings/widgets/transcode_settings_popup.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

class _Service extends JellyService {
  _Service(Ref ref, this.raw) : super(ref, raw);
  final JellyfinOpenApi raw;
  @override
  JellyfinOpenApi get api => raw;
}

/// A server that has three episodes of an hour, 4 GB each, and says so once
/// [answer] is there.
class _Api extends JellyApi {
  _Api(this.answer);
  final Completer<void> answer;

  @override
  JellyService build() => _Service(
        ref,
        JellyfinOpenApi.create(
          baseUrl: Uri.parse('http://server'),
          converter: const FladderJsonConverter(),
          httpClient: MockClient((request) async {
            if (!request.url.path.endsWith('/Episodes')) return http.Response('', 404);
            await answer.future;
            return http.Response(
              jsonEncode({
                'Items': [
                  for (final id in ['e1', 'e2', 'e3'])
                    {
                      'Id': id,
                      'Type': 'Episode',
                      'RunTimeTicks': const Duration(hours: 1).inMicroseconds * 10,
                      'MediaSources': [
                        {'Id': id, 'Size': 4 * 1024 * 1024 * 1024},
                      ],
                    },
                ],
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
        ),
      );
}

class _NoDownloader extends Fake implements FileDownloader {}

class _Downloads extends BackgroundDownloader {
  @override
  FileDownloader build() => _NoDownloader();
  @override
  Future<bool> hasUnfinishedTasks() async => false;
}

class _Wifi extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
}

void main() {
  for (final size in [tvSize, const Size(360, 780)]) {
    testWidgets('opens before the sizes are known, and stands still when they come at $size', (tester) async {
      final dir = Directory.systemTemp.createTempSync('download_quality');
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final answer = Completer<void>();
      late AppDatabase db;
      late SyncNotifier sync;

      await openDpad(
        tester,
        size: size,
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          userProvider.overrideWith(AdminUser.new),
          backgroundDownloaderProvider.overrideWith(_Downloads.new),
          connectivityStatusProvider.overrideWith(_Wifi.new),
          jellyApiProvider.overrideWith(() => _Api(answer)),
          syncProvider.overrideWith((ref) {
            db = AppDatabase(ref, NativeDatabase.memory());
            return sync = SyncNotifier(ref, dir, database: db);
          }),
        ],
        (context) {
          final container = ProviderScope.containerOf(context);
          container.read(clientSettingsProvider.notifier).update((value) => value.copyWith(syncPath: dir.path));
          final show = container.read(
            Provider((ref) => SeriesModel.fromBaseDto(
                  const BaseItemDto(id: 'show', name: 'Show', type: BaseItemKind.series),
                  ref,
                )),
          );
          container.read(syncProvider.notifier).addSyncItem(context, show);
        },
      );
      expect(find.byType(TranscodeSettingsPopup), findsOneWidget);
      expect(find.text('Sizes per hour of video'), findsOneWidget);

      // One of the three is on the device.
      final here = Directory(p.join(dir.path, 'e1'))..createSync();
      File(p.join(here.path, 'video.mkv')).writeAsStringSync('video');
      await tester.runAsync(() => db.insertMultipleEntries([
            SyncedItem(id: 'e1', userId: 'user', path: here.path, sortName: 'e1', videoFileName: 'video.mkv', fileSize: 5),
            SyncedItem(id: 'e2', userId: 'user', path: p.join(dir.path, 'e2'), sortName: 'e2', videoFileName: 'video.mkv'),
          ]));

      for (var i = 0; i < 2; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 200));
      }
      final focused = FocusManager.instance.primaryFocus;
      List<Rect> places() => [
            tester.getRect(find.byType(TranscodeSettingsPopup)),
            for (final tile in find.byType(LookTile).evaluate()) tester.getRect(find.byWidget(tile.widget)),
          ];
      final before = places();

      answer.complete();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('2 files, 2h 0m in total'), findsOneWidget);
      expect(find.textContaining('~8.00 GB'), findsOneWidget);
      expect(places(), before);
      expect(FocusManager.instance.primaryFocus, focused);
      final walk = await walkDpad(tester);
      walk.expectAllReachable(within: find.byType(TranscodeSettingsPopup));

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
      expect(sync.mounted, isFalse);
      await tester.runAsync(db.close);
      dir.deleteSync(recursive: true);
    });
  }
}
