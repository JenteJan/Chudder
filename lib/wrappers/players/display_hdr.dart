import 'dart:async';
import 'dart:developer';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/wrappers/players/video_surface.dart';

/// What the display under the window is, as the platform says.
@immutable
class HdrDisplayState {
  const HdrDisplayState({this.hdr = false, this.name, this.headroom});

  /// Whether it shows HDR now: Windows' HDR switch on for it, a Mac screen
  /// with extended dynamic range, a television that takes an HDR format.
  final bool hdr;

  /// Its name, where the platform gives one ("Built-in Retina Display").
  final String? name;

  /// How many times brighter than its SDR white it can go at most, where
  /// the platform says (a Mac).
  final double? headroom;

  @override
  bool operator ==(Object other) => other is HdrDisplayState && other.hdr == hdr && other.name == name && other.headroom == headroom;

  @override
  int get hashCode => Object.hash(hdr, name, headroom);

  @override
  String toString() => 'HdrDisplayState(hdr: $hdr, name: $name, headroom: $headroom)';
}

/// One platform's facts about HDR, and nothing else: which display the
/// window is on and whether it shows HDR, whether the picture really is HDR
/// on screen, and the switches the platform itself has. What to do with them
/// is [DisplayHdr]'s and [PlayerHdr]'s, the same everywhere.
///
/// - Windows and macOS: the runner's `chudder/hdr` channel
///   ([ChannelHdrPlatform]). On Windows an engine built with HDR support
///   switches the window's swap chain; on macOS the video layer's own
///   swapchain carries the film's colour space and the screen shows it as
///   extended dynamic range.
/// - Android ([AndroidHdrPlatform]): the screen's HDR formats, for a picture
///   the decoder hands it directly (a television's layer, nothing to switch),
///   and on a phone or tablet whether mpv can draw into an HDR surface.
/// - Everywhere else (Linux, iOS, the web): no HDR ([HdrPlatform.none]).
abstract class HdrPlatform {
  const HdrPlatform();

  /// The platform this app runs on.
  static HdrPlatform forThisDevice() {
    if (kIsWeb) return none;
    return switch (defaultTargetPlatform) {
      TargetPlatform.windows || TargetPlatform.macOS => ChannelHdrPlatform(),
      TargetPlatform.android => const AndroidHdrPlatform(),
      _ => none,
    };
  }

  static const HdrPlatform none = _NoHdrPlatform();

  /// Whether this platform may have an HDR switch at all (the HDR setting):
  /// answered at once, for what is offered before anything is asked.
  /// [supported] says whether this machine really has one.
  bool get mayOffer => false;

  /// Whether the app can put HDR video on screen here, with a switch for it.
  Future<bool> supported() async => false;

  /// Whether the HDR brightness setting does something here: an HDR film
  /// drawn brighter than mastered. Not on a phone or a television, whose own
  /// brightness lifts HDR and SDR alike.
  bool get brightens => false;

  /// The window's display now.
  Future<HdrDisplayState> display() async => const HdrDisplayState();

  /// Whether the platform tells when the picture is HDR on screen (through
  /// [listen]'s `onPicture`); where it does not, the video output's word is
  /// taken for it.
  Future<bool> reportsPicture() async => false;

  /// Puts the window itself in HDR or takes it out (a swap chain on
  /// Windows). True where there is nothing to switch.
  Future<bool> setWindowHdr(bool enabled) async => true;

  /// HDR frames while browsing (see [DisplayHdr.setBrowse]); nothing where
  /// there are none. Throws a [PlatformException] when it failed.
  Future<void> setBrowse(bool enabled) async {}

  /// Whether the screen takes a picture coded in [gamma] (mpv's `pq` or
  /// `hlg`) as it is: for a decoder that hands its frames straight to it.
  Future<bool> takesFormat(String gamma) async => false;

  /// Changes the platform tells of by itself: the window moved to another
  /// display or the display changed ([onDisplay]), the picture went in or
  /// out of HDR on screen ([onPicture]).
  void listen({required ValueChanged<HdrDisplayState> onDisplay, required ValueChanged<bool> onPicture}) {}
}

class _NoHdrPlatform extends HdrPlatform {
  const _NoHdrPlatform();
}

