import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/perf_bench/perf_bench.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/custom_cache_manager.dart';
import 'package:chudder/util/gpu_memory.dart';
import 'package:chudder/util/system_memory.dart';
import 'package:chudder/wrappers/players/display_hdr.dart';

final _log = Logger('LowMemory');

/// What the app gives up while memory is short.
enum LowMemoryPart {
  /// The artwork cache emptied when the app goes to the background, and when
  /// the player opens, where a phone or television keeps the newest of it for
  /// the way back: nothing of it is on screen then.
  releaseImages,

  /// The banner's words over the picture with their shadow only, without the
  /// blurred copy of the picture behind them.
  bannerBlur,

  /// The buttons on top of a page and the player's bar in glass without the
  /// live blur of what is behind them. They are always on screen, and for a
  /// live blur the whole window is drawn into pictures of its own first:
  /// 200 to 380 MB of the graphics card's memory on a computer.
  chromeBlur,

  /// No silent previews on wide cards. Each one is a second video player
  /// streaming the original file - often a 4K remux, every decoded frame
  /// copied into memory on Android. On a television box with 1.4 GB that took
  /// the app from 100 to 325 MB within two minutes of browsing Home, the box
  /// went into swap until it stopped answering the remote, and Android killed
  /// the app.
  cardPreviews,

  /// Poster lists build two-thirds of a screen ahead instead of a thousand
  /// pixels: two rows on a television, where a thousand was five and a half
  /// rows up and down - 117 posters decoded with 27 on screen. See
  /// [posterCacheExtent].
  posterPrefetch,

  /// A television decodes the posters of its grids and rows at the size they
  /// are drawn, not the detail page's; see [kLeanBackPosterDecodeHeight].
  smallPosters,

  /// The scrubber's previews from the smallest size the server made of them
  /// rather than the largest: a 320 px tile sheet instead of one at the
  /// film's own width, for a preview drawn a few hundred pixels wide.
  smallTrickplay,

  /// On Windows with a display in HDR, the window draws in 8-bit while no
  /// HDR video shows, and switches to its HDR (half-float) frames only for
  /// one: 70 to 120 MB less of the graphics card's memory, for gradients a
  /// little less smooth. See [DisplayHdr.setBrowse].
  sdrBrowsing,
}

class LowMemoryState {
  const LowMemoryState({this.active = false, this.parts = const {...LowMemoryPart.values}});

  /// Whether the app is saving memory now.
  final bool active;

  /// What it gives up when it is.
  final Set<LowMemoryPart> parts;

  bool uses(LowMemoryPart part) => active && parts.contains(part);

  @override
  bool operator ==(Object other) =>
      other is LowMemoryState &&
      other.active == active &&
      other.parts.length == parts.length &&
      other.parts.containsAll(parts);

  @override
  int get hashCode => Object.hash(active, Object.hashAllUnordered(parts));
}

final lowMemoryProvider = NotifierProvider<LowMemoryNotifier, LowMemoryState>(LowMemoryNotifier.new);

/// Whether memory is short, by the setting: always, never, or - on auto -
/// when the machine says so.
///
/// "Says so" is the system's own warning where there is one (Android, iOS
/// and macOS send didHaveMemoryPressure) and, where memory can be read
/// (Windows, Android, Linux), free memory below an eighth of it or below a
/// gigabyte. It ends once a fifth and a gigabyte and a half are free again,
/// and not before five minutes after the last warning: a mode that came and
/// went with every reading would throw away what it had just loaded back.
///
/// On Windows the graphics card counts too: this process near the share of
/// it Windows gives it is a warning, every ten seconds it lasts. Windows
/// never refuses the card's memory - past it, it pages what a process holds
/// in and out over PCIe while it draws, and with a game in front, whose
/// share comes first, a playing copy cost the game half its frames with the
/// machine's own RAM nowhere near short. A game in front counts the same
/// from the moment it is seen (see [GameInFront]): by the time the budget
/// says so, Windows has already started moving our memory off the card.
class LowMemoryNotifier extends Notifier<LowMemoryState> with WidgetsBindingObserver {
  static const _pollEvery = Duration(seconds: 10);
  static const _warningHolds = Duration(minutes: 5);

  static const _enterShare = 0.125;
  static const _enterBytes = 1 << 30;
  static const _leaveShare = 0.20;
  static const _leaveBytes = 3 << 29;

  /// A seam for tests, which run on a computer.
  @visibleForTesting
  static bool Function() memoryReadable = () => SystemMemory.supported;

  Timer? _poll;

  /// Ends a warning where memory cannot be read: there the poll that would
  /// have seen it over does not run, and the mode stayed on until the app was
  /// started again.
  Timer? _warningEnds;
  DateTime? _warnedAt;
  bool _short = false;
  bool _gpuShort = false;

