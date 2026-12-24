// An action outlives the widget that started it: a save whose sheet closed, a
// play whose page went. What it still needs - the providers, a place to say
// how it went, the page to refresh - is taken when it starts.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/util/action_site.dart';
import 'package:chudder/util/refresh_state.dart';

final _counter = StateProvider<int>((ref) => 0);

class _Casting extends CastNotifier {
  _Casting(super.ref) {
    state = const CastState(status: CastConnectionStatus.connected);
  }
}

/// The app around a page that can be taken away, the way a route goes.
class _App extends StatefulWidget {
  const _App({required this.onPage});

  final void Function(BuildContext context) onPage;

  @override
  State<_App> createState() => _AppState();
}

class _AppState extends State<_App> {
  bool page = true;
  final refreshKey = GlobalKey<RefreshIndicatorState>();
  int refreshed = 0;

  void dropPage() => setState(() => page = false);

  @override
  Widget build(BuildContext context) => MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Builder(
      builder: (context) {
        return Scaffold(
          body: !page
              ? const SizedBox()
              : RefreshState(
                  refreshKey: refreshKey,
                  child: RefreshIndicator(
                    key: refreshKey,
                    onRefresh: () async => refreshed++,
                    child: ListView(
                      children: [
                        Builder(
                          builder: (context) {
                            widget.onPage(context);
                            return const Text('page');
                          },
                        ),
                      ],
                    ),
                  ),
                ),
        );
      },
    ),
  );
}

void main() {
  testWidgets('what an action needs outlasts the page it started on', (tester) async {
    late BuildContext page;
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: _App(onPage: (context) => page = context),
      ),
    );
    final app = tester.state<_AppState>(find.byType(_App));

    final site = ActionSite.of(page);
    expect(site.mounted, isTrue);
    expect(site.context, same(page));

    // The page goes while the action waits.
    app.dropPage();
    await tester.pump();
    expect(page.mounted, isFalse);

    // Still answered: the providers, the strings, a navigator to show on.
    expect(site.mounted, isFalse);
    expect(site.context.mounted, isTrue, reason: 'no context to say anything from');
    site.read(_counter.notifier).state++;
    expect(container.read(_counter), 1);
    // (The snack itself is shown in screens_render/play_opens_player_test,
    // with the app's theme around it.)
    expect(site.l10n.saved, isNotEmpty);

    // The page it would refresh is gone: nothing to do, and nothing thrown.
    final refresh = site.refreshOrigin();
    await tester.pump(const Duration(milliseconds: 300));
    await refresh;
    expect(app.refreshed, 0);
  });

  testWidgets('the page it started on is refreshed while it is there', (tester) async {
    late BuildContext page;
    await tester.pumpWidget(ProviderScope(child: _App(onPage: (context) => page = context)));
    final app = tester.state<_AppState>(find.byType(_App));

    final site = ActionSite.of(page);
    unawaited(site.refreshOrigin());
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(app.refreshed, 1);
  });

  PlaybackStopped stopped(Future<void> reported) =>
      PlaybackStopped(ItemBaseModel.fromBaseDto(const BaseItemDto(id: 'a', type: BaseItemKind.movie), null), reported);

  testWidgets('left after playing here, the page is refreshed once the server has the stop', (tester) async {
    late BuildContext page;
    await tester.pumpWidget(ProviderScope(child: _App(onPage: (context) => page = context)));
    final app = tester.state<_AppState>(find.byType(_App));
    final site = ActionSite.of(page);
    final reported = Completer<void>();
    site.read(playbackStoppedProvider.notifier).state = stopped(reported.future);

    unawaited(site.playerLeft());
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(app.refreshed, 0, reason: 'the server would answer with the film as it was');
    reported.complete();
    await tester.pumpAndSettle();
    expect(app.refreshed, 1);

    // What stopped before an action started says nothing about it.
    final next = ActionSite.of(page);
    unawaited(next.playerLeft());
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(app.refreshed, 2);
  });

  testWidgets('left while casting, the page is refreshed as it always was, waiting for nothing', (tester) async {
    late BuildContext page;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [castProvider.overrideWith(_Casting.new)],
        child: _App(onPage: (context) => page = context),
      ),
    );
    final app = tester.state<_AppState>(find.byType(_App));
    final site = ActionSite.of(page);
    site.read(castProvider);
    site.read(playbackStoppedProvider.notifier).state = stopped(Completer<void>().future);
    unawaited(site.playerLeft());
    await tester.pump(const Duration(milliseconds: 249));
    expect(app.refreshed, 0);
    await tester.pump(const Duration(milliseconds: 2));
    await tester.pumpAndSettle();
    expect(app.refreshed, 1);
  });
}