/// Windows and macOS: the runner's `chudder/hdr` channel
/// (windows/runner/hdr_channel.cpp, macos/Runner/VideoLayerHost.swift).
///
/// Methods: `supported`, `displayHdr` (a bool, or a map with `hdr`,
/// `name` and `headroom`), `reportsPicture`, `setHdr` and `setHdrBrowse` (`{enabled}`).
/// From the runner: `displayHdrChanged` (as `displayHdr` answers) and
/// `pictureHdrChanged` (a bool). A method a runner does not have counts as
/// "no", or as done for the browsing frames.
class ChannelHdrPlatform extends HdrPlatform {
  ChannelHdrPlatform([this._channel = const MethodChannel('chudder/hdr')]);

  final MethodChannel _channel;

  @override
  bool get mayOffer => true;

  @override
  bool get brightens => true;

  Future<T?> _ask<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<bool> supported() async => await _ask<bool>('supported') ?? false;

  @override
  Future<HdrDisplayState> display() async => _displayOf(await _ask<Object>('displayHdr'));

  static HdrDisplayState _displayOf(Object? answer) => switch (answer) {
    final bool hdr => HdrDisplayState(hdr: hdr),
    final Map<Object?, Object?> map => HdrDisplayState(
      hdr: map['hdr'] == true,
      name: map['name'] as String?,
      headroom: (map['headroom'] as num?)?.toDouble(),
    ),
    _ => const HdrDisplayState(),
  };

  @override
  Future<bool> reportsPicture() async => await _ask<bool>('reportsPicture') ?? false;

  @override
  Future<bool> setWindowHdr(bool enabled) async => await _ask<bool>('setHdr', {'enabled': enabled}) ?? false;

  @override
  Future<void> setBrowse(bool enabled) async {
    try {
      await _channel.invokeMethod<bool>('setHdrBrowse', {'enabled': enabled});
    } on MissingPluginException {
      // A runner without the switch: asking again changes nothing.
    }
  }

  @override
  void listen({required ValueChanged<HdrDisplayState> onDisplay, required ValueChanged<bool> onPicture}) {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'displayHdrChanged':
          if (call.arguments is bool || call.arguments is Map) onDisplay(_displayOf(call.arguments));
        case 'pictureHdrChanged':
          if (call.arguments is bool) onPicture(call.arguments as bool);
      }
    });
  }
}

/// Android: the app's own texture is SDR, and only a picture in its own layer
/// reaches the screen in HDR.
///
/// - A television: the decoder hands the picture to the screen, which takes it
///   or not by its HDR formats (Display.getHdrCapabilities, through the
///   display-mode channel). By itself: there is no switch.
/// - A phone or tablet: mpv draws into an HDR surface (MpvSurfaceHdrOutput)
///   where the screen and the graphics driver can (VideoSurface.takesHdr).
class AndroidHdrPlatform extends HdrPlatform {
  const AndroidHdrPlatform();

  static const _displayMode = MethodChannel('uk.jentejan.chudder/display_mode');

  @override
  bool get mayOffer => !leanBackMode;

  @override
  Future<bool> supported() async => !leanBackMode && await VideoSurface.takesHdr();

  Future<List<String>> _types() async {
    try {
      return await _displayMode.invokeListMethod<String>('hdrTypes') ?? const [];
    } catch (error) {
      log('HDR: could not ask the screen for its HDR formats: $error');
      return const [];
    }
  }

  @override
  Future<HdrDisplayState> display() async =>
      HdrDisplayState(hdr: leanBackMode ? (await _types()).isNotEmpty : await supported());

  @override
  Future<bool> takesFormat(String gamma) async {
    final types = await _types();
    return gamma == 'hlg' ? types.contains('hlg') : types.any((type) => type != 'hlg');
  }
}

/// HDR on this machine, one model for every platform: whether the display
/// shows HDR, whether the film's picture is HDR on screen now, whether it
/// could be, and the HDR setting and its brightness. The player's HDR badge,
/// its HDR rows and the settings read only this; each platform only reports
/// facts to it ([HdrPlatform]).
class DisplayHdr {
  DisplayHdr._();

  static HdrPlatform? _platform;
  static HdrPlatform? _debugPlatform;

  /// What [_platform] was picked for: picked again when that changes, which
  /// only a test does (debugDefaultTargetPlatformOverride).
  static TargetPlatform? _pickedFor;

