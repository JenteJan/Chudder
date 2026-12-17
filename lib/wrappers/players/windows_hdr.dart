import 'dart:async';
import 'dart:developer';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The window's HDR mode on Windows (see `windows/runner/hdr_channel.cpp`).
///
/// Flutter's stock Windows engine composites everything in 8-bit SDR. Chudder
/// can run on an engine built with HDR support, where the window can switch
/// to a 16-bit float (scRGB) swap chain while HDR video plays; Windows then
/// treats it as HDR content, the way it does a game. On a stock engine
/// [supported] is false and nothing changes.
class WindowsHdr {
  WindowsHdr._();

  static const _channel = MethodChannel('chudder/hdr');

  static Future<bool>? _supported;

  /// Whether the picture is in HDR right now: both the window and the video
  /// output have switched. The player's HDR badge and its HDR brightness row
  /// show this. Only a [PlayerHdr] sets it.
  static ValueListenable<bool> get active => _active;
  static final _active = ValueNotifier(false);

  /// Whether the film playing is HDR and could be in HDR: the engine supports
  /// it and the window's display is in HDR. True whenever [active] is - what
  /// is on can be switched off - and also while [enabled] keeps the film in
  /// SDR. The player's HDR switch shows while this is true. Only a
  /// [PlayerHdr] sets it.
  static ValueListenable<bool> get available => _available;
  static final _available = ValueNotifier(false);

  /// The player [active] and [available] speak for: the last one to report
  /// an HDR film. What any other player reports - one stopping its SDR file,
  /// one going away after the next film has started - changes nothing.
  static Object? _shown;

  /// The player that put the window in HDR: only it takes the window out
  /// again, so a player going away late cannot pull the window out from
  /// under the film that is playing.
  static Object? _windowHolder;

  static void _report(PlayerHdr player, {required bool on, required bool possible, required bool switchable}) {
    final hdr = on || possible;
    if (!identical(_shown, player)) {
      if (!hdr) return;
      _shown = player;
    }
    _active.value = on;
    _available.value = switchable && hdr;
    if (!hdr) _shown = null;
  }

  /// Shows [active] and [available] as given, for a test of what shows them.
  @visibleForTesting
  static void debugShow({bool active = false, bool available = false}) {
    _shown = null;
    _windowHolder = null;
    _active.value = active;
    _available.value = available;
  }

  /// Whether HDR films go to HDR at all (the HDR setting). Off, they are
  /// tone-mapped to SDR as on a display without HDR, and the window stays
  /// SDR. The player follows a change at once.
  static final ValueNotifier<bool> enabled = ValueNotifier(true);

  /// Where an HDR film's paper white is drawn, in nits (the HDR brightness
  /// setting). 203 is as mastered.
  static final ValueNotifier<double> paperWhiteNits = ValueNotifier(203);

  /// Whether the window's display is in HDR, as last heard: updated by
  /// [displayHdr] and whenever the window moves to a display in or out of
  /// HDR, or its display switches HDR on or off.
  static final ValueNotifier<bool> display = ValueNotifier(false);

  /// Whether the window can switch to HDR at all.
  static Future<bool> supported() => _supported ??= _query();

