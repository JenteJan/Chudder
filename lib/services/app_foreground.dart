import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:logging/logging.dart';

final _log = Logger('AppForeground');

/// Brings the app on a television to the front when something is sent to it
/// while another app is on the screen: the sound started, with the picture
/// behind whatever was there.
///
/// Android lets an app do that only with "Display over other apps", which the
/// person gives once on a page of the system's ([openPermission]).
abstract final class AppForeground {
  static const channel = MethodChannel('uk.jentejan.chudder/foreground');

  /// How long a playback waits for the app to be on the screen. The picture's
  /// surface is made there; past this it starts anyway, as it did before.
  static const wait = Duration(seconds: 3);

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool get _inFront => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  static Future<bool> permitted() async => await _ask('permitted') ?? false;

  /// The system's page for the permission. False when it has none.
  static Future<bool> openPermission() async => await _ask('openPermission') ?? false;

  /// Comes to the front and returns once it is there. At once when it is there
  /// already, or may not.
  static Future<void> bring() async {
    if (!_android || _inFront) return;
    final front = Completer<void>();
    final listener = AppLifecycleListener(
      onResume: () {
        if (!front.isCompleted) front.complete();
      },
    );
    try {
      if (await _ask('bring') != true) {
        _log.info('Stays behind: not allowed to come to the front');
        return;
      }
      if (_inFront) return;
      await front.future.timeout(wait, onTimeout: () => _log.info('Asked to come to the front, not there yet'));
    } finally {
      listener.dispose();
    }
  }

  static Future<bool?> _ask(String method) async {
    if (!_android) return null;
    try {
      return await channel.invokeMethod<bool>(method);
    } on PlatformException catch (error) {
      _log.warning('$method: ${error.message}');
    } on MissingPluginException {
      _log.info('$method: not on this device');
    }
    return null;
  }
}
