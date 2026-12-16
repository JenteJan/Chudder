import 'dart:async';
import 'dart:developer';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'package:chudder/bootstrap/app_bootstrap.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/perf_bench/perf_bench_io.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/auth_provider.dart';
import 'package:chudder/providers/router_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/routes/opened_from_player.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/providers/settings_sync_provider.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/screens/login/lock_screen.dart';
import 'package:chudder/util/custom_cache_manager.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/widgets/shared/anchored_popover.dart';
import 'package:chudder/widgets/shared/card_preview.dart';

part 'soak_steps.dart';

/// What a step did once it was set off.
class Performed {
  Performed({this.error, this.condition, this.measureFromUs, this.readyUs, this.detectedUs, this.extra = const {}});

  final String? error;

  /// Extra readiness condition for the detector: a reason to keep waiting, or
  /// null once it holds.
  final String? Function()? condition;

  /// When the step's timer starts, if not when it was performed (typing is
  /// timed from the submit, not the first key).
  final int? measureFromUs;

  /// Set by steps with a readiness signal of their own (the player): the
  /// moment it became ready, and the moment that was seen.
  final int? readyUs;
  final int? detectedUs;

  /// More numbers for the output; ints are monotonic microseconds and are
  /// reported as milliseconds from the step's start.
  final Map<String, Object?> extra;
}

class PreparedStep {
  PreparedStep(this.perform, {this.error});
  PreparedStep.failed(String this.error) : perform = _noop;

  final Future<Performed> Function() perform;
  final String? error;

  static Future<Performed> _noop() async => Performed();
}

/// The actions a scenario is made of. Each one goes through the same code the
/// app runs when a person does it - the router, a card's `navigateTo`, the
/// search field's own input handling, a pointer tap on the widget - with no
/// input injected into Windows.
///
/// To add an action: a case in [prepare] that does any untimed setup and
/// returns the timed part as a closure.
class BenchStepRunner {
  BenchStepRunner({required this.bench, required this.ref, required this.context});

  final PerfBench bench;
  final WidgetRef ref;
  final BuildContext context;

  StackRouter? get root => ref.read(routerProvider);

  String? get topRouteName => root?.topRoute.name;

  /// The router a person's tap would push onto: the stack of the tab on
  /// screen, or whatever is on top of it.
  StackRouter? get _topStack {
    final top = root?.topMostRouter();
    if (top is StackRouter) return top;
    return root;
  }

  BuildContext? get _topContext => _topStack?.navigatorKey.currentContext;

  String? Function()? _expectRoute(Map<String, dynamic> step) {
    final expected = step['expect_route'] as String?;
    if (expected == null) return null;
    return () {
      final current = topRouteName;
      return current == expected ? null : 'route $current (want $expected)';
    };
  }