  /// The platform's facts, as this device has them.
  static HdrPlatform get platform {
    final debug = _debugPlatform;
    if (debug != null) return debug;
    if (_platform == null || _pickedFor != defaultTargetPlatform) {
      _platform = HdrPlatform.forThisDevice();
      _pickedFor = defaultTargetPlatform;
      _supported = null;
    }
    return _platform!;
  }

  /// Uses [platform] instead of this device's, for a test; null goes back.
  @visibleForTesting
  static void debugUsePlatform(HdrPlatform? platform) {
    _debugPlatform = platform;
    _supported = null;
    _reportsPicture = false;
    _browse = null;
    debugShow();
  }

  static Future<bool>? _supported;

  /// Whether the picture is in HDR right now: the player's output is, and
  /// where the platform can tell ([HdrPlatform.reportsPicture]) the screen
  /// shows it so. The player's HDR badge and its HDR brightness row show
  /// this. Only a [PlayerHdr] and the platform set it.
  static ValueListenable<bool> get active => _active;
  static final _active = ValueNotifier(false);

  /// Whether the film playing is HDR and could be in HDR: the platform
  /// supports it and the window's display shows HDR. True whenever [active]
  /// is - what is on can be switched off - and also while [enabled] keeps
  /// the film in SDR. The player's HDR switch shows while this is true. Only
  /// a [PlayerHdr] sets it.
  static ValueListenable<bool> get available => _available;
  static final _available = ValueNotifier(false);

  /// What the player reported last: its output in HDR.
  static bool _reportedOn = false;

  /// What the platform says of the picture on screen (see [active]).
  static bool _picture = false;
  static bool _reportsPicture = false;

  static void _showActive() => _active.value = _reportedOn && (!_reportsPicture || _picture);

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
    _reportedOn = on;
    _showActive();
    _available.value = switchable && hdr;
    if (!hdr) _shown = null;
  }

  /// Shows [active] and [available] as given, for a test of what shows them.
  @visibleForTesting
  static void debugShow({bool active = false, bool available = false}) {
    _shown = null;
    _windowHolder = null;
    _reportedOn = active;
    _picture = active;
    _showActive();
    _available.value = available;
  }

  /// Whether HDR films go to HDR at all (the HDR setting). Off, they are
  /// tone-mapped to SDR as on a display without HDR, and the window stays
  /// SDR. The player follows a change at once.
  static final ValueNotifier<bool> enabled = ValueNotifier(true);

  /// Where an HDR film's paper white is drawn, in nits (the HDR brightness
  /// setting). 203 is as mastered.
  static final ValueNotifier<double> paperWhiteNits = ValueNotifier(203);

  /// Whether the window's display shows HDR, as last heard: updated by
  /// [displayHdr] and whenever the window moves to another display or its
  /// display goes in or out of HDR.
  static final ValueNotifier<bool> display = ValueNotifier(false);

  /// The window's display's name, as last heard; null where the platform
  /// gives none.
  static final ValueNotifier<String?> displayName = ValueNotifier(null);

  /// How many times brighter than its SDR white the window's display can go
  /// at most, as last heard; null where the platform does not say.
  static final ValueNotifier<double?> headroom = ValueNotifier(null);

  static void _heardDisplay(HdrDisplayState state) {
    headroom.value = state.headroom;
    display.value = state.hdr;
    displayName.value = state.name;
  }

  /// Whether this platform may have an HDR switch at all, answered at once.
  static bool get mayOffer => platform.mayOffer;

  /// Whether the HDR brightness setting does something here.
  static bool get brightens => platform.brightens;

  /// Whether the app can show HDR video here, with a switch for it.
  static Future<bool> supported() => _supported ??= _query();

  static Future<bool> _query() async {
    final platform = DisplayHdr.platform;
    platform.listen(
      onDisplay: _heardDisplay,
      onPicture: (hdr) {
        _picture = hdr;
        _showActive();
      },
    );
    final supported = await platform.supported();
    if (supported) {
      _reportsPicture = await platform.reportsPicture();
      _showActive();
    }
    return supported;
  }

  /// Whether the display showing the window shows HDR right now. An HDR
  /// picture on a display that does not - an SDR monitor, Windows' HDR
  /// switch off - is clipped at SDR white, so HDR video then stays in SDR,
  /// where the player tone-maps its highlights instead, until [display]
  /// says otherwise.
  static Future<bool> displayHdr() async {
    if (!await supported()) return false;
    final state = await platform.display();
    _heardDisplay(state);
    return state.hdr;
  }

  /// Whether the screen takes a picture coded in [gamma] as it is (see
  /// [HdrPlatform.takesFormat]).
  static Future<bool> takesFormat(String gamma) => platform.takesFormat(gamma);

  static bool? _browse;

  /// Whether the window composites in HDR (half-float frames) while no HDR
  /// video shows, too, as it does while one does. It looks a little better -
  /// gradients are dithered from float - and costs 70 to 120 MB of the
  /// graphics card's memory, so low memory mode turns it off.
  ///
  /// Only ever on a display in HDR: the runner follows the window to other
  /// displays and Windows' HDR switch, and keeps 8-bit frames everywhere
  /// else whatever this asks. Nothing where the platform has no such frames.
  ///
  /// A wish the runner failed to take is asked again at the next call.
  static Future<void> setBrowse(bool enabled) async {
    if (_browse == enabled) return;
    if (!await supported()) {
      _browse = enabled;
      return;
    }
    try {
      await platform.setBrowse(enabled);
      _browse = enabled;
    } on PlatformException catch (error) {
      _browse = null;
      log('HDR: browsing frames not set: $error');
    }
  }

  /// Switches the window before the next frame, for [player]. Returns
  /// whether the platform took the request; taking the window out of HDR
  /// that another player put in does nothing and counts as done.
  static Future<bool> _setWindowHdr(PlayerHdr player, bool enabled) async {
    final holder = _windowHolder;
    if (!enabled && holder != null && !identical(holder, player)) return true;
    // Claimed before the call goes out: a holder switching off right after
    // must already see it is not the holder any more.
    _windowHolder = enabled ? player : null;
    final taken = await supported() && await platform.setWindowHdr(enabled);
    if (!taken && identical(_windowHolder, enabled ? player : null)) _windowHolder = holder;
    return taken;
  }
}