  static Future<bool> _query() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return false;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'displayHdrChanged' && call.arguments is bool) {
        display.value = call.arguments as bool;
      }
    });
    try {
      return await _channel.invokeMethod<bool>('supported') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Whether the display showing the window is in HDR right now. An HDR
  /// window on a display that is not - an SDR monitor, or Windows' HDR switch
  /// off - is clipped at SDR white, so HDR video then stays in SDR, where the
  /// player tone-maps its highlights instead, until [display] says otherwise.
  static Future<bool> displayHdr() async {
    if (!await supported()) return false;
    bool hdr;
    try {
      hdr = await _channel.invokeMethod<bool>('displayHdr') ?? false;
    } on MissingPluginException {
      hdr = false;
    } on PlatformException {
      hdr = false;
    }
    display.value = hdr;
    return hdr;
  }

  static bool? _browse;

  /// Whether the window composites in HDR (half-float frames) while no HDR
  /// video shows, too, as it does while one does. It looks a little better -
  /// gradients are dithered from float - and costs 70 to 120 MB of the
  /// graphics card's memory, so low memory mode turns it off.
  ///
  /// Only ever on a display in HDR: the runner follows the window to other
  /// displays and Windows' HDR switch, and keeps 8-bit frames everywhere
  /// else whatever this asks. Nothing on a stock engine.
  ///
  /// A wish the runner failed to take is asked again at the next call.
  static Future<void> setBrowse(bool enabled) async {
    if (_browse == enabled) return;
    if (!await supported()) {
      _browse = enabled;
      return;
    }
    try {
      await _channel.invokeMethod<bool>('setHdrBrowse', {'enabled': enabled});
      _browse = enabled;
    } on MissingPluginException {
      // A runner without the switch: asking again changes nothing.
      _browse = enabled;
    } on PlatformException catch (error) {
      _browse = null;
      log('HDR: browsing frames not set: $error');
    }
  }

  /// Switches the window's swap chain before the next frame, for [player].
  /// Returns whether the engine took the request; taking the window out of
  /// HDR that another player put in does nothing and counts as done.
  static Future<bool> _setWindowHdr(PlayerHdr player, bool enabled) async {
    final holder = _windowHolder;
    if (!enabled && holder != null && !identical(holder, player)) return true;
    // Claimed before the call goes out: a holder switching off right after
    // must already see it is not the holder any more.
    _windowHolder = enabled ? player : null;
    var taken = false;
    try {
      taken = await supported() && (await _channel.invokeMethod<bool>('setHdr', {'enabled': enabled}) ?? false);
    } on PlatformException {
      taken = false;
    }
    if (!taken && identical(_windowHolder, enabled ? player : null)) _windowHolder = holder;
    return taken;
  }
}

/// What a player's video output does for HDR (media_kit's on Windows).
abstract interface class HdrVideoOutput {
  /// Switches the output to HDR - linear light for the window's HDR swap
  /// chain - or back to SDR, where HDR video is tone-mapped. Returns whether
  /// the output is now in the mode asked for.
  Future<bool> setHdr(bool enabled);

  /// Where an HDR film's paper white is drawn, in nits; kept while SDR.
  Future<void> setHdrPaperWhite(double nits);
}

/// One player's HDR, and the one place that decides it: an HDR film on a
/// display in HDR, with the HDR setting on, puts the window and the player's
/// output in HDR; anything else takes both back to SDR, also when the window
/// moves to another display mid-film, HDR is switched on or off in Windows'
/// settings, or the setting changes. With the setting off the film takes the
/// same way as on a display without HDR: tone-mapped to SDR in an SDR window.
///
/// What it knows is what is so - whether the window and the output are in
/// HDR - not what it last asked for, so a switch that was refused or failed
/// is tried again at the next change, and what it reports to [WindowsHdr]
/// is the truth after every attempt, whatever went wrong on the way.
class PlayerHdr {
  /// [output]: the player's video output, null while it has none. [inLayer]:
  /// whether the picture goes to the video layer of a television, which
  /// carries HDR by itself; see [showLayer].
  PlayerHdr({required Future<HdrVideoOutput>? Function() output, bool Function()? inLayer})
      : _output = output,
        _inLayer = inLayer ?? _never;

  static bool _never() => false;

  final Future<HdrVideoOutput>? Function() _output;
  final bool Function() _inLayer;

  /// Whether the file is HDR video (PQ or HLG, as mpv reads it). Call
  /// [update] after a change.
  bool content = false;

  /// Whether this player put the window in HDR.
  bool _windowHdr = false;

  /// Whether the player's output is in HDR.
  bool _outputHdr = false;