  Future<PreparedStep> prepare(Map<String, dynamic> step) async {
    final action = step['action'] as String;
    switch (action) {
      case 'launch':
      case 'wait_ready':
        return PreparedStep(() async => Performed(condition: _expectRoute(step)));

      case 'sleep':
        return PreparedStep(() async {
          await Future<void>.delayed(Duration(milliseconds: (step['ms'] as num).toInt()));
          return Performed();
        });

      case 'login':
        return PreparedStep(() => _login(step));

      case 'open_item':
      case 'open_item_from_player':
        // The item as a card holds it, fetched before the clock starts; the
        // timed part is the tap: `navigateTo`, prefetch included.
        // `open_item_from_player` is the player's "show details" / bar title
        // instead: `openFromPlayer`, which replaces the last page opened from
        // a player rather than stacking on it.
        final fromPlayer = action == 'open_item_from_player';
        final id = step['id'] as String;
        final response = await ref.read(jellyApiProvider).usersUserIdItemsItemIdGet(itemId: id);
        final item = response.body;
        if (item == null) return PreparedStep.failed('item $id not found (${response.statusCode})');
        return PreparedStep(() async {
          final context = _topContext;
          if (context == null) return Performed(error: 'no navigator');
          unawaited(fromPlayer ? item.openFromPlayer(context) : item.navigateTo(context));
          return Performed(condition: _expectRoute(step));
        });

      case 'push':
        final route = _route(step);
        if (route == null) return PreparedStep.failed('unknown route ${step['route']}');
        return PreparedStep(() async {
          final stack = _topStack;
          if (stack == null) return Performed(error: 'no router');
          unawaited(stack.push(route));
          return Performed(condition: _expectRoute(step));
        });

      case 'tab':
        final tab = HomeTabs.values.byName(step['tab'] as String);
        return PreparedStep(() async {
          final router = root;
          if (router == null) return Performed(error: 'no router');
          showHomeTab(router, tab);
          return Performed(condition: _expectRoute(step));
        });

      case 'back':
        return PreparedStep(() async {
          unawaited(root?.maybePopTop());
          return Performed(condition: _expectRoute(step));
        });

      case 'type':
        return PreparedStep(() => _type(step));

      case 'scroll':
        return PreparedStep(() async {
          final scrollable = _largestScrollable(scrolls: true);
          if (scrollable == null) return Performed(error: 'no scrollable');
          final position = scrollable.position;
          final to = step['to'];
          final target = to == 'end' || to == null ? position.maxScrollExtent : (to as num).toDouble();
          position.jumpTo(target.clamp(position.minScrollExtent, position.maxScrollExtent));
          return Performed(
            condition: _expectRoute(step),
            extra: {'scroll_extent_before': position.maxScrollExtent},
          );
        });

      case 'scroll_stream':
        return PreparedStep(() => _scrollStream(step));

      case 'tap':
        final type = step['widget'] as String?;
        final key = step['key'] as String?;
        final within = step['within'] as String?;
        final index = (step['index'] as num?)?.toInt() ?? 0;
        final what = [?type, if (key != null) 'key $key', if (within != null) 'in $within'].join(' ');
        if (step['ensure_visible'] == true) {
          // Untimed: scroll the target into view and let the page settle, so
          // the timed part is only the tap and what it sets off.
          final element = _findWidgetElement(type, key: key, within: within, index: index);
          if (element == null) return PreparedStep.failed('no $what to scroll to');
          await Scrollable.ensureVisible(element, alignment: 0.5);
          await bench.detector(timeout: const Duration(seconds: 20)).waitUntilReady(Timeline.now);
        }
        return PreparedStep(() async {
          final box = _findWidgetBox(type, key: key, within: within, index: index);
          if (box == null) return Performed(error: 'no visible $what');
          final at = (step['at'] as List?)?.cast<num>();
          final point = at == null ? null : Offset(at[0].toDouble(), at[1].toDouble());
          if (step['ready'] == 'player') return _tapAndWaitForPlayer(box, step, at: point);
          final covered = benchTap(box, at: point);
          if (covered != null) return Performed(error: covered);
          return Performed(condition: _expectRoute(step));
        });

      case 'set_up_profile':
        // Full volume unless the step says otherwise: a profile set up silent
        // played every film at 0, and an audio check in it heard nothing.
        final volume = ((step['volume'] as num?) ?? 100).toDouble();
        return PreparedStep(() async {
          // Constant: no update checks against GitHub from dozens of runs.
          ref.read(clientSettingsProvider.notifier).update((value) => value.copyWith(checkForUpdates: false));
          ref.read(videoPlayerSettingsProvider.notifier).setVolume(volume);
          if (step['sync'] == false) {
            // A scratch profile on a shared account: nothing it does may go
            // into the account's settings profiles or remembered languages.
            final sync = ref.read(settingsSyncProvider.notifier);
            sync.stop();
            sync.answerSetup();
            await sync.setShareMemories(false);
          }
          return Performed(condition: _expectRoute(step));
        });

      case 'low_memory_mode':
        // The setting as the settings page changes it, to measure what each
        // mode holds and that switching back and forth leaves nothing behind.
        final mode = LowMemoryMode.values.byName(step['mode'] as String);
        return PreparedStep(() async {
          ref.read(clientSettingsProvider.notifier).setLowMemoryMode(mode);
          return Performed(condition: _expectRoute(step));
        });

      case 'stop_playback':
        // What the player's close button does: stop, then pop the route.
        return PreparedStep(() async {
          ref.read(isVideoPlayerRouteOpenProvider.notifier).state = false;
          unawaited(ref.read(videoPlayerProvider).stop());
          unawaited(root?.maybePopTop());
          return Performed(condition: _expectRoute(step));
        });

      case 'minimize_player':
        // What the player's minimize button does: the film plays on in the
        // floating window (or the bar), and the player's route goes.
        return PreparedStep(() async {
          ref.read(isVideoPlayerRouteOpenProvider.notifier).state = false;
          ref.read(mediaPlaybackProvider.notifier).update(
                (state) => state.copyWith(state: VideoPlayerState.minimized),
              );
          unawaited(root?.navigatorKey.currentState?.maybePop());
          return Performed(condition: _expectRoute(step));
        });

      case 'card_preview':
        // What a card does while it stays selected: the preview plays after
        // the dwell, on the preview player.
        final id = step['id'] as String;
        final response = await ref.read(jellyApiProvider).usersUserIdItemsItemIdGet(itemId: id);
        final item = response.body;
        if (item == null) return PreparedStep.failed('item $id not found (${response.statusCode})');
        return PreparedStep(() async {
          ref.read(cardPreviewProvider).select(_previewOwner, item);
          return Performed();
        });

      case 'card_preview_stop':
        return PreparedStep(() async {
          ref.read(cardPreviewProvider).deselect(_previewOwner);
          return Performed();
        });

      case 'mem_mark':
        // A reading for memory work: the process's resident memory and the
        // image cache. Wall-clock time too, to line it up with what is read
        // from outside the process (GPU memory).
        return PreparedStep(() async {
          final cache = PaintingBinding.instance.imageCache;
          return Performed(extra: {
            'unix_ms': DateTime.now().millisecondsSinceEpoch.toDouble(),
            'rss_mb': ProcessInfo.currentRss / (1 << 20),
            'image_cache_mb': cache.currentSizeBytes / (1 << 20),
            'image_cache_count': cache.currentSize.toDouble(),
            'live_images': cache.liveImageCount.toDouble(),
          });
        });
    }
    return await prepareSoak(step) ?? PreparedStep.failed('unknown action $action');
  }

