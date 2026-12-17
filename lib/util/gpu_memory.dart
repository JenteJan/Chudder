import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

import 'package:logging/logging.dart';

/// This process's share of the graphics card and what Windows lets it hold,
/// on the adapter Flutter draws with - mpv's device included.
///
/// Windows never refuses video memory. Past the card's size it parks
/// allocations in system RAM and copies them back over PCIe when they are
/// used, and a process over its budget is paged in and out while it draws:
/// that made a playing copy cost a fullscreen game half its frames, with the
/// machine's own RAM nowhere near short.
class GpuMemory {
  const GpuMemory({
    this.priority,
    required this.localUsage,
    required this.localBudget,
    required this.nonLocalUsage,
    required this.nonLocalBudget,
    this.gameInFront = false,
  });

  /// WDDM process scheduling class. Normal is 2, below normal is 1.
  final int? priority;

  /// On the card itself.
  final int localUsage;
  final int localBudget;

  /// In system RAM, where the card reaches it over PCIe.
  final int nonLocalUsage;
  final int nonLocalBudget;

  /// Another program fills the screen in front of the app: a game, most
  /// likely, and the one Windows gives the card to first.
  final bool gameInFront;

  /// Over what Windows lets this process keep on the card.
  bool get overBudget => localUsage > localBudget;

  /// Within a tenth of it: the budget shrinks when a game wants the card,
  /// and paging starts at the line, not after it.
  bool get nearBudget => localBudget > 0 && localUsage > localBudget * 0.9;

  static const _channel = MethodChannel('uk.jentejan.chudder/gpu_memory');

  static bool get supported => !kIsWeb && Platform.isWindows;

  /// Null where it cannot be read.
  static Future<GpuMemory?> read() async {
    if (!supported) return null;
    try {
      final map = await _channel.invokeMapMethod<String, int>('query');
      if (map == null) return null;
      return GpuMemory(
        priority: map['priority'],
        localUsage: map['localUsage'] ?? 0,
        localBudget: map['localBudget'] ?? 0,
        nonLocalUsage: map['nonLocalUsage'] ?? 0,
        nonLocalBudget: map['nonLocalBudget'] ?? 0,
        gameInFront: map['gameInFront'] == 1,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

/// Whether a game - any other program in full screen - is in front, checked
/// every five seconds on Windows. True at the first reading that says so;
/// false only once half a minute of readings agree, so a game left for a
/// moment with alt-tab does not set everything going back and forth.
///
/// With a game in front, the card is the game's: Windows moves what a
/// background app holds off the card when it runs short, and a playing
/// Chudder then drew its frames from system RAM, slowly, on the same engine
/// the game draws with.
class GameInFront {
  GameInFront._();

  static final ValueNotifier<bool> notifier = ValueNotifier(false);

  static bool get value => notifier.value;

  static const _checkEvery = Duration(seconds: 5);
  static const _leaveAfter = Duration(seconds: 30);
  static final _log = Logger('LowMemory');

  static Timer? _timer;
  static DateTime? _lastSeen;

  static void start() {
    if (!GpuMemory.supported || _timer != null) return;
    _timer = Timer.periodic(_checkEvery, (_) => _check());
  }

  static Future<void> _check() async {
    final memory = await GpuMemory.read();
    if (memory == null) {
      _timer?.cancel();
      return;
    }
    final now = DateTime.now();
    if (memory.gameInFront) _lastSeen = now;
    final inFront = _lastSeen != null && now.difference(_lastSeen!) < _leaveAfter;
    if (inFront == notifier.value) return;
    _log.info(
      inFront
          ? 'A full-screen program is in front: making room on the graphics card'
          : 'No full-screen program in front any more',
    );
    notifier.value = inFront;
  }
}

/// One line a minute in the diagnostic log: the card's memory this process
/// holds against its budget, and the decoded artwork behind it. A copy that
/// has run all day held three times what a fresh one does; this says when it
/// grew and whether the artwork grew with it. Crossing the budget is logged
/// at once, each way.
class GpuMemoryLog {
  GpuMemoryLog._();

  static final _log = Logger('LowMemory');
  static const _checkEvery = Duration(seconds: 10);
  static const _reportEvery = 6;

  static Timer? _timer;
  static int _ticks = 0;
  static bool _over = false;

  static void start() {
    if (!GpuMemory.supported || _timer != null) return;
    _timer = Timer.periodic(_checkEvery, (_) => _check());
    unawaited(_check());
  }

  static Future<void> _check() async {
    final memory = await GpuMemory.read();
    if (memory == null) {
      _timer?.cancel();
      return;
    }
    final crossed = memory.overBudget != _over;
    _over = memory.overBudget;
    if (crossed || _ticks++ % _reportEvery == 0) {
      _log.info(
        '${crossed ? (_over ? 'Over the GPU budget: ' : 'Back under the GPU budget: ') : ''}${_describe(memory)}',
      );
    }
  }

  static String _describe(GpuMemory memory) {
    String mb(int bytes) => '${bytes >> 20} MB';
    final cache = PaintingBinding.instance.imageCache;
    return 'GPU memory ${mb(memory.localUsage)} of ${mb(memory.localBudget)} budget, '
        '${mb(memory.nonLocalUsage)} in system RAM; '
        'GPU scheduling class ${memory.priority ?? 'unknown'}, '
        '${memory.gameInFront ? 'full-screen program in front, ' : ''}'
        'artwork ${cache.currentSize} cached (${mb(cache.currentSizeBytes)}), ${cache.liveImageCount} live';
  }
}
