import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/items/page_freshness.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/provider_reader.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/widgets/full_screen_helpers/full_screen_wrapper.dart';

/// Where an action was started from - a play, a save, a sign-in - taken
/// before its first await, so the rest of it does not hang on the widget
/// that started it still being there.
///
/// The page that pressed play can be gone by the time the film has loaded or
/// the player is left again: a details page popped, a row rebuilt, a sheet
/// closed. Its context and its `ref` went with it, and reading either threw -
/// a SEVERE in the log each time - and everything after (leaving full screen,
/// refreshing the page, the caller's own exit hook, the snack saying how it
/// went) was skipped. This keeps the app's container and the root navigator,
/// which outlive any page, and the origin's context for as long as it lasts.
///
/// ```dart
/// final site = ActionSite.of(context);
/// final ok = await save();
/// site.snack(ok ? site.l10n.saved : site.l10n.somethingWentWrong);
/// ```
class ActionSite {
  ActionSite._(this._origin, this.container, this.navigator, this._refresh, this.desktop)
    : _stoppedBefore = container.read(playbackStoppedProvider);

  /// Takes what is needed from [context]. Call it before the first await.
  factory ActionSite.of(BuildContext context) => ActionSite._(
    context,
    ProviderScope.containerOf(context, listen: false),
    Navigator.of(context, rootNavigator: true),
    context.getInheritedWidgetOfExactType<RefreshState>(),
    context.getInheritedWidgetOfExactType<AdaptiveLayout>()?.data.isDesktop ?? false,
  );

  final BuildContext _origin;

  /// The app's providers, which do not go away with the page.
  final ProviderContainer container;

  /// The root navigator, which does not either.
  final NavigatorState navigator;

  final RefreshState? _refresh;

  /// What had last stopped playing when the action started.
  final PlaybackStopped? _stoppedBefore;

  /// Whether this is a desktop layout, as it was when the action started.
  final bool desktop;

  /// Whether the widget that started this is still there.
  bool get mounted => _origin.mounted;

  /// The origin's context while it is there; the root navigator's after.
  /// Good for a snack, a dialog, a pushed route - not for anything that
  /// reads the origin's own surroundings.
  BuildContext get context => _origin.mounted ? _origin : navigator.context;

  /// The app's strings, from wherever [context] is.
  AppLocalizations get l10n => context.localized;

  /// Shows [message] over the page it was started on, or over whatever is
  /// showing once that page has gone.
  FladderSnackHandle snack(String message) => FladderSnack.show(message, context: context);

  T read<T>(ProviderListenable<T> provider) => container.read(provider);

  /// The reader for helpers that take one (see [ProviderReader]).
  ProviderReader get reader => container.read;

  /// Leaves the window's full screen, as the app does once the player is
  /// left on a desktop (not on macOS, whose full screen is its own space).
  void closeFullScreen() {
    if (!desktop || defaultTargetPlatform == TargetPlatform.macOS) return;
    unawaited(fullScreenHelper.closeFullScreen(reader));
  }

  /// Refreshes the page the action started on, if it is still there, once
  /// the server has caught up with what changed.
  Future<void> refreshOrigin() => refreshSoon(_refresh);

  /// The same after [item] was marked; see [RefreshState.refreshAfterMark].
  Future<void> refreshAfterMark(ItemBaseModel item) =>
      refreshSoon(_refresh, () => _refresh!.refreshAfterMark(item, playedChanged: false));

  /// The one path for "the player has been left": full screen off, then the
  /// page refreshed. Nothing in it needs the page that started playback
  /// still to be there.
  Future<void> playerLeft() async {
    closeFullScreen();
    await refreshSoon(_refresh, _refreshAfterPlaying);
  }

  Future<void> _refreshAfterPlaying() async {
    final page = _refresh!;
    // A cast is not this device's playing: the page refreshes whole, at once.
    if (!page.refreshAble || castUnderWay(container)) return page.refresh();
    final stopped = read(playbackStoppedProvider);
    final heard = stopped != null && !identical(stopped, _stoppedBefore);
    // The report goes out a second after the stop. Asked before it, the server
    // answers with the film as it was, and that went over the tick the page
    // had already shown.
    if (heard) await stopped.reported.timeout(const Duration(seconds: 5), onTimeout: () {});
    await page.refreshAfterPlaying(stopHeard: heard);
  }
}