  /// Switches run one after another, each on the latest state.
  Future<void> _switches = Future.value();

  /// Done once every switch asked for so far has run.
  @visibleForTesting
  Future<void> get settled => _switches;

  /// Follows the display, the HDR setting and the HDR brightness setting.
  void attach() {
    detach();
    WindowsHdr.display.addListener(update);
    WindowsHdr.enabled.addListener(update);
    WindowsHdr.paperWhiteNits.addListener(_onPaperWhite);
  }

  void detach() {
    WindowsHdr.display.removeListener(update);
    WindowsHdr.enabled.removeListener(update);
    WindowsHdr.paperWhiteNits.removeListener(_onPaperWhite);
  }

  /// The player has a new video output (a new mpv context): it starts in
  /// SDR, and what the next file is is not known yet. The old output went
  /// with its context; the window keeps its mode until the next [update].
  void outputReplaced() {
    _outputHdr = false;
    content = false;
  }

  /// The file is done with: the window and the output go back to SDR, if
  /// this player had them in HDR.
  void stop() {
    content = false;
    if (_inLayer()) {
      showLayer(false);
    } else {
      update();
    }
  }

  /// In the video's own layer on Android the picture reaches the TV in HDR
  /// by itself; [onScreen] lights the badge. There is nothing to switch, so
  /// no HDR switch shows.
  void showLayer(bool onScreen) =>
      WindowsHdr._report(this, on: onScreen, possible: false, switchable: false);

  /// Brings the window and the output in line with the file, the display and
  /// the HDR setting. A file that has not reported yet changes nothing, so
  /// going from one HDR episode to the next does not flicker through SDR.
  void update() {
    if (_inLayer()) return;
    _switches = _switches.then((_) async {
      var possible = false;
      try {
        final output = _output();
        possible = content && output != null && await WindowsHdr.displayHdr();
        final wanted = possible && WindowsHdr.enabled.value;
        if (content && !wanted && !_windowHdr) {
          log(possible
              ? 'HDR: switched off in the settings; tone-mapped to SDR'
              : 'HDR: HDR video on a display that is not in HDR; staying SDR');
        }
        await (wanted ? _on(output) : _off());
      } finally {
        WindowsHdr._report(this, on: _windowHdr && _outputHdr, possible: possible, switchable: true);
      }
    }).catchError((Object error) => log('HDR: switch failed: $error'));
  }

  Future<void> _on(Future<HdrVideoOutput> pending) async {
    if (_windowHdr && _outputHdr) return;
    if (!await WindowsHdr.supported()) return;
    final output = await pending;
    await output.setHdrPaperWhite(WindowsHdr.paperWhiteNits.value);
    // The window first: an HDR texture in an SDR window would clip.
    if (!_windowHdr) {
      if (!await WindowsHdr._setWindowHdr(this, true)) return;
      _windowHdr = true;
    }
    if (!await output.setHdr(true)) {
      log('HDR: the video output stayed SDR');
      await _off();
      return;
    }
    _outputHdr = true;
    log('HDR: output on');
  }

  Future<void> _off() async {
    if (!_windowHdr && !_outputHdr) return;
    try {
      if (_outputHdr) {
        _outputHdr = false;
        final pending = _output();
        if (pending != null) await (await pending).setHdr(false);
      }
    } finally {
      // The window leaves HDR even when the output could not be told.
      if (_windowHdr) {
        _windowHdr = false;
        await WindowsHdr._setWindowHdr(this, false);
      }
    }
    log('HDR: output off');
  }

  /// The HDR brightness setting changed: the output keeps the level while
  /// SDR and applies it at once while HDR.
  void _onPaperWhite() {
    final pending = _output();
    if (pending == null) return;
    unawaited(pending
        .then((output) => output.setHdrPaperWhite(WindowsHdr.paperWhiteNits.value))
        .catchError((Object error) => log('HDR: brightness not set: $error')));
  }
}
