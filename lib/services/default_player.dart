import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/services/external_open.dart';

final _log = Logger('DefaultPlayer');

/// How a platform lets an app become the one that opens video files.
enum DefaultPlayerWay {
  /// Windows: only the user may choose, in Settings > Default apps. The app
  /// lists itself for the video types (the installer does, or a portable
  /// copy for the user's account) and opens that page.
  systemSettings,

  /// macOS: the app may set itself for the movie types, and the Finder's Get
  /// Info > Change All does the same by hand.
  setDirectly,

  /// Android: chosen from the "Open with" sheet, with Always; the app can
  /// only open the default-apps page and say how.
  chooser,
}

/// Where Chudder stands as the system's video player.
@immutable
class DefaultPlayerStatus {
  const DefaultPlayerStatus({this.listed = true, this.canList = false, this.canUnlist = false, this.isDefault});

  /// Windows: whether this copy is among the apps for video files.
  final bool listed;

  /// Windows: this copy can list itself for the user's account (a copy
  /// started from a zip, or one the installer did not list).
  final bool canList;

  /// Windows: the account's listing is this copy's, made from the app, and
  /// no installer will take it away.
  final bool canUnlist;

  /// macOS: whether Chudder opens every movie type it asks for; null where
  /// the system does not say.
  final bool? isDefault;

  static DefaultPlayerStatus fromHost(Object? raw) {
    if (raw is! Map) return const DefaultPlayerStatus();
    return DefaultPlayerStatus(
      listed: raw['listed'] != false,
      canList: raw['canList'] == true,
      canUnlist: raw['canUnlist'] == true,
      isDefault: raw['isDefault'] as bool?,
    );
  }
}

/// The host's side of [DefaultPlayerWay], on the external-open channel.
class DefaultPlayer {
  const DefaultPlayer();

  /// What this device allows; null where there is nothing to offer: the
  /// web, iOS (no default players), Linux (each desktop its own), and a
  /// television, which opens no files.
  static DefaultPlayerWay? get way {
    if (kIsWeb || leanBackMode) return null;
    return switch (defaultTargetPlatform) {
      TargetPlatform.windows => DefaultPlayerWay.systemSettings,
      TargetPlatform.macOS => DefaultPlayerWay.setDirectly,
      TargetPlatform.android => DefaultPlayerWay.chooser,
      _ => null,
    };
  }

  MethodChannel get _channel => ExternalOpenChannel.channel;

  Future<DefaultPlayerStatus> status() async {
    try {
      return DefaultPlayerStatus.fromHost(await _channel.invokeMethod<Object?>('defaultPlayerStatus'));
    } catch (error) {
      _log.info('No default player status: $error');
      return const DefaultPlayerStatus();
    }
  }

  /// Windows: lists this copy for the video types, for the user's account.
  Future<bool> list() => _ask('listForVideo');

  /// Windows: takes this copy's listing away again.
  Future<bool> unlist() => _ask('unlistForVideo');

  /// Opens the system's default apps page, at Chudder where it can.
  Future<bool> openSystemSettings() => _ask('openDefaultApps');

  /// macOS: makes Chudder the app for the movie types.
  Future<bool> makeDefault() => _ask('makeDefault');

  Future<bool> _ask(String method) async {
    try {
      return await _channel.invokeMethod<bool>(method) ?? false;
    } catch (error) {
      _log.warning('$method failed: $error');
      return false;
    }
  }
}

final defaultPlayerProvider = Provider<DefaultPlayer>((ref) => const DefaultPlayer());
