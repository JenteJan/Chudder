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

/// The one reading of the card's memory the app takes, every five seconds on
/// Windows, shared by everything that wants it: [GameInFront], the
/// [GpuMemoryLog] line and low memory mode used to ask the driver each on
/// their own timer, three calls where one says the same.
class GpuMemoryWatch {
  GpuMemoryWatch._();

  static const every = Duration(seconds: 5);

  /// The latest reading; null before the first and where it cannot be read.
  /// Every reading is a new value, so listeners hear each one.
  static final ValueNotifier<GpuMemory?> latest = ValueNotifier(null);

  static Timer? _timer;

  static void start() {
    if (!GpuMemory.supported || _timer != null) return;
    GameInFront._listen();
    GpuMemoryLog._listen();
    _timer = Timer.periodic(every, (_) => _read());
    unawaited(_read());
  }

  static Future<void> _read() async {
    final memory = await GpuMemory.read();
    if (memory == null) {
      _timer?.cancel();
      return;
    }
    latest.value = memory;
  }
}

/// Whether a game - any other program in full screen - is in front, from
/// every [GpuMemoryWatch] reading on Windows. True at the first reading that
/// says so; false only once half a minute of readings agree, so a game left
/// for a moment with alt-tab does not set everything going back and forth.
///
/// With a game in front, the card is the game's: Windows moves what a
/// background app holds off the card when it runs short, and a playing
/// Chudder then drew its frames from system RAM, slowly, on the same engine
/// the game draws with.
class GameInFront {
  GameInFront._();

  static final ValueNotifier<bool> notifier = ValueNotifier(false);

  static bool get value => notifier.value;

  static const _leaveAfter = Duration(seconds: 30);
  static final _log = Logger('LowMemory');

  static DateTime? _lastSeen;
  static bool _listening = false;

  static void _listen() {
    if (_listening) return;
    _listening = true;
    GpuMemoryWatch.latest.addListener(() {
      final memory = GpuMemoryWatch.latest.value;
      if (memory != null) _check(memory);
    });
  }

  static void _check(GpuMemory memory) {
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

/// The card's memory this process holds against its budget, and the decoded
/// artwork behind it, in the diagnostic log when it says something new: the
/// first reading, a move of more than [minChange] that is also more than a
/// tenth, crossing the budget either way, a game coming to the front or
/// leaving, and otherwise once an hour. A copy that has run all day held
/// three times what a fresh one does; this says when it grew and whether the
/// artwork grew with it.
///
/// It used to write a line every minute whatever it said - four in five lines
/// of the log, which then held two days instead of weeks.
class GpuMemoryLog {
  GpuMemoryLog({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  static const minChange = 32 << 20;
  static const heartbeat = Duration(hours: 1);

  static final _logger = Logger('LowMemory');
  static GpuMemoryLog? _instance;

  static void _listen() {
    if (_instance != null) return;
    final log = _instance = GpuMemoryLog();
    GpuMemoryWatch.latest.addListener(() {
      final memory = GpuMemoryWatch.latest.value;
      if (memory == null) return;
      final line = log.lineFor(memory);
      if (line != null) _logger.info('$line${_artwork()}');
    });
  }

  final DateTime Function() _clock;
  GpuMemory? _logged;
  DateTime? _loggedAt;

  /// The line [memory] is worth, without the artwork part, or null when it
  /// says nothing the last line did not.
  String? lineFor(GpuMemory memory) {
    final now = _clock();
    final last = _logged;
    final String prefix;
    if (last == null) {
      prefix = memory.overBudget ? 'Over the GPU budget: ' : '';
    } else if (memory.overBudget != last.overBudget) {
      prefix = memory.overBudget ? 'Over the GPU budget: ' : 'Back under the GPU budget: ';
    } else if (_moved(last.localUsage, memory.localUsage) ||
        _moved(last.nonLocalUsage, memory.nonLocalUsage) ||
        memory.gameInFront != last.gameInFront ||
        memory.priority != last.priority ||
        now.difference(_loggedAt!) >= heartbeat) {
      prefix = '';
    } else {
      return null;
    }
    _logged = memory;
    _loggedAt = now;
    return '$prefix${describe(memory)}';
  }

  static bool _moved(int from, int to) {
    final change = (to - from).abs();
    return change > minChange && change * 10 > from;
  }

  static String _mb(int bytes) => '${bytes >> 20} MB';

  static String describe(GpuMemory memory) =>
      'GPU memory ${_mb(memory.localUsage)} of ${_mb(memory.localBudget)} budget, '
      '${_mb(memory.nonLocalUsage)} in system RAM; '
      'GPU scheduling class ${memory.priority ?? 'unknown'}'
      '${memory.gameInFront ? ', full-screen program in front' : ''}';

  static String _artwork() {
    final cache = PaintingBinding.instance.imageCache;
    return ', artwork ${cache.currentSize} cached (${_mb(cache.currentSizeBytes)}), ${cache.liveImageCount} live';
  }
}
