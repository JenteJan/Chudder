import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/items/page_freshness.dart';
import 'package:chudder/providers/library_changes_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/while_away.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/refresh_state.dart';

/// How long a first load may take before the indicator comes down to say so.
///
/// A first load used to go through [RefreshIndicatorState.show]: the spinner
/// snapped down for 150ms before the request was even sent, and then stayed on
/// screen, fading out, for a good while after the page had everything. On a
/// load that takes a tenth of a second that was a spinner flashing over a page
/// that was already there. Now the load starts at once and the indicator only
/// appears for one that is still going after this long.
const Duration kRefreshIndicatorDelay = Duration(milliseconds: 300);

/// What a page does when the server says the libraries changed; see
/// [PullToRefresh.liveUpdates].
class LiveLibraryUpdates {
  const LiveLibraryUpdates({required this.affects, this.refresh, this.applyNow});

  /// Whether the page shows anything [change] touches. Asked of every batch,
  /// so it should only look at what the page already holds.
  final bool Function(LibraryChange change) affects;

  /// The page's refresh for [change], when it can do with less than its whole
  /// refresh ([PullToRefresh.onRefresh], used otherwise) - or must do without
  /// something a refresh somebody asked for does, like dealing a new backdrop.
  final Future<void> Function(LibraryChange change)? refresh;

  /// What the page can do with [change] without asking the server - taking
  /// out what was removed - done as soon as it arrives, on screen or not.
  /// Runs before [affects], which can then leave out what it took care of.
  final void Function(LibraryChange change)? applyNow;
}

class PullToRefresh extends ConsumerStatefulWidget {
  final GlobalKey<RefreshIndicatorState>? refreshKey;
  final double? displacement;
  final bool refreshOnStart;
  final bool autoFocus;
  final bool contextRefresh;
  final Future<void> Function()? onRefresh;

  /// Refreshes the page when the server says something it shows was added,
  /// changed or removed ([libraryChangesProvider]). Quietly - no indicator -
  /// and only while the page is on screen: a page covered by another or on a
  /// tab out of sight owes the refresh and has it when it is shown again, a
  /// single one however many batches came meanwhile.
  final LiveLibraryUpdates? liveUpdates;