  static final Object _previewOwner = Object();

  PageRouteInfo? _route(Map<String, dynamic> step) {
    final args = (step['args'] as Map?)?.cast<String, dynamic>() ?? const {};
    return switch (step['route']) {
      'DetailsRoute' => DetailsRoute(id: args['id'] as String),
      'LibrarySearchRoute' => LibrarySearchRoute(
          parentId: (args['parentId'] as List?)?.cast<String>(),
          query: args['query'] as String?,
          recursive: args['recursive'] as bool?,
          types: (args['types'] as List?) == null
              ? null
              : {for (final type in (args['types'] as List).cast<String>()) FladderItemType.values.byName(type): true},
        ),
      _ => null,
    };
  }

  Future<Performed> _login(Map<String, dynamic> step) async {
    final login = bench.config.login;
    if (login == null) return Performed(error: 'no login in config');
    final auth = ref.read(authProvider.notifier);
    await auth.setServer(login['server'] as String);
    final response = await auth.authenticateByName(login['username'] as String, login['password'] as String? ?? '');
    if (response?.body == null) return Performed(error: 'login failed (${response?.statusCode})');
    ref.read(lockScreenActiveProvider.notifier).update((state) => false);
    unawaited(root?.replaceAll([const DashboardRoute()]));
    return Performed(condition: _expectRoute(step));
  }

  /// Types into the focused text field - or the first one on screen - the way
  /// the platform's text input does, a character at a time, then submits it.
  Future<Performed> _type(Map<String, dynamic> step) async {
    final field = _findEditable();
    if (field == null) return Performed(error: 'no text field');
    final text = step['text'] as String;
    final delay = Duration(milliseconds: (step['char_delay_ms'] as num?)?.toInt() ?? 90);
    final firstKeyUs = Timeline.now;
    var lastKeyUs = firstKeyUs;
    field.requestKeyboard();
    for (var i = 1; i <= text.length; i++) {
      final value = text.substring(0, i);
      lastKeyUs = Timeline.now;
      field.updateEditingValue(TextEditingValue(text: value, selection: TextSelection.collapsed(offset: value.length)));
      if (i < text.length || step['submit'] != false) await Future<void>.delayed(delay);
    }
    if (step['submit'] == false) {
      // Nothing submitted (suggestions as you type): timed from the last key,
      // or the first with `measure_from: first_key`.
      return Performed(
        condition: _expectRoute(step),
        measureFromUs: step['measure_from'] == 'first_key' ? firstKeyUs : lastKeyUs,
        extra: {'typing_ms': (lastKeyUs - firstKeyUs) / 1000},
      );
    }
    final submitUs = Timeline.now;
    field.performAction(field.widget.textInputAction ?? TextInputAction.done);
    return Performed(
      condition: _expectRoute(step),
      measureFromUs: step['measure_from'] == 'first_key' ? firstKeyUs : submitUs,
      extra: {'typing_ms': (submitUs - firstKeyUs) / 1000},
    );
  }

