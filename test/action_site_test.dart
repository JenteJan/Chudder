// An action outlives the widget that started it: a save whose sheet closed, a
// play whose page went. What it still needs - the providers, a place to say
// how it went, the page to refresh - is taken when it starts.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/util/action_site.dart';
import 'package:chudder/util/refresh_state.dart';

final _counter = StateProvider<int>((ref) => 0);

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
}