  @override
  LowMemoryState build() {
    WidgetsBinding.instance.addObserver(this);
    GameInFront.notifier.addListener(_onGameInFront);
    ref.onDispose(() {
      WidgetsBinding.instance.removeObserver(this);
      GameInFront.notifier.removeListener(_onGameInFront);
      _poll?.cancel();
      _warningEnds?.cancel();
    });

    ref.listen(isVideoPlayerRouteOpenProvider, (_, open) {
      _limitArtwork(open, state);
      if (open) _releaseImages('player opened', keep: _keptUnderPlayer);
    });
    listenSelf((previous, next) {
      _limitArtwork(ref.read(isVideoPlayerRouteOpenProvider), next);
      unawaited(DisplayHdr.setBrowse(!next.uses(LowMemoryPart.sdrBrowsing)));
      if (previous?.active != next.active) _log.info('Low memory mode ${next.active ? 'on' : 'off'}');
    });

    final initial = _decide();
    _limitArtwork(ref.read(isVideoPlayerRouteOpenProvider), initial);
    unawaited(DisplayHdr.setBrowse(!initial.uses(LowMemoryPart.sdrBrowsing)));
    return initial;
  }

  void _limitArtwork(bool open, LowMemoryState memory) {
    if (!GpuMemory.supported || PerfBench.lowMemoryParts != null) return;
    final mode = ref.read(clientSettingsProvider).lowMemoryMode;
    CustomCacheManager.limitArtwork(mode != LowMemoryMode.off && (open || memory.active));
  }

  LowMemoryState _decide() {
    // A benchmark run names what it wants on, so each part can be measured
    // by itself; an empty list is the mode off.
    final benchParts = PerfBench.lowMemoryParts;
    if (benchParts != null) {
      return LowMemoryState(
        active: benchParts.isNotEmpty,
        parts: {for (final name in benchParts) LowMemoryPart.values.byName(name)},
      );
    }

    final mode = ref.watch(clientSettingsProvider.select((value) => value.lowMemoryMode));
    _poll?.cancel();
    _poll = null;
    switch (mode) {
      case LowMemoryMode.on:
        return const LowMemoryState(active: true);
      case LowMemoryMode.off:
        return const LowMemoryState();
      case LowMemoryMode.auto:
        if (memoryReadable()) {
          _poll = Timer.periodic(_pollEvery, (_) => _check());
          _short = _isShort(SystemMemory.read());
        }
        return LowMemoryState(active: _short || _warningHolding);
    }
  }

  bool get _warningHolding => _warnedAt != null && clock.now().difference(_warnedAt!) < _warningHolds;

  bool _isShort(SystemMemory? memory) {
    if (memory == null) return false;
    final free = memory.availableBytes;
    if (_short) return !(free > _leaveBytes && memory.availableShare > _leaveShare);
    return free < _enterBytes || memory.availableShare < _enterShare;
  }

  void _check() {
    _short = _isShort(SystemMemory.read());
    _update();
    // The shared reading, at most five seconds old: no call of its own.
    final gpu = GpuMemoryWatch.latest.value;
    if (gpu == null) return;
    final wasShort = _gpuShort;
    _gpuShort = gpu.nearBudget || GameInFront.value;
    if (!_gpuShort) return;
    _warnedAt = clock.now();
    _update();
    if (!wasShort) {
      _releaseImages('GPU memory ${gpu.localUsage >> 20} MB of a ${gpu.localBudget >> 20} MB budget');
    }
  }

  void _onGameInFront() {
    if (!GameInFront.value || _gpuShort) return;
    _gpuShort = true;
    _warnedAt = clock.now();
    _update();
    _releaseImages('a full-screen program in front');
  }

  void _update() {
    final mode = ref.read(clientSettingsProvider).lowMemoryMode;
    if (mode != LowMemoryMode.auto || PerfBench.lowMemoryParts != null) return;
    final active = _short || _warningHolding;
    if (active != state.active) state = LowMemoryState(active: active, parts: state.parts);
  }

  @override
  void didHaveMemoryPressure() {
    _warnedAt = clock.now();
    _update();
    if (_poll == null) {
      _warningEnds?.cancel();
      _warningEnds = Timer(_warningHolds + const Duration(seconds: 1), _update);
    }
    _releaseImages('system warning');
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      _releaseImages('app in the background');
    }
  }

  /// What stays of the artwork under the player: about a television's page, its
  /// backdrop (8 MB) and the posters on screen, which it had to decode again on
  /// every return from a film. Nothing on a computer, where decoded pictures
  /// are the graphics card's memory, which the film wants.
  static int get _keptUnderPlayer => ArtworkDevice.current == ArtworkDevice.desktop ? 0 : 16 << 20;

  /// Empties the decoded artwork no picture on screen holds, but for the
  /// newest [keep] bytes: what the user sees stays, scrolling back decodes
  /// again from disk.
  void _releaseImages(String why, {int keep = 0}) {
    if (!state.uses(LowMemoryPart.releaseImages)) return;
    final cache = PaintingBinding.instance.imageCache;
    final before = cache.currentSizeBytes;
    if (keep <= 0) {
      cache.clear();
    } else if (before > keep) {
      // The cache drops its oldest to get under its limit.
      final limit = cache.maximumSizeBytes;
      cache.maximumSizeBytes = keep;
      cache.maximumSizeBytes = limit;
    }
    _log.info('Letting go of ${(before - cache.currentSizeBytes) >> 20} MB of artwork: $why');
  }
}