  EditableTextState? _findEditable() {
    final focused = FocusManager.instance.primaryFocus?.context;
    EditableTextState? found;
    if (focused != null) {
      found = focused.findAncestorStateOfType<EditableTextState>();
      if (found == null && focused is Element) {
        void visit(Element e) {
          if (found != null) return;
          if (e is StatefulElement && e.state is EditableTextState) {
            found = e.state as EditableTextState;
            return;
          }
          e.visitChildren(visit);
        }

        visit(focused);
      }
    }
    return found ??
        (_findElements((e) => e is StatefulElement && e.state is EditableTextState).firstOrNull as StatefulElement?)
            ?.state as EditableTextState?;
  }

  ScrollableState? _largestScrollable({bool scrolls = false}) {
    ScrollableState? best;
    var bestArea = 0.0;
    for (final element in _findElements((e) => e is StatefulElement && e.state is ScrollableState)) {
      final state = (element as StatefulElement).state as ScrollableState;
      if (state.axisDirection != AxisDirection.down || !state.position.hasContentDimensions) continue;
      if (scrolls && state.position.maxScrollExtent <= 0) continue;
      final box = element.findRenderObject();
      if (box is! RenderBox || !box.hasSize || !_painted(box)) continue;
      final area = box.size.width * box.size.height;
      if (area > bestArea) {
        best = state;
        bestArea = area;
      }
    }
    return best;
  }

  /// The [index]th painted widget of type [typeName] and/or with a
  /// `ValueKey` of [key], optionally only inside widgets of type [within].
  Element? _findWidgetElement(String? typeName, {String? key, String? within, int index = 0}) {
    bool matches(Element e) =>
        (typeName == null || e.widget.runtimeType.toString() == typeName) &&
        (key == null || (e.widget.key is ValueKey && '${(e.widget.key as ValueKey).value}' == key));
    final candidates = within == null
        ? _findElements(matches)
        : [
            for (final outer in _findElements((e) => e.widget.runtimeType.toString() == within))
              ..._findElements(matches, root: outer),
          ];
    var seen = 0;
    for (final element in candidates) {
      final box = element.findRenderObject();
      if (box is! RenderBox || !box.hasSize || box.size.isEmpty || !_painted(box)) continue;
      if (seen++ == index) return element;
    }
    return null;
  }

  RenderBox? _findWidgetBox(String? typeName, {String? key, String? within, int index = 0}) =>
      _findWidgetElement(typeName, key: key, within: within, index: index)?.findRenderObject() as RenderBox?;

  static bool _painted(RenderObject object) {
    RenderObject child = object;
    var parent = child.parent;
    while (parent != null) {
      if (!parent.paintsChild(child)) return false;
      child = parent;
      parent = child.parent;
    }
    return object.attached;
  }

  List<Element> _findElements(bool Function(Element element) test, {Element? root}) {
    final found = <Element>[];
    void visit(Element element) {
      final widget = element.widget;
      if (widget is Offstage && widget.offstage) return;
      if (widget is TickerMode && !widget.enabled) return;
      // Hidden without being offstage: what IndexedStack does to the children
      // it is not showing. Its render object paints nothing but does not say so
      // through paintsChild.
      if (widget is Visibility && !widget.visible) return;
      if (widget is SliverVisibility && !widget.visible) return;
      if (test(element)) found.add(element);
      element.visitChildren(visit);
    }

    (root ?? WidgetsBinding.instance.rootElement)?.visitChildren(visit);
    return found;
  }

