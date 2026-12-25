// The server's dashboard asks for what is going on for as long as somebody
// can see it: not minimised or under another page, seldom beside another
// window, and at once on coming back.

import 'package:flutter/widgets.dart';

import 'package:chopper/chopper.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/trick_play_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/control_panel/control_active_tasks_provider.dart';
import 'package:chudder/providers/control_panel/control_activity_provider.dart';
import 'package:chudder/providers/service_provider.dart';

class _Server implements JellyService {
  int sessionRounds = 0;
  int tasks = 0;
  int previews = 0;
  bool fails = false;

  @override
  Future<Response<List<SessionInfoDto>>> getActiveSessions({int timeoutSeconds = 960}) async {
    sessionRounds++;
    if (fails) throw http.ClientException('no route to host');
    return Response(http.Response('', 200), [
      const SessionInfoDto(deviceName: 'TV', nowPlayingItem: BaseItemDto(id: 'film', type: BaseItemKind.movie)),
    ]);
  }

  @override
  Future<Response<TrickPlayModel>?> getTrickPlay({required ItemBaseModel? item, bool? smallest, required Ref ref}) async {
    previews++;
    return Response(
      http.Response('', 200),
      TrickPlayModel(width: 1, height: 1, tileWidth: 1, tileHeight: 1, thumbnailCount: 1, interval: Duration.zero),
    );
  }

  @override
  Future<Response<List<TaskInfo>>> getActiveTasks({bool? isHidden, bool? isEnabled}) async {
    tasks++;
    return Response(http.Response('', 200), const []);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Api extends JellyApi {
  _Api(this.server);
  final _Server server;
  @override
  JellyService build() => server;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  void window(AppLifecycleState state) => binding.handleAppLifecycleStateChanged(state);

  setUp(() => window(AppLifecycleState.resumed));
  tearDown(() => window(AppLifecycleState.resumed));

  void run(void Function(FakeAsync clock, _Server server, List<ProviderSubscription<Object?>> pages) body) =>
      fakeAsync((clock) {
        final server = _Server();
        final container = ProviderContainer(overrides: [jellyApiProvider.overrideWith(() => _Api(server))]);
        final pages = [
          container.listen(controlActivityProvider, (_, _) {}),
          container.listen(controlActiveTasksProvider, (_, _) {}),
        ];
        clock.flushMicrotasks();
        expect((server.sessionRounds, server.tasks), (1, 1));
        body(clock, server, pages);
        container.dispose();
        final asked = (server.sessionRounds, server.tasks);
        clock.elapse(const Duration(minutes: 1));
        expect((server.sessionRounds, server.tasks), asked, reason: 'the page is gone');
      });

  test('on screen it is as it was, with the previews of a film fetched once', () {
    run((clock, server, _) {
      clock.elapse(const Duration(seconds: 20));
      expect((server.sessionRounds, server.tasks), (11, 5));
      expect(server.previews, 1);
    });
  });

  test('minimised it stops, and asks at once on coming back', () {
    run((clock, server, _) {
      window(AppLifecycleState.inactive);
      window(AppLifecycleState.hidden);
      clock.elapse(const Duration(hours: 1));
      expect((server.sessionRounds, server.tasks), (1, 1));
      window(AppLifecycleState.inactive);
      window(AppLifecycleState.resumed);
      clock.flushMicrotasks();
      expect((server.sessionRounds, server.tasks), (2, 2));
      clock.elapse(const Duration(seconds: 10));
      expect((server.sessionRounds, server.tasks), (7, 4));
    });
  });

  test('beside the window in use it goes on, seldom', () {
    run((clock, server, _) {
      window(AppLifecycleState.inactive);
      clock.elapse(const Duration(minutes: 5));
      expect((server.sessionRounds, server.tasks), (11, 11));
      window(AppLifecycleState.resumed);
      clock.flushMicrotasks();
      expect((server.sessionRounds, server.tasks), (12, 12));
    });
  });

  test('under another page it stops', () {
    run((clock, server, pages) {
      for (final page in pages) {
        page.pause();
      }
      clock.elapse(const Duration(hours: 1));
      expect((server.sessionRounds, server.tasks), (1, 1));
      for (final page in pages) {
        page.resume();
      }
      clock.flushMicrotasks();
      expect((server.sessionRounds, server.tasks), (2, 2));
    });
  });

  test('one round that fails is followed by the next', () {
    run((clock, server, _) {
      server.fails = true;
      clock.elapse(const Duration(seconds: 2));
      server.fails = false;
      clock.elapse(const Duration(seconds: 4));
      expect(server.sessionRounds, 4);
    });
  });
}