  /// What the page does with less than its whole refresh; see
  /// [WatchedRefresh].
  final WatchedRefresh? watched;
  final Widget Function(BuildContext context) child;
  const PullToRefresh({
    required this.child,
    this.displacement,
    this.autoFocus = true,
    this.refreshOnStart = true,
    this.contextRefresh = true,
    required this.onRefresh,
    this.refreshKey,
    this.liveUpdates,
    this.watched,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _PullToRefreshState();
}

/// A load that starts now, rather than after the indicator's snap.
extension RefreshIndicatorLoad on GlobalKey<RefreshIndicatorState> {
  /// Runs the refresh of the [PullToRefresh] this key belongs to straight
  /// away, and shows the indicator only if it is still running after
  /// [kRefreshIndicatorDelay]. Anything that asks the indicator for a refresh
  /// meanwhile joins this one instead of starting a second.
  ///
  /// For a page's first load. A refresh somebody asked for - a pull, F5, a
  /// changed filter - should still [RefreshIndicatorState.show], so they see
  /// it happen.
  ///
  /// [indicatorWanted] is asked when the indicator would show: a page that
  /// has something on screen by then - last time's content, say - is not
  /// waiting, and shows none.
  Future<void> load({bool Function()? indicatorWanted}) {
    final pullToRefresh = currentContext?.findAncestorStateOfType<_PullToRefreshState>();
    if (pullToRefresh == null) return currentState?.show() ?? Future<void>.value();
    return pullToRefresh.load(indicatorWanted: indicatorWanted);
  }
}

/// How long a page is shown again before it asks for what changed: clear of
/// the way back's first frames, and the server knows by then what was marked
/// just before.
const Duration _kBackAfter = Duration(milliseconds: 250);

class _PullToRefreshState extends ConsumerState<PullToRefresh> {
  final GlobalKey<RefreshIndicatorState> _refreshIndicatorKey = GlobalKey<RefreshIndicatorState>();
  final FocusNode focusNode = FocusNode();

  /// The load [load] started, until it is done and no indicator it brought
  /// down is still waiting to hear so.
  Future<void>? _load;
  Timer? _indicatorTimer;
  bool _indicatorOwed = false;

  /// Set a moment after [_load] finished while an indicator it brought down
  /// was still owed an answer - see [_onIndicatorRefresh].
  bool _loadStale = false;
  Timer? _staleTimer;

  /// What the server said changed that this page has yet to refresh for; see
  /// [PullToRefresh.liveUpdates].
  LibraryChange? _owedChange;

  /// Whether that refresh waits for the load under way to finish.
  bool _waitingForLoad = false;
  ValueListenable<TickerModeData>? _tickerMode;

  /// What is heard while a page opened from this one is over it.
  WhileAway? _away;
  Timer? _backTimer;

  /// Whether that page has covered this one yet.
  bool _left = false;

  /// Whether what the page holds came from the server, as far as is known:
  /// not while offline, nor cut short by going offline.
  late bool _loadedOnline;

  /// Went offline, or came back, while out of sight.
  bool _turnedUnseen = false;

  /// When what the page holds was last asked for.
  DateTime? _askedAt;

  /// Whether the page is on screen: not covered by another, not on a tab out
  /// of sight.
  bool get _shown => _tickerMode?.value.enabled ?? true;

  GlobalKey<RefreshIndicatorState> get refreshKey {
    return (widget.refreshKey ?? _refreshIndicatorKey);
  }

  @override
  void initState() {
    super.initState();
    _loadedOnline = !ref.read(offlineStateProvider);
    if (widget.refreshOnStart) {
      // A microtask, so the page this sits in has been built and laid out -
      // and is not being built - when the load writes to its providers.
      Future.microtask(() {
        if (mounted) load();
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tickerMode = TickerMode.getValuesNotifier(context);
    if (!identical(tickerMode, _tickerMode)) {
      _tickerMode?.removeListener(_onTickerMode);
      _tickerMode = tickerMode..addListener(_onTickerMode);
    }
  }

  /// Shown again, or hidden. Told while the tree is building, which is no
  /// time to write to providers; a microtask later the frame is done.
  void _onTickerMode() {
    _backTimer?.cancel();
    if (!_shown) {
      _left = _away != null;
      return;
    }
    if (_turnedUnseen) Future.microtask(_onTurnSeen);
    if (_away != null) {
      _backTimer = Timer(_kBackAfter, _onBack);
    } else if (_owedChange != null) {
      Future.microtask(_refreshOwedChange);
    }
  }

  /// Shown again with something else on it than the connection now gives: the
  /// server's while offline, or the downloads while online.
  void _onTurnSeen() {
    if (!mounted || !_shown || !_turnedUnseen) return;
    _turnedUnseen = false;
    // [_onBack] sees to it.
    if (_away != null && _left) return;
    if (ref.read(offlineStateProvider) == _loadedOnline) refreshKey.currentState?.show();
  }

  void _onOpening() {
    _backTimer?.cancel();
    _away ??= WhileAway(ProviderScope.containerOf(context, listen: false));
  }

  /// Back from a page opened from this one: refreshed, quietly, if anything
  /// changed over there that the page has not taken in by itself.
  Future<void> _onBack() async {
    final away = _away;
    if (away == null) return;
    _away = null;
    _left = false;
    final changed = _changedWhile(away);
    away.dispose();
    if (changed) {
      // The server has the place a film was left at a moment after the player
      // closed; asked before that it answers with the old one.
      final stopped = away.marked.isEmpty ? null : ref.read(playbackStoppedProvider);
      if (stopped != null) await stopped.reported.timeout(const Duration(seconds: 5), onTimeout: () {});
      if (!mounted) return;
      if (ref.read(offlineStateProvider)) {
        await load();
        return;
      }
      _owedChange = const LibraryChange.everything();
    }
    _refreshOwedChange();
  }

  bool _changedWhile(WhileAway away) {
    final askedAt = _askedAt;
    if (!_loadedOnline || askedAt == null || clock.now().difference(askedAt) > kPageKeepsFor) return true;
    if (away.otherwiseChanged || ref.read(offlineStateProvider)) return true;
    final watched = widget.watched;
    if (watched == null) return away.marked.isNotEmpty;
    // What it lists says for itself that it was watched. Anything about the
    // page's own film or show may change more than that.
    return !watched.current() || (widget.liveUpdates?.affects(LibraryChange(updated: away.marked)) ?? false);
  }

  @override
  void dispose() {
    _tickerMode?.removeListener(_onTickerMode);
    _indicatorTimer?.cancel();
    _staleTimer?.cancel();
    _backTimer?.cancel();
    _away?.dispose();
    focusNode.dispose();
    super.dispose();
  }

  void _onLibraryChange(LibraryChange? change) {
    final live = widget.liveUpdates;
    if (change == null || live == null || !mounted) return;
    live.applyNow?.call(change);
    if (!live.affects(change)) return;
    _owedChange = _owedChange?.merge(change) ?? change;
    _refreshOwedChange();
  }

  void _refreshOwedChange() {
    // Just back from a page opened from this one: [_onBack] asks for all of
    // it at once.
    if (_away != null && _left) return;
    _refreshOwed();
  }

  /// Refreshes for what is owed, if the page is on screen. After a load
  /// already under way rather than joining it: that one asked the server
  /// before the change.
  void _refreshOwed({bool afterLoad = false}) {
    if (_owedChange == null || !mounted || !_shown || _waitingForLoad) return;
    // Offline the page is made of what is downloaded, and coming back online
    // refreshes it whole anyway (see [build]).
    if (ref.read(offlineStateProvider)) {
      _owedChange = null;
      return;
    }
    final running = _load;
    if (running != null && !afterLoad) {
      _waitingForLoad = true;
      running.then<void>((_) {}, onError: (_) {}).whenComplete(() {
        _waitingForLoad = false;
        // Done, even if an indicator it brought down still holds it: this
        // one takes its place, and is what that indicator then waits on.
        _refreshOwed(afterLoad: true);
      });
      return;
    }
    final change = _owedChange!;
    _owedChange = null;
    _askedAt = clock.now();
    final future = widget.liveUpdates?.refresh?.call(change) ?? widget.onRefresh?.call() ?? Future<void>.value();
    // A pull or F5 meanwhile joins this one rather than starting another.
    _load = future;
    future.then<void>((_) {}, onError: (_) {}).whenComplete(() {
      if (identical(_load, future)) _load = null;
      _refreshOwedChange();
    });
  }

  Future<void> load({bool Function()? indicatorWanted}) {
    final existing = _load;
    if (existing != null) return existing;
    if (widget.onRefresh == null) return Future<void>.value();

    // Asked for while the tree is building - a didUpdateWidget, say - the
    // load would write to its providers mid-build, which Riverpod refuses. A
    // microtask later the frame is done.
    final duringBuild = SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks;
    final future = duringBuild
        ? Future<void>.microtask(() => mounted ? _refresh() : Future<void>.value())
        : _refresh();
    _load = future;
    _loadStale = false;
    _staleTimer?.cancel();
    _indicatorTimer?.cancel();
    _indicatorTimer = Timer(kRefreshIndicatorDelay, () {
      if (!mounted || !identical(_load, future)) return;
      if (indicatorWanted?.call() == false) return;
      final indicator = refreshKey.currentState;
      if (indicator == null) return;
      // Covered by another page or on a tab out of sight: nobody to tell, and
      // an indicator whose animation cannot run would hold on to this load.
      if (!TickerMode.getValuesNotifier(context).value.enabled) return;
      // The indicator calls back into [_onIndicatorRefresh] once it has
      // snapped down, which may be after the load has finished: [_load] stays
      // until then, so what it gets is this load and not a second one.
      _indicatorOwed = true;
      indicator.show().whenComplete(() {
        _indicatorOwed = false;
        if (identical(_load, future)) _load = null;
      });
    });
    future.whenComplete(() {
      _indicatorTimer?.cancel();
      if (!identical(_load, future)) return;
      if (_indicatorOwed) {
        _staleTimer = Timer(kRefreshIndicatorDelay, () {
          if (identical(_load, future)) _loadStale = true;
        });
      } else {
        _load = null;
      }
    });
    return future;
  }

  Future<void> _onIndicatorRefresh() {
    ref.read(connectivityStatusProvider.notifier).refreshAsked();
    final load = _load;
    if (load == null) return _refresh();
    // The indicator the load brought down has snapped into place. Right after
    // the load finished that is the same load. Much later the page was covered
    // mid-snap - its animation stood still until it was shown again - and
    // whatever asked for a refresh meanwhile, a pull, F5 or a closed player,
    // wants a new one.
    return _loadStale ? _refresh() : load;
  }

  // A manual refresh is an explicit "try again". While the app believes it is
  // offline it stops talking to the server, so without this the pull did
  // nothing and the user had to wait for the 10s recheck timer to notice the
  // connection is back.
  Future<void> _refresh() async {
    // Both reads happen before the first await. `ref` throws once this widget
    // is disposed, and a refresh that started while the user was on their way
    // somewhere else came back to a dead element - which is a real crash, not
    // a lost refresh. The connectivity provider is keepAlive, so the notifier
    // stays usable regardless of what happened to this widget.
    final connectivity = ref.read(connectivityStatusProvider.notifier);
    if (ref.read(offlineStateProvider)) {
      await connectivity.checkConnectivity();
      // Right after reconnecting, the first probe can lose the race against
      // the radio coming back up. One retry inside the same gesture beats
      // telling the user "still offline" when they can see their Wi-Fi icon.
      if (mounted && ref.read(offlineStateProvider)) {
        await Future<void>.delayed(const Duration(seconds: 2));
        await connectivity.checkConnectivity();
      }
    }
    if (!mounted) return;
    _askedAt = clock.now();
    _loadedOnline = false;
    final offline = ref.read(offlineStateProvider);
    await widget.onRefresh!();
    if (mounted && !offline) _loadedOnline = !ref.read(offlineStateProvider);
  }

  /// The pulled-down spinner in the look's light, as every other spinner
  /// is ([LookSpinner]): classic's accent disc, glass's white on a dark pane,
  /// spotlight's accent on one. It was the accent disc in every look.
  (Color, Color) _spinnerColors(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return switch (ButtonLookData.of(context).look) {
      ButtonLook.classic => (scheme.onPrimaryContainer, scheme.primaryContainer),
      ButtonLook.glass => (
        theme.progressIndicatorTheme.color ?? scheme.onSurface,
        Color.alphaBlend(scheme.onSurface.withValues(alpha: 0.08), scheme.surfaceContainerHigh),
      ),
      ButtonLook.spotlight => (scheme.primary, scheme.surfaceContainerHigh),
    };
  }

  @override
  Widget build(BuildContext context) {
    if (widget.liveUpdates != null) {
      ref.listen<LibraryChange?>(libraryChangesProvider, (_, next) => _onLibraryChange(next));
    }
    // Reload on either transition. Coming back online, nothing reloads by
    // itself - the banner clears but the content stays stale until a manual
    // pull. Going offline is the same problem pointing the other way: the
    // screen keeps showing server content that cannot be opened any more,
    // when what it should show is whatever is on disk.
    ref.listen<bool>(offlineStateProvider, (previous, next) {
      if (previous == null || previous == next) return;
      // Both turns came while the page was out of sight, and it still has what
      // the server gave it. What changed there meanwhile is asked for, without
      // a word.
      if (!next && _loadedOnline) {
        _owedChange = const LibraryChange.everything();
        Future.microtask(_refreshOwedChange);
        return;
      }
      // An indicator asked for now would stand still until the page is shown,
      // and then come down for a connection long since back.
      if (!_shown) {
        _turnedUnseen = true;
        return;
      }
      refreshKey.currentState?.show();
    });
    return RefreshState(
      refreshKey: refreshKey,
      refreshAble: widget.contextRefresh,
      watched: widget.watched,
      onOpening: _onOpening,
      child: Focus(
        focusNode: focusNode,
        autofocus: true,
        skipTraversal: true,
        descendantsAreFocusable: true,
        descendantsAreTraversable: true,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent) {
            if (event.logicalKey == LogicalKeyboardKey.f5) {
              // With the indicator down already, show() only waits with it.
              ref.read(connectivityStatusProvider.notifier).refreshAsked();
              refreshKey.currentState?.show();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          }
          return KeyEventResult.ignored;
        },
        child: widget.onRefresh != null
            ? RefreshIndicator(
                displacement: widget.displacement ?? 80 + MediaQuery.viewPaddingOf(context).top,
                key: refreshKey,
                onRefresh: _onIndicatorRefresh,
                color: _spinnerColors(context).$1,
                backgroundColor: _spinnerColors(context).$2,
                elevation: ButtonLookData.of(context).look == ButtonLook.classic ? 2 : 1,
                child: Builder(
                  builder: (context) => widget.child(context),
                ),
              )
            : widget.child(context),
      ),
    );
  }
}