  /// Playback is ready when the player is playing and its position moves on
  /// at the pace of the clock: the first picture is up and running. Jumps -
  /// the seek to a resume point - do not count as moving.
  ///
  /// Measured, playback stops once a second has played; `stop: false` on the
  /// step leaves it playing for the steps after it.
  Future<Performed> _tapAndWaitForPlayer(RenderBox box, Map<String, dynamic> step, {Offset? at}) async {
    final player = ref.read(videoPlayerProvider);
    int? firstPlayingUs;
    int? readyUs;
    int? advancedUs;
    Duration? readyPosition;
    int? lastUs;
    Duration? lastPosition;
    var advanced = Duration.zero;
    final done = Completer<void>();
    final subscription = player.stateStream.listen((state) {
      final now = Timeline.now;
      if (!state.playing) {
        lastUs = null;
        return;
      }
      firstPlayingUs ??= now;
      final previousUs = lastUs;
      final previousPosition = lastPosition;
      lastUs = now;
      lastPosition = state.position;
      if (previousUs == null || previousPosition == null) return;
      final moved = state.position - previousPosition;
      final elapsed = Duration(microseconds: now - previousUs);
      if (moved <= Duration.zero || moved > elapsed * 2 + const Duration(milliseconds: 250)) return;
      readyUs ??= now;
      readyPosition ??= state.position;
      advanced += moved;
      if (advancedUs == null && advanced >= const Duration(seconds: 1)) {
        advancedUs = now;
        if (!done.isCompleted) done.complete();
      }
    });
    final covered = benchTap(box, at: at);
    if (covered != null) {
      await subscription.cancel();
      return Performed(error: covered);
    }
    await done.future.timeout(bench.config.stepTimeout, onTimeout: () {});
    await subscription.cancel();
    final detectedUs = Timeline.now;
    if (step['stop'] != false) {
      await ref.read(videoPlayerProvider).stop();
    }
    return Performed(
      readyUs: readyUs,
      detectedUs: detectedUs,
      extra: {
        'first_playing_ms': firstPlayingUs,
        'advanced_1s_ms': advancedUs,
        'position_at_ready_s': readyPosition == null ? null : readyPosition!.inMilliseconds / 1000,
      },
    );
  }

  /// Scrolls the page under [at] (fractions of the window; the middle of the
  /// largest vertical scrollable by default) with a stream of mouse-wheel
  /// events through the app's own gesture system - `delta` logical pixels
  /// every `interval_ms` (or one a frame), `events` of them down and then as many back up,
  /// `rounds` times - and reports the engine's build and raster time of every
  /// frame drawn meanwhile. The real cursor is not involved: Windows' wheel
  /// goes where the cursor is, a posted one cannot aim at a window.
  Future<Performed> _scrollStream(Map<String, dynamic> step) async {
    // The page's own: the largest vertical one with somewhere to go. The
    // largest of all can be a wrapper that never scrolls.
    final scrollable = _largestScrollable(scrolls: true);
    if (scrollable == null) return Performed(error: 'no scrollable that scrolls');
    final box = scrollable.context.findRenderObject() as RenderBox;
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final at = (step['at'] as List?)?.cast<num>();
    final position = at == null
        ? box.localToGlobal(box.size.center(Offset.zero))
        : Offset(view.physicalSize.width / view.devicePixelRatio * at[0].toDouble(),
            view.physicalSize.height / view.devicePixelRatio * at[1].toDouble());
    final delta = ((step['delta'] as num?) ?? 40).toDouble();
    // 0: one event a frame, the next sent once the last one is drawn.
    final interval = Duration(milliseconds: ((step['interval_ms'] as num?) ?? 0).toInt());
    final events = ((step['events'] as num?) ?? 120).toInt();
    final rounds = ((step['rounds'] as num?) ?? 2).toInt();
    final gestures = GestureBinding.instance;
    const device = 9002;
    gestures.handlePointerEvent(
        PointerAddedEvent(viewId: view.viewId, device: device, position: position, kind: PointerDeviceKind.mouse));
    final binding = bench.binding;
    final fromUs = Timeline.now;
    final spans = <(int, int)>[];
    for (var round = 0; round < rounds; round++) {
      for (final sign in const [1.0, -1.0]) {
        final startUs = Timeline.now;
        for (var i = 0; i < events; i++) {
          gestures.handlePointerEvent(PointerScrollEvent(
            viewId: view.viewId,
            device: device,
            position: position,
            kind: PointerDeviceKind.mouse,
            scrollDelta: Offset(0, sign * delta),
          ));
          if (interval == Duration.zero) {
            await SchedulerBinding.instance.endOfFrame;
          } else {
            await Future<void>.delayed(interval);
          }
        }
        spans.add((startUs, Timeline.now));
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
    }
    gestures.handlePointerEvent(
        PointerRemovedEvent(viewId: view.viewId, device: device, position: position, kind: PointerDeviceKind.mouse));
    // Timings arrive in batches, after the frame.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final frames = [
      for (final f in binding.frames)
        if (spans.any((s) => f.beginUs >= s.$1 && f.beginUs <= s.$2)) f,
    ];
    final build = [for (final f in frames) if (f.buildUs != null) f.buildUs! / 1000];
    final raster = [for (final f in frames) if (f.rasterUs != null) f.rasterUs! / 1000];
    final gaps = <double>[];
    for (var i = 1; i < frames.length; i++) {
      final a = frames[i - 1].buildStartUs, b = frames[i].buildStartUs;
      if (a != null && b != null && spans.any((s) => frames[i - 1].beginUs >= s.$1 && frames[i].beginUs <= s.$2)) {
        gaps.add((b - a) / 1000);
      }
    }
    double? p(List<double> values, double q) {
      if (values.isEmpty) return null;
      final sorted = [...values]..sort();
      return sorted[((sorted.length - 1) * q).round()];
    }

    Map<String, Object?> stats(List<double> v) => {
          'n': v.length,
          'p50': p(v, 0.5),
          'p90': p(v, 0.9),
          'p99': p(v, 0.99),
          'max': v.isEmpty ? null : v.reduce((a, b) => a > b ? a : b),
          'mean': v.isEmpty ? null : v.reduce((a, b) => a + b) / v.length,
          'over_16_7': v.where((x) => x > 16.7).length,
        };
    final scrolled = scrollable.position.pixels;
    return Performed(
      condition: _expectRoute(step),
      extra: {
        'stream': {
          'frames': frames.length,
          'seconds': (Timeline.now - fromUs) / 1e6,
          'build_ms': stats(build),
          'raster_ms': stats(raster),
          'gap_ms': stats(gaps),
          'max_scroll_extent': scrollable.position.maxScrollExtent,
          'ended_at': scrolled,
          // [Timeline.now] is the performance counter on Windows: a driver
          // outside can line its own samples up with these.
          'spans_us': [for (final s in spans) [s.$1, s.$2]],
          if (step['frame_list'] == true) 'frame_list': [for (final f in frames) [f.buildUs, f.rasterUs]],
        },
      },
    );
  }
}