/// What a player's video output does for HDR: media_kit's texture on
/// Windows (an scRGB texture for the window's HDR swap chain), mpv's own
/// swapchain in the macOS layer (the film's colour space; see
/// MpvColourSpaceHdrOutput). How each one brightens the picture is its own.
abstract class HdrVideoOutput {
  /// Switches the output to HDR or back to SDR, where HDR video is
  /// tone-mapped. Returns whether the output is now in the mode asked for.
  Future<bool> setHdr(bool enabled);

  /// Where an HDR film's paper white is drawn, in nits; kept while SDR.
  Future<void> setHdrPaperWhite(double nits);

  /// Whether the output shows a file that is not HDR as SDR while in HDR:
  /// it follows the film's own colour space, so an SDR file, or none, needs
  /// no switch back, and the next HDR film none to HDR.
  bool get followsContent => false;
}

/// One player's HDR, and the one place that decides it: an HDR film on a
/// display that shows HDR, with the HDR setting on, puts the window and the
/// player's output in HDR; anything else takes both back to SDR, also when
/// the window moves to another display mid-film, the display's HDR goes on
/// or off, or the setting changes. With the setting off the film takes the
/// same way as on a display without HDR: tone-mapped to SDR.
///
/// What it knows is what is so - whether the window and the output are in
/// HDR - not what it last asked for, so a switch that was refused or failed
/// is tried again at the next change, and what it reports to [DisplayHdr]
/// is the truth after every attempt, whatever went wrong on the way.
class PlayerHdr {
  /// [output]: the player's video output, null while it has none. [inLayer]:
  /// whether the decoder hands the picture straight to the screen (a
  /// television's layer), which carries HDR by itself; see [followLayer].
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
    DisplayHdr.display.addListener(_follow);
    DisplayHdr.enabled.addListener(_follow);
    DisplayHdr.paperWhiteNits.addListener(_onPaperWhite);
  }

  void detach() {
    DisplayHdr.display.removeListener(_follow);
    DisplayHdr.enabled.removeListener(_follow);
    DisplayHdr.paperWhiteNits.removeListener(_onPaperWhite);
  }

  /// The player has a new video output (a new mpv context): in SDR unless
  /// [startsInHdr] (an output that follows the film's colour space, see
  /// [HdrVideoOutput.followsContent]), and what the next file is is not
  /// known yet. The old output went with its context; the window keeps its
  /// mode until the next [update].
  void outputReplaced({bool startsInHdr = false}) {
    _outputHdr = startsInHdr;
    content = false;
  }

  /// Between [expect] and what the file turns out to be ([update]).
  bool _expecting = false;

  /// The display or the HDR setting changed. Not while a file is [expect]ed:
  /// it has not reported yet, and would count as SDR.
  void _follow() {
    if (!_expecting) update();
  }

  /// The next file is said to be HDR, or not ([hdr]), before it opens: the
  /// output is put that way now, while no picture is up to be interrupted.
  /// What the file then turns out to be still decides ([update]).
  Future<void> expect(bool hdr) {
    _expecting = true;
    return _switches = _switches
        .then((_) async {
          final pending = _output();
          if (pending == null) return;
          final wanted = hdr && DisplayHdr.enabled.value && await DisplayHdr.displayHdr();
          if (await (await pending).setHdr(wanted)) outputReplaced(startsInHdr: wanted);
        })
        .catchError((Object error) => log('HDR: not set ahead of the file: $error'));
  }

  /// The file is done with: the window and the output go back to SDR, if
  /// this player had them in HDR.
  void stop() {
    _expecting = false;
    content = false;
    if (_inLayer()) {
      DisplayHdr._report(this, on: false, possible: false, switchable: false);
    } else {
      update();
    }
  }

  /// A picture the decoder hands to the screen in its own layer (a
  /// television's) reaches it in HDR by itself - the layer carries the
  /// stream's colour space - when the screen takes the film's format
  /// ([gamma]). Nothing to switch: only the badge to light.
  Future<void> followLayer(String gamma) async {
    final onScreen = content && await DisplayHdr.takesFormat(gamma);
    DisplayHdr._report(this, on: onScreen, possible: false, switchable: false);
  }

  /// Brings the window and the output in line with the file, the display and
  /// the HDR setting. A file that has not reported yet changes nothing, so
  /// going from one HDR episode to the next does not flicker through SDR.
  void update() {
    _expecting = false;
    if (_inLayer()) return;
    _switches = _switches
        .then((_) async {
          var possible = false;
          try {
            final output = _output();
            possible = content && output != null && await DisplayHdr.displayHdr();
            final wanted = possible && DisplayHdr.enabled.value;
            if (content && !wanted && !_windowHdr) {
              log(
                possible
                    ? 'HDR: switched off in the settings; tone-mapped to SDR'
                    : 'HDR: HDR video on a display that does not show HDR; staying SDR',
              );
            }
            if (wanted) {
              await _on(output);
            } else if (!content && (_windowHdr || _outputHdr) && await _followsContent(output)) {
              // No HDR film: an output that follows the film's colour space
              // shows it as SDR by itself. Only the window is let go, so the
              // next HDR film goes through the whole of [_on] again.
              await _releaseWindow();
            } else {
              await _off();
            }
          } finally {
            DisplayHdr._report(this, on: content && _windowHdr && _outputHdr, possible: possible, switchable: true);
          }
        })
        .catchError((Object error) => log('HDR: switch failed: $error'));
  }

  static Future<bool> _followsContent(Future<HdrVideoOutput>? pending) async =>
      pending != null && (await pending).followsContent;

  Future<void> _on(Future<HdrVideoOutput> pending) async {
    if (_windowHdr && _outputHdr) return;
    if (!await DisplayHdr.supported()) return;
    final output = await pending;
    await output.setHdrPaperWhite(DisplayHdr.paperWhiteNits.value);
    // The window first: an HDR texture in an SDR window would clip.
    if (!_windowHdr) {
      if (!await DisplayHdr._setWindowHdr(this, true)) return;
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
      await _releaseWindow();
    }
    log('HDR: output off');
  }

  Future<void> _releaseWindow() async {
    if (!_windowHdr) return;
    _windowHdr = false;
    await DisplayHdr._setWindowHdr(this, false);
  }

  /// The HDR brightness setting changed: the output keeps the level while
  /// SDR and applies it at once while HDR.
  void _onPaperWhite() {
    final pending = _output();
    if (pending == null) return;
    unawaited(
      pending
          .then((output) => output.setHdrPaperWhite(DisplayHdr.paperWhiteNits.value))
          .catchError((Object error) => log('HDR: brightness not set: $error')),
    );
  }
}
