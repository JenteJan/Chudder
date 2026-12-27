import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

final _log = Logger('Cast.hold');

const defaultSkipBack = Duration(seconds: 10);
const defaultSkipForward = Duration(seconds: 30);

/// The media notification. With [keepOnPause] it stays in the foreground, and
/// the app with it, while paused. [skipBack] and [skipForward] are the numbers
/// an iPhone or a Mac puts on the skip buttons (see [SkipLabels]).
AudioServiceConfig mediaNotificationConfig({
  bool keepOnPause = false,
  Duration skipBack = defaultSkipBack,
  Duration skipForward = defaultSkipForward,
}) => AudioServiceConfig(
      androidNotificationChannelId: 'uk.jentejan.chudder.channel.playback',
      androidNotificationChannelName: 'Video playback',
      androidNotificationIcon: 'drawable/ic_notification',
      androidNotificationOngoing: !keepOnPause,
      androidStopForegroundOnPause: !keepOnPause,
      rewindInterval: skipBack,
      fastForwardInterval: skipForward,
      androidNotificationChannelDescription: 'Playback',
      androidShowNotificationBadge: true,
    );

/// [config] as the platform takes it; the package does this only in its init.
AudioServiceConfigMessage _message(AudioServiceConfig config) => AudioServiceConfigMessage(
      androidNotificationChannelId: config.androidNotificationChannelId,
      androidNotificationChannelName: config.androidNotificationChannelName,
      androidNotificationIcon: config.androidNotificationIcon,
      androidNotificationOngoing: config.androidNotificationOngoing,
      androidStopForegroundOnPause: config.androidStopForegroundOnPause,
      rewindInterval: config.rewindInterval,
      fastForwardInterval: config.fastForwardInterval,
      androidNotificationChannelDescription: config.androidNotificationChannelDescription,
      androidShowNotificationBadge: config.androidShowNotificationBadge,
    );

/// The seconds an iPhone's lock screen and a Mac's Now Playing print on their
/// skip buttons: the person's own skip lengths, which is what a press does.
///
/// The system takes them as the buttons come up, so they are told before the
/// session is, for each video. Elsewhere the buttons have no numbers, and on
/// Linux the media session cannot be set up twice.
class SkipLabels {
  SkipLabels({Future<void> Function(ConfigureRequest)? configure})
    : _configure = configure ?? ((request) => AudioServicePlatform.instance.configure(request));

  final Future<void> Function(ConfigureRequest) _configure;
  (Duration, Duration) _shown = (defaultSkipBack, defaultSkipForward);

  void show({required Duration back, required Duration forward}) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS && defaultTargetPlatform != TargetPlatform.macOS) return;
    if (_shown == (back, forward)) return;
    _shown = (back, forward);
    final config = mediaNotificationConfig(skipBack: back, skipForward: forward);
    unawaited(
      _configure(ConfigureRequest(config: _message(config))).catchError((Object error) {
        _log.warning('Skip lengths not given to the media controls: $error');
      }),
    );
  }
}

/// Keeps an Android phone at work for as long as it casts.
///
/// The television gets its stream through this app, and the Cast connection
/// lives in it, but Android puts an app nobody looks at to sleep. While
/// something plays its notification keeps it awake; a pause gave that up, so
/// minutes into a paused film the phone was gone. A cast now keeps it through
/// a pause as well, for [pauseLimit]: one forgotten overnight must not empty
/// the battery. It also asks for the Wi-Fi to stay quick, which Android 14 and
/// up only grant while the screen is on.
///
/// From Android 16 on the system lets go of a paused service by itself after
/// ten minutes when that is for media alone; the manifest gives this one the
/// connected device as well.
class CastPhoneHold {
  CastPhoneHold({
    required this.endPause,
    this.pauseLimit = const Duration(hours: 1),
    bool? supported,
    Future<void> Function(ConfigureRequest)? configure,
    MethodChannel channel = const MethodChannel('uk.jentejan.chudder/cast_hold'),
  })  : _supported = supported ?? (!kIsWeb && Platform.isAndroid),
        _configure = configure ?? AudioServicePlatform.instance.configure,
        _channel = channel;

  /// Tells the media session of the pause anew, so a notification that stayed
  /// for it lets go.
  final void Function() endPause;
  final Duration pauseLimit;
  final bool _supported;
  final Future<void> Function(ConfigureRequest) _configure;
  final MethodChannel _channel;

  bool _held = false;
  Timer? _pauseEnd;
  Future<void> _last = Future.value();

  bool get held => _held;

  /// What the player does now, and whether the television [needsPhone] for the
  /// film: one that has it from the server may do without through a pause.
  void update({required bool casting, required bool playing, bool needsPhone = true}) {
    if (!_supported) return;
    if (!casting) {
      _pauseEnd?.cancel();
      _pauseEnd = null;
      _hold(false);
    } else if (playing) {
      _pauseEnd?.cancel();
      _pauseEnd = null;
      _hold(true);
    } else if (_held && !needsPhone) {
      _letSleep();
    } else if (_held) {
      _pauseEnd ??= Timer(pauseLimit, () {
        _log.info('Paused for ${pauseLimit.inMinutes} minutes: this phone may sleep again');
        _letSleep();
      });
    }
  }

  void _letSleep() {
    _pauseEnd?.cancel();
    _pauseEnd = null;
    _hold(false);
    unawaited(_last.then((_) => endPause()));
  }

  void _hold(bool hold) {
    if (hold == _held) return;
    _held = hold;
    _last = _last.then((_) async {
      try {
        await _configure(ConfigureRequest(config: _message(mediaNotificationConfig(keepOnPause: hold))));
        await _channel.invokeMethod<void>(hold ? 'hold' : 'release');
        _log.info(hold ? 'Kept awake for the cast' : 'No longer kept awake');
      } catch (error) {
        _log.warning('Could not ${hold ? 'keep this phone awake' : 'let this phone sleep'}: $error');
      }
    });
  }
}