/// A mouse click in the middle of [box] - or at [at], fractions of its width
/// and height - dispatched to the app's own gesture system. The pointer is
/// added and removed around it so it does not stay hovering over the page.
///
/// A mouse on a desktop and a finger elsewhere, as a person would use: the
/// events' kind used to be left at its default, a touch, and the app's
/// input detector took the first tap of a run for a touch screen and
/// switched the whole app to it.
///
/// Nothing is sent, and the reason is returned, when something else lies
/// over the point - an overlay, a sheet - which the click would land on
/// instead.
String? benchTap(RenderBox box, {Offset? at}) {
  final local = at == null ? box.size.center(Offset.zero) : Offset(box.size.width * at.dx, box.size.height * at.dy);
  final center = box.localToGlobal(local);
  final viewId = WidgetsBinding.instance.platformDispatcher.views.first.viewId;
  final hit = HitTestResult();
  WidgetsBinding.instance.hitTestInView(hit, center, viewId);
  if (!hit.path.any((entry) => identical(entry.target, box))) {
    final over = hit.path.map((entry) => entry.target).whereType<RenderObject>().firstOrNull;
    return 'the tap point is covered by ${over?.debugCreator ?? over?.runtimeType}';
  }
  final kind = isDesktopPlatform ? PointerDeviceKind.mouse : PointerDeviceKind.touch;
  const device = 9001;
  const pointer = 9001;
  final gestures = GestureBinding.instance;
  gestures.handlePointerEvent(PointerAddedEvent(viewId: viewId, device: device, position: center, kind: kind));
  gestures.handlePointerEvent(PointerHoverEvent(viewId: viewId, device: device, position: center, kind: kind));
  gestures.handlePointerEvent(PointerDownEvent(
    viewId: viewId,
    pointer: pointer,
    device: device,
    position: center,
    kind: kind,
    buttons: kPrimaryMouseButton,
  ));
  gestures.handlePointerEvent(
    PointerUpEvent(viewId: viewId, pointer: pointer, device: device, position: center, kind: kind),
  );
  gestures.handlePointerEvent(PointerRemovedEvent(viewId: viewId, device: device, position: center, kind: kind));
  return null;
}
