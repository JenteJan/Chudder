import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart'
    show Locale, AppLifecycleState, ImageProvider, WidgetsBinding, WidgetsBindingObserver;
import 'package:flutter_chrome_cast/flutter_chrome_cast.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:logging/logging.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:uuid/uuid.dart';

import 'package:chudder/providers/subtitles/local_subtitles_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_corrected_copy.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/tv_playback_model.dart';
import 'package:chudder/models/subtitles/subtitle_text_tools.dart';
import 'package:chudder/profiles/cast_devices.dart';
import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/profiles/cast_subtitle_plan.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/cast_subtitles_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/remote_control/server_session_link.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/device_formats_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/subtitle_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/track_selection.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/video_player/components/cast_still.dart';
import 'package:chudder/services/battery_optimization.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/util/local_network_permission.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/wrappers/players/airplay_output.dart';
import 'package:chudder/wrappers/players/airplay_video_player.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/cast/airplay_receiver.dart';
import 'package:chudder/wrappers/players/cast/cast_media_link.dart';
import 'package:chudder/wrappers/players/cast/cast_media_link_sdk.dart';
import 'package:chudder/wrappers/players/cast/cast_media_player.dart';
import 'package:chudder/wrappers/players/cast/direct_stream.dart';
import 'package:chudder/wrappers/players/cast/desktop/castv2_channel.dart';
import 'package:chudder/wrappers/players/cast/matroska_start.dart';
import 'package:chudder/wrappers/players/cast/handed_out_conversions.dart';
import 'package:chudder/wrappers/players/cast/receiver_refusals.dart';
import 'package:chudder/wrappers/players/cast/remote_stream.dart';
import 'package:chudder/wrappers/players/cast/cast_queue.dart';
import 'package:chudder/wrappers/players/cast/cast_session_start.dart';
import 'package:chudder/wrappers/players/cast/desktop/cast_mdns_discovery.dart';
import 'package:chudder/wrappers/players/cast/desktop/desktop_cast_player.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_cast_protocol.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_receiver_player.dart';
import 'package:chudder/wrappers/players/cast/web/cast_web.dart';
import 'package:chudder/wrappers/players/dlna_discovery.dart';
import 'package:chudder/wrappers/players/dlna_player.dart';
import 'package:chudder/wrappers/players/jellyfin_cast_channel.dart';
import 'package:chudder/wrappers/players/jellyfin_cast_player.dart';
import 'package:chudder/wrappers/players/jellyfin_session_player.dart';
import 'package:chudder/wrappers/players/jellyfin_session_target.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

/// Platforms with a native Google Cast SDK wired up (`flutter_chrome_cast`).
bool get _chromecastSupported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

/// Desktop has no first-party Cast SDK, so Chromecasts are found by our own mDNS
/// scan and driven over our own CASTV2 client ([DesktopJellyfinCastPlayer]).
/// The receiver can't tell the difference — it's the same wire protocol the
/// mobile SDK speaks.
bool get _desktopCastSupported => !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

/// A Chromecast the server lists as playing something of the user [userId]'s,
/// if there is one - its name and what it plays: the Jellyfin receiver signs
/// in as the client "Chromecast", under the name the sender gave it.
@visibleForTesting
({String device, String? item})? runningCastOf(
  List<SessionInfoDto> sessions, {
  required String userId,
  required String? ownDeviceId,
}) {
  final session = sessions.firstWhereOrNull(
    (session) =>
        session.$Client == 'Chromecast' &&
        session.userId == userId &&
        session.deviceId != ownDeviceId &&
        session.nowPlayingItem != null &&
        (session.deviceName?.isNotEmpty ?? false),
  );
  if (session == null) return null;
  return (device: session.deviceName!, item: session.nowPlayingItem?.id);
}

/// Whether DLNA discovery can run at all. Web has no raw UDP/SSDP; every other
/// platform we ship runs the same pure-Dart discovery code.
bool get _dlnaSupported => !kIsWeb;

/// Whether to offer video AirPlay (an `AVPlayer`-backed player routed out by the
/// OS). iOS + macOS — both register a native `AVRoutePickerView`.
bool get _airPlaySupported => !kIsWeb && (Platform.isIOS || Platform.isMacOS);

/// The search for what takes AirPlay on this network.
@visibleForTesting
final airPlayReceiversProvider = Provider<Future<List<AirPlayReceiver>> Function()>((ref) => findAirPlayReceivers);

/// The player behind an AirPlay cast.
@visibleForTesting
final airPlayOutputProvider = Provider<AirPlayOutput Function()>((ref) => AirPlayOutput.new);

/// Key of the desktop cast session remembered for rejoining after a restart.
const _desktopSessionKey = 'castDesktopSession';

enum CastConnectionStatus { idle, connecting, connected, disconnecting, error }

class CastState {
  final List<RemoteDevice> devices;
  final bool discovering;
  final CastConnectionStatus status;
  final String? connectedDeviceName;
  final String? connectedDeviceId;

  /// Whether the connected device can be left playing on its own (the picker
  /// then offers to disconnect without stopping it).
  final bool canLeavePlaying;

  /// Connecting waits for a television to be picked in the system's AirPlay
  /// list.
  final bool choosingTelevision;

  /// How the connected device gets what it plays; null while not known.
  final RemoteFeed? feed;
  final String? error;

  const CastState({
    this.devices = const [],
    this.discovering = false,
    this.status = CastConnectionStatus.idle,
    this.connectedDeviceName,
    this.connectedDeviceId,
    this.canLeavePlaying = false,
    this.choosingTelevision = false,
    this.feed,
    this.error,
  });

  bool get isConnected => status == CastConnectionStatus.connected;

  CastState copyWith({
    List<RemoteDevice>? devices,
    bool? discovering,
    CastConnectionStatus? status,
    String? connectedDeviceName,
    String? connectedDeviceId,
    bool? canLeavePlaying,
    bool? choosingTelevision,
    RemoteFeed? feed,
    String? error,
  }) {
    return CastState(
      devices: devices ?? this.devices,
      discovering: discovering ?? this.discovering,
      status: status ?? this.status,
      connectedDeviceName: connectedDeviceName ?? this.connectedDeviceName,
      connectedDeviceId: connectedDeviceId ?? this.connectedDeviceId,
      canLeavePlaying: canLeavePlaying ?? this.canLeavePlaying,
      choosingTelevision:
          (choosingTelevision ?? this.choosingTelevision) &&
          (status ?? this.status) == CastConnectionStatus.connecting,
      feed: (status ?? this.status) == CastConnectionStatus.connected ? feed ?? this.feed : null,
      error: error,
    );
  }
}

/// The Chromecast receiver apps the server offers (Jellyfin's stable and
/// unstable builds, or ones its admin added), for the receiver setting.
final castReceiverApplicationsProvider = FutureProvider.autoDispose<List<CastReceiverApplication>>((ref) async {
  final response = await ref.read(jellyApiProvider).systemInfoGet();
  final receivers = response.body?.castReceiverApplications ?? const [];
  return receivers.where((receiver) => (receiver.id ?? '').isNotEmpty).toList();
});

/// The receiver app to launch on a Chromecast, of two kinds:
///
/// - Google's own ([googleReceiverAppId]), with "original files" picked: it
///   runs on every Chromecast and plays the file as it is, which this app
///   hands it and reports for (see [CastMediaPlayer]).
/// - Jellyfin's: it plays the item from the server by itself and plays on
///   when this app goes away, but has the server encode much of what it is
///   given. The one picked in the user's Jellyfin settings (shared with
///   jellyfin-web; the server always resolves it to one it offers), else the
///   stable build.
final castReceiverAppIdProvider = Provider<String>((ref) {
  if (SettingFields.castOriginalFiles.appliesHere &&
      ref.watch(clientSettingsProvider.select((settings) => settings.castOriginalFiles))) {
    return googleReceiverAppId;
  }
  final picked = ref.watch(userProvider.select((user) => user?.userConfiguration?.castReceiverId));
  return (picked == null || picked.isEmpty) ? jellyfinReceiverAppId : picked;
});

/// Those of [devices] that take a connection at their address.
@visibleForTesting
Future<List<T>> stillReachable<T>(Iterable<T> devices, (String, int) Function(T device) address) async {
  final asked = [
    for (final device in devices)
      () async {
        final (host, port) = address(device);
        try {
          (await Socket.connect(host, port, timeout: const Duration(milliseconds: 1500))).destroy();
          return true;
        } catch (_) {
          return false;
        }
      }(),
  ];
  final answers = await Future.wait(asked);
  return [
    for (final (index, device) in devices.indexed)
      if (answers[index]) device,
  ];
}

final _log = Logger('Cast');

final castProvider = StateNotifierProvider<CastNotifier, CastState>((ref) => CastNotifier(ref));

/// What can be done to the volume of what plays, here or on the device cast
/// to. The playback wrapper's answer, the one its volume keys and commands go
/// by.
final volumeControlProvider = Provider<RemoteVolumeControl>((ref) {
  final control = ref.watch(videoPlayerProvider).volumeControlListenable;
  control.addListener(ref.invalidateSelf);
  ref.onDispose(() => control.removeListener(ref.invalidateSelf));
  return control.value;
});

/// Nothing can: a cast device whose volume is fixed, or surround sound that
/// goes to the TV or receiver as it is. Every volume control hides.
final volumeFixedProvider = Provider<bool>((ref) => ref.watch(volumeControlProvider) == RemoteVolumeControl.fixed);

class CastNotifier extends StateNotifier<CastState> with WidgetsBindingObserver {
  CastNotifier(this.ref) : super(const CastState()) {
    WidgetsBinding.instance.addObserver(this);
  }

  final Ref ref;

  /// Dart timers freeze while Android caches/freezes the process, so on
  /// return to the foreground the receiver's state is requested fresh instead
  /// of trusting whatever the app believed when it was frozen.
  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycleState) {
    if (lifecycleState == AppLifecycleState.paused) {
      _away = _unseen = true;
      _backSoon?.cancel();
    }
    if (lifecycleState != AppLifecycleState.resumed) return;
    _unseen = false;
    _owedWord?.call();
    _owedWord = null;
    // What was lost meanwhile shows in the first moments back.
    _backSoon?.cancel();
    _backSoon = Timer(const Duration(seconds: 30), () => _away = false);
    final player = _activeReceiverPlayer;
    if (player == null || !state.isConnected) {
      // Back in the app with nothing cast: a cast of ours playing in the house
      // since is joined (see [autoJoinRunningCast]).
      unawaited(autoJoinRunningCast());
      return;
    }
    _log.info('App resumed while casting — requesting fresh receiver state');
    unawaited(player.onConnectionResumed());
  }

  bool _castInitialized = false;

  /// Completed by [cancelConnect] to stop waiting on the connect in flight.
  Completer<void>? _connectCancel;

  /// The player of the AirPlay cast that runs or is being set up.
  AirPlayVideoPlayer? _airPlayer;

  /// What was found on the network that takes AirPlay.
  List<AirPlayReceiver> _airPlayReceivers = const [];
  Future<void>? _airPlayScan;

  /// The kind of the currently-connected device, so the native Cast
  /// session listener only tears down for an actual Chromecast session (not
  /// while connected to DLNA/AirPlay).
  RemoteDeviceKind? _activeKind;

  /// The active Jellyfin-receiver player (native/desktop/web Chromecast), so
  /// the app-lifecycle hook can ask it to resync when the app comes back to
  /// the foreground.
  JellyfinReceiverPlayer? _activeReceiverPlayer;
  StreamSubscription<GoogleCastSession?>? _castSessionSub;
  StreamSubscription<List<GoogleCastDevice>>? _castDevicesSub;

  /// Looks for what takes AirPlay on this network. One search at a time.
  Future<void> _findAirPlayReceivers() => _airPlayScan ??= () async {
        try {
          final found = await ref.read(airPlayReceiversProvider)();
          // An answer gets lost easily: what was there a moment ago is not
          // forgotten for one empty scan.
          _log.info('AirPlay on this network: ${found.isEmpty ? 'nothing' : found.join(', ')}');
          if (found.isEmpty || !mounted) return;
          _airPlayReceivers = found;
          _publishDevices();
        } catch (error) {
          _log.warning('Could not look for AirPlay devices: $error');
        } finally {
          _airPlayScan = null;
        }
      }();

  /// Bridge to the native side that opens the system AirPlay picker
  /// (`AVRoutePickerView`). It's the only way to present Apple's device sheet —
  /// there's no public programmatic API — so we trigger it from a hidden picker.
  static const _airplayChannel = MethodChannel('uk.jentejan.chudder/airplay');

  // Latest discovered devices per source, merged into the published list by
  // [_publishDevices]. Chromecast devices arrive live via `devicesStream` (so
  // they appear without a manual reload); DLNA renderers are filled by a scan.
  List<GoogleCastDevice> _castDevices = const [];
  List<CastDeviceInfo> _desktopCastDevices = const [];
  List<DlnaRenderer> _dlnaRenderers = const [];

  /// The account's other Jellyfin apps that take remote control, as the
  /// server listed them on the last scan.
  List<JellyfinSessionTarget> _sessionTargets = const [];

  /// Rebuilds [CastState.devices] from the current sources, in a stable order:
  /// AirPlay, web, Chromecast, DLNA (audio-only renderers only while playing
  /// music), then the account's other Jellyfin apps.
  void _publishDevices() {
    final audioPlayback = ref.read(playBackModel)?.isAudioPlayback ?? false;
    state = state.copyWith(devices: [
      if (_airPlaySupported) RemoteDevice.airplay(airplay: _airPlayReceivers),
      if (webCastAvailable()) RemoteDevice.webCast(),
      ..._castDevices.map(RemoteDevice.chromecast),
      ..._desktopCastDevices.map(RemoteDevice.desktopChromecast),
      ..._dlnaRenderers.where((r) => r.supportsVideo || audioPlayback).map(RemoteDevice.dlna),
      ..._sessionTargets.map(RemoteDevice.jellyfinSession),
    ]);
  }

  /// Asks the server for the account's other Jellyfin apps that take remote
  /// control - one request, made with each scan. They need no network of
  /// their own: the server carries the commands, so a phone on mobile data
  /// controls the PC at home.
  Future<void> _findSessionTargets() async {
    final user = ref.read(userProvider);
    if (user == null) return;
    try {
      final sessions = (await ref.read(jellyApiProvider).api.sessionsGet(
                controllableByUserId: user.id,
                // Not the apps that were closed long ago and that the server
                // still remembers.
                activeWithinSeconds: 960,
              ))
              .body ??
          const <SessionInfoDto>[];
      _sessionTargets = controllableSessionTargets(
        sessions,
        ownDeviceId: user.credentials.serverDeviceId,
        audio: ref.read(playBackModel)?.isAudioPlayback ?? false,
      );
    } catch (error) {
      _log.fine('Could not ask the server for the other apps: $error');
      _sessionTargets = const [];
    }
    _publishDevices();
  }

  /// The receiver app id the native Cast SDK currently runs with.
  String? _sdkAppId;

  /// The receiver app to launch on a Chromecast now.
  String get _receiverAppId => ref.read(castReceiverAppIdProvider);

  /// Whether a Chromecast plays the item from the server by itself.
  bool get _useJellyfinReceiver => _receiverAppId != googleReceiverAppId;

  /// Initializes the native Cast SDK once, with the receiver the user picked,
  /// and moves an already running SDK over when the pick changed since.
  Future<void> _ensureCastInitialized([String? receiver]) async {
    if (!_chromecastSupported) return;
    final appId = receiver ?? _receiverAppId;
    if (_castInitialized) {
      // Not under a running cast: a new receiver id ends the session on it.
      // The next connect applies it.
      if (!state.isConnected) await _applyReceiverAppId(appId);
      return;
    }
    try {
      final GoogleCastOptions options;
      if (Platform.isIOS) {
        // iOS picks devices by discovery criteria (the receiver to launch is
        // implicit in the criteria), not by an explicit appId like Android.
        options = IOSGoogleCastOptions(
          GoogleCastDiscoveryCriteriaInitialize.initWithApplicationID(appId),
        );
      } else {
        // Android builds its options natively (ChudderCastOptionsProvider)
        // from the id stored here, so the SDK has them even when it starts
        // before Dart does.
        await JellyfinCastChannel.instance.setReceiverAppId(appId);
        options = GoogleCastOptionsAndroid(appId: appId);
      }
      await GoogleCastContext.instance.setSharedInstanceWithOptions(options);
      _castInitialized = true;
      _sdkAppId = appId;

      // iOS only: detect a native Chromecast session ending outside the app and
      // restore local playback (#10). Android instead gets granular session
      // lifecycle events from its native SessionManagerListener (see
      // JellyfinCastPlayer.onInit) — there, a `disconnected` connection state
      // can also mean a *suspended* session the SDK is about to auto-resume
      // (the plugin maps both to the same value), so tearing down on it would
      // kill a healthy cast after any transient network drop.
      if (Platform.isIOS) {
        _castSessionSub ??= GoogleCastSessionManager.instance.currentSessionStream.listen((session) {
          final connectionState = session?.connectionState;
          final ended = session == null || connectionState == GoogleCastConnectState.disconnected;
          if (ended && _activeKind == RemoteDeviceKind.chromecast) {
            handleExternalCastEnd();
          }
        });
      }

      // Chromecast devices arrive asynchronously and keep changing — publish
      // them live so they appear without the user hitting reload (#4).
      _castDevicesSub ??= GoogleCastDiscoveryManager.instance.devicesStream.listen((devices) {
        _castDevices = devices;
        _publishDevices();
      });
    } catch (error, stack) {
      _log.warning('Failed to initialize Cast SDK', error, stack);
    }
  }

  /// Moves the running Cast SDK to receiver [appId]. Android can do that on
  /// the spot; iOS reads it once per run of the app. Returns whether the SDK
  /// now uses it.
  Future<bool> _applyReceiverAppId(String appId) async {
    if (_sdkAppId == appId) return true;
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      if (await JellyfinCastChannel.instance.setReceiverAppId(appId)) {
        _log.info('Cast SDK moved to receiver $appId');
        _sdkAppId = appId;
        await untilQuiet(GoogleCastDiscoveryManager.instance.devicesStream);
        return true;
      }
    } catch (error) {
      _log.warning('Could not move the Cast SDK to receiver $appId: $error');
    }
    return false;
  }

  /// Whether a newly picked receiver is in use straight away. False only on
  /// iOS once the Cast SDK has started, where it takes a restart of the app.
  bool get receiverChangeNeedsRestart => !kIsWeb && Platform.isIOS && _castInitialized && _sdkAppId != _receiverAppId;

  /// Android gates LAN discovery behind runtime permissions, and both gates fail
  /// *silently* — mDNS (Chromecast) and SSDP (DLNA) return nothing rather than
  /// throwing — so we ask up front and surface a denial as a real error instead
  /// of an empty device list:
  ///
  /// - `NEARBY_WIFI_DEVICES` (Android 13+, targetSdk 33+) for the Wi-Fi scan the
  ///   Cast SDK runs while discovering. `flutter_chrome_cast` ships code to
  ///   request this but never wires it up, so it's on us.
  /// - `ACCESS_LOCAL_NETWORK` (Android 17+, targetSdk 37+) for raw
  ///   local-network sockets, via [LocalNetworkPermission] — the same grant the
  ///   app already needs to reach a server on the LAN.
  ///
  /// Returns false only when local-network access was actually denied; a denied
  /// nearby-Wi-Fi grant degrades discovery but doesn't block it outright.
  static bool _nearbyWifiGranted = false;

  Future<bool> _ensureDiscoveryPermissions() async {
    if (kIsWeb || !Platform.isAndroid) return true;

    // Asked once per run; a grant that is held does not need a platform
    // round trip before every scan.
    if (!_nearbyWifiGranted) {
      final nearby = await Permission.nearbyWifiDevices.request();
      _nearbyWifiGranted = nearby.isGranted;
      if (!nearby.isGranted) {
        _log.warning('NEARBY_WIFI_DEVICES not granted ($nearby) — Chromecast discovery may find nothing');
      }
    }

    return LocalNetworkPermission.ensure();
  }

  /// Scans for Chromecast receivers (native Cast SDK) and DLNA renderers (SSDP),
  /// publishing devices **incrementally** as they're found so the picker fills
  /// in immediately instead of waiting for the whole scan window (#6).
  Future<void> discover({Duration timeout = const Duration(seconds: 5)}) async {
    if (state.discovering) return;
    state = state.copyWith(discovering: true, error: null);
    // Show fixed entries + any Chromecasts already known immediately.
    _publishDevices();
    // What the last scan found stays on the list while this one runs, and
    // is dropped only once this scan has finished without finding it again.
    // Clearing at the start left the picker empty for the whole window every
    // time it was opened, for a television picked moments before.
    final previousRenderers = _dlnaRenderers;
    final freshDesktopIds = <String>{};

    // `copyWith` treats a null `error` as "clear it", so the failure has to be
    // carried out here and applied together with `discovering: false` — setting
    // it inside the catch would be wiped by the finally.
    String? failure;
    try {
      // The other apps come from the server, whatever the local network allows.
      final sessionScan = _findSessionTargets();
      if (!await _ensureDiscoveryPermissions()) {
        await sessionScan;
        failure = _l10n.castErrorPermission;
        return;
      }

      await _ensureCastInitialized();
      if (_chromecastSupported) {
        await GoogleCastDiscoveryManager.instance.startDiscovery();
        _pickerStartedSdkDiscovery = true;
      }

      if (_airPlaySupported) unawaited(_findAirPlayReceivers());

      // Desktop: our own mDNS scan, published incrementally like DLNA below.
      // Runs concurrently with the SSDP scan since the two don't interact.
      // The same physical Chromecast can arrive from both scans (mDNS id is
      // its TXT id, SSDP id is its UDN), so dedupe by host as well as id.
      void addDesktopCastDevice(CastDeviceInfo device) {
        freshDesktopIds.add(device.id);
        final known = _desktopCastDevices.where((existing) => existing.id == device.id || existing.host == device.host);
        if (known.isNotEmpty) {
          freshDesktopIds.addAll(known.map((existing) => existing.id));
          return;
        }
        _desktopCastDevices = [..._desktopCastDevices, device];
        _publishDevices();
      }

      final Future<void> desktopScan = _desktopCastSupported
          ? CastMdnsDiscovery.discover(
              timeout: timeout,
              onDevice: addDesktopCastDevice,
            )
          : Future<void>.value();

      final renderers = <DlnaRenderer>[];
      if (_dlnaSupported) {
        await DlnaDiscovery.discover(
          timeout: timeout,
          onRenderer: (renderer) {
            renderers.add(renderer);
            _dlnaRenderers = [
              ...renderers,
              ...previousRenderers.where((previous) => renderers.every((found) => found.id != previous.id)),
            ];
            _publishDevices();
          },
          // Chromecasts announce over SSDP (DIAL) too — the reliable desktop
          // discovery path when mDNS delivery is broken on the host (Windows
          // 5353 contention, e.g. adb).
          onCastDevice: _desktopCastSupported ? addDesktopCastDevice : null,
        );
      }

      await desktopScan;
      await sessionScan;
      // What this scan found, and what it missed but is there all the same: an
      // answer to a scan gets lost easily, and a television in use would go
      // from the list.
      if (_dlnaSupported) {
        final missed = previousRenderers.where((previous) => renderers.every((found) => found.id != previous.id));
        _dlnaRenderers = [
          ...renderers,
          ...await stillReachable(missed, (renderer) {
            final address = renderer.avTransportControlUrl;
            return (address.host, address.port);
          }),
        ];
      }
      final missed = _desktopCastDevices.where((device) => !freshDesktopIds.contains(device.id)).toList();
      final there = await stillReachable(missed, (device) => (device.host, device.port));
      _desktopCastDevices = [
        for (final device in _desktopCastDevices)
          if (freshDesktopIds.contains(device.id) || there.contains(device)) device,
      ];
      _publishDevices();
      _log.info('Discovery complete: ${state.devices.length} device(s)');
    } catch (error, stack) {
      _log.severe('Discovery failed', error, stack);
      failure = error.toString();
    } finally {
      state = state.copyWith(discovering: false, error: failure);
    }
  }

  /// Set while "Play on…" has the picker open: a connect is followed by a
  /// play of its own item there, so whatever the device already plays is not
  /// picked up (see [adoptRemotePlayback]).
  bool playFollowsConnect = false;

  /// The Chromecast cast to, while Jellyfin's receiver plays there and this
  /// device could feed it the original files instead; null otherwise.
  RemoteDevice? get couldPlayOriginals => _activeReceiverPlayer == null || !SettingFields.castOriginalFiles.appliesHere
      ? null
      : state.devices.firstWhereOrNull(
          (device) => device.kind == RemoteDeviceKind.chromecast && device.id == state.connectedDeviceId,
        );

  /// Has the Chromecast cast to play original files from here on, and what it
  /// plays now too, from where it is. When it can't be reached that way the
  /// choice is taken back.
  Future<void> playOriginals() async {
    final device = couldPlayOriginals;
    if (device == null) return;
    final settings = ref.read(clientSettingsProvider.notifier);
    final before = ref.read(clientSettingsProvider).castOriginalFiles;
    settings.setCastOriginalFiles(true);
    await connect(device);
    if (!mounted || state.isConnected) return;
    settings.setCastOriginalFiles(before);
  }

  /// Whether [device] can only be picked with something open to play: AirPlay,
  /// where the television is chosen for a film.
  bool needsFilmFirst(RemoteDevice device) =>
      device.kind == RemoteDeviceKind.airplay && ref.read(playBackModel) == null;

  /// Opens the system's AirPlay list (again): while the television is being
  /// chosen, or to move a running AirPlay cast to another one.
  Future<void> showTelevisions() async {
    final player = _airPlayer;
    if (player != null) await _presentAirPlayPicker(player);
  }

  /// A cast where Jellyfin's receiver has nothing the device plays: the server
  /// decides there what it converts to, and can pick what this device refuses.
  /// Google's receiver gets what this app picks, for as long as this cast lasts.
  @visibleForTesting
  Future<void> playAnotherWay(RemoteDevice device) async {
    if (!mounted || !state.isConnected || state.connectedDeviceId != device.id) return;
    _log.info('Nothing plays on "${device.name}" through the Jellyfin receiver: going on with the one from Google');
    final receiver = _receiverAppId;
    await connect(device, originals: true);
    await _rememberOnceItPlays(device, receiver);
  }

  /// Whether [device] would not play what is open through Jellyfin's receiver
  /// before, and did through Google's.
  @visibleForTesting
  bool refusedBefore(RemoteDevice device) =>
      device.kind == RemoteDeviceKind.chromecast &&
      _useJellyfinReceiver &&
      SettingFields.castOriginalFiles.appliesHere &&
      ref
          .read(clientSettingsProvider)
          .castNoWay
          .refuses(device.id, _receiverAppId, castKindOf(ref.read(playBackModel)?.mediaStreams));

  /// Only once the film does play the other way was it the film: a network or
  /// a server that is gone stops both.
  Future<void> _rememberOnceItPlays(RemoteDevice device, String receiver) async {
    final model = ref.read(playBackModel);
    final kind = castKindOf(model?.mediaStreams);
    if (kind == null) return;
    var plays = 0;
    for (var second = 0; second < 90 && plays < 5; second++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!mounted || !state.isConnected || state.connectedDeviceId != device.id) return;
      if (ref.read(playBackModel)?.item.id != model?.item.id) return;
      final now = ref.read(videoPlayerProvider).lastState;
      plays = now != null && now.playing && !now.buffering && !now.error ? plays + 1 : 0;
    }
    if (plays < 5) return;
    _log.info('"${device.name}" plays $kind through the receiver from Google: that one first from now on');
    ref
        .read(clientSettingsProvider.notifier)
        .update((settings) => settings.copyWith(castNoWay: settings.castNoWay.refusing(device.id, receiver, kind)));
  }

  /// The device last connected to: the list can have lost it since.
  RemoteDevice? _pickedDevice;

  /// Connects to [device] and hands the current playback off to it; with
  /// [originals] through Google's receiver, whatever the setting says.
  Future<void> connect(RemoteDevice device, {bool originals = false}) async {
    // Asked for again: whatever was left playing may be joined once more.
    _leftCast = null;
    if (state.status == CastConnectionStatus.connecting || state.status == CastConnectionStatus.disconnecting) {
      return;
    }
    // Switching away from AirPlay: the system owns the AirPlay route and there's
    // no public API to deselect it, so we'd end up routed to two targets at
    // once. Block it and tell the user to stop AirPlay first (the system picker
    // / Control Center), rather than silently fighting the OS.
    // Not on macOS, where the route belongs to our player and goes with it.
    if (Platform.isIOS &&
        _activeKind == RemoteDeviceKind.airplay &&
        device.kind != RemoteDeviceKind.airplay &&
        ref.read(videoPlayerProvider).isCasting) {
      state = state.copyWith(
        error: _l10n.castErrorStopAirplay(device.name),
      );
      return;
    }
    if (needsFilmFirst(device)) return;
    if (!originals && refusedBefore(device)) {
      _log.info('"${device.name}" did not play this kind through the Jellyfin receiver before: the one from Google');
      originals = true;
    }
    _pickedDevice = device;
    _log.info('Connecting to ${device.kind.name} device "${device.name}"');
    final cancel = Completer<void>();
    _connectCancel = cancel;
    state = state.copyWith(status: CastConnectionStatus.connecting, connectedDeviceName: device.name, error: null);
    try {
      await ref.read(videoPlayerProvider).holdForCastConnect(true);
      // Switching targets while already casting: tear down the active session
      // first so e.g. AirPlay is actually stopped before Chromecast starts.
      if (ref.read(videoPlayerProvider).isCasting) {
        _log.info('Already casting — stopping the current session before switching');
        // Don't resume on the phone between devices — that briefly bleeds audio
        // out of the speaker. Keep the local player paused; the new device picks
        // up from the same position.
        await ref.read(videoPlayerProvider).stopCasting(resumeLocal: false);
      }
      Future<BasePlayer> attempt() async {
        if (device.session != null) {
          // Another Jellyfin app: driven through the server, which reaches it
          // wherever it is.
          final player = JellyfinSessionPlayer(
            ServerSessionLink(ref, device.session!),
            device.session!,
            onSessionEnded: handleExternalCastEnd,
          );
          return player;
        } else if (kIsWeb && device.kind == RemoteDeviceKind.chromecast) {
          // Web: hand the current item to the Jellyfin receiver via the Cast Web
          // Sender (requestSession pops Chrome's device picker).
          final context = _buildJellyfinContext();
          if (context == null) throw StateError('No item or credentials available to cast');
          return await connectWebCast(context, appId: _receiverAppId, onSessionEnded: handleExternalCastEnd);
        } else if (device.desktopCast != null) {
          // Desktop: our own CASTV2 client launches (or joins) the Jellyfin
          // receiver and talks to it over the same custom namespace the mobile
          // SDK uses. Google's receiver takes the same connection.
          if (originals || !_useJellyfinReceiver) {
            // Nothing to rejoin later: what it plays comes through this app.
            final link = await _mediaLinkTo(device);
            _forgetDesktopSession();
            return _originalFilePlayer(link, device);
          }
          final context = _buildJellyfinContext();
          if (context == null) throw StateError('No item or credentials available to cast');
          final appId = _receiverAppId;
          void remember(String sessionId) => _rememberDesktopSession(device.desktopCast!, appId, sessionId);
          final desktop = await DesktopJellyfinCastPlayer.connect(
            device.desktopCast!,
            appId,
            context,
            onSessionEnded: handleExternalCastEnd,
            onSessionId: remember,
          );
          remember(desktop.sessionId);
          return desktop;
        } else if (device.kind == RemoteDeviceKind.chromecast) {
          if (!originals && _useJellyfinReceiver) {
            // The Jellyfin receiver plays the item itself. Make sure the SDK
            // launches the receiver the user picked.
            await _ensureCastInitialized();
            final context = _buildJellyfinContext();
            if (context == null) throw StateError('No item or credentials available to cast');
            return JellyfinCastPlayer.connect(device.cast!, context,
                onSessionEnded: handleExternalCastEnd, cancel: cancel.future);
          } else {
            return _originalFilePlayer(await _mediaLinkTo(device, cancel: cancel.future), device);
          }
        } else if (device.kind == RemoteDeviceKind.airplay) {
          // Swap to an AVPlayer-backed player fed a Jellyfin HLS stream (built
          // lazily per item); the user then routes it to the Apple TV via the
          // system AirPlay picker. Seed the tracks the client is using so the
          // cast starts with the same audio/subtitle selection.
          final current = ref.read(playBackModel);
          final player = await AirPlayVideoPlayer.connect(
            output: ref.read(airPlayOutputProvider)(),
            streamBuilder: await airplayStreams(device),
            ladder: _ladderFor(device),
            image: _currentItemImage(),
            onSessionEnded: handleExternalCastEnd,
            initialAudioStreamIndex: _audioIndex,
            initialSubtitleStreamIndex: serverSubtitleIndex(current?.mediaStreams?.defaultSubStreamIndex),
            initialMaxBitrate: castBitrateOf(current?.bitRateOptions),
          );
          _airPlayer = player;
          state = state.copyWith(choosingTelevision: true);
          var chosen = false;
          unawaited(cancel.future.then((_) => chosen ? null : player.dispose()));
          try {
            await player.takeTelevision(ref.read(videoPlayerProvider).castStartPosition);
            chosen = true;
          } catch (_) {
            await player.dispose();
            rethrow;
          }
          return player;
        } else {
          // Seed the client's current selection so the cast starts matching it.
          // Audio only overrides when it differs from the renderer's native
          // default (else direct play already serves the right track); a chosen
          // subtitle or non-original quality forces the transcode path.
          final current = ref.read(playBackModel);
          return await DlnaPlayer.connect(
            device.dlna!,
            streamBuilder: streamsFor(device),
            ladder: _ladderFor(device),
            image: _currentItemImage(),
            castServerBase: ref.read(clientSettingsProvider).castServerUrl,
            onSessionEnded: handleExternalCastEnd,
            initialAudioStreamIndex: _audioOverride,
            initialSubtitleStreamIndex: serverSubtitleIndex(current?.mediaStreams?.defaultSubStreamIndex),
            initialMaxBitrate: castBitrateOf(current?.bitRateOptions),
            knownDuration: () => ref.read(playBackModel)?.item.overview.runTime,
            media: _remoteMedia,
            subtitleSidecarBuilder: _remoteSubtitle,
          );
        }
      }

      // Cancelled while an earlier cast was still being let go: nothing to start.
      if (cancel.isCompleted) throw const CastConnectException(CastConnectFailure.cancelled);
      final player = await _unlessCancelled(attempt(), cancel.future);
      await takeOver(player, kind: device.kind, id: device.id, name: device.name);
      // Cancel is offered until the item is on its way, which takes seconds
      // after the device answered: one pressed meanwhile undoes the cast.
      if (cancel.isCompleted) throw const CastConnectException(CastConnectFailure.cancelled);

      // Connected with nothing playing locally: if the receiver already has a
      // stream in progress (started earlier or by another sender, e.g. the
      // phone), adopt it as the active playback instead of leaving the app
      // blank. Applies to every Jellyfin-receiver transport — mobile SDK,
      // desktop CASTV2 and web alike.
      // Not for "Play on…", which plays its own item there next: adopting
      // what the device played before raced that play.
      if (player is ServerItemPlayer && ref.read(playBackModel) == null && !playFollowsConnect) {
        unawaited(adoptRemotePlayback(player as ServerItemPlayer));
      }
    } catch (error, stack) {
      final cancelled = error is CastConnectException && error.failure == CastConnectFailure.cancelled;
      if (cancelled) {
        _log.info('Connecting to "${device.name}" cancelled');
      } else {
        _log.severe('Failed to connect to "${device.name}"', error, stack);
      }
      // Roll back a half-finished handoff: if the remote player got installed
      // before the failure, restore local playback so `isCasting` can't stay
      // true while the picker says "not connected".
      if (ref.read(videoPlayerProvider).isCasting) {
        try {
          await ref.read(videoPlayerProvider).stopCasting();
        } catch (rollbackError) {
          _log.warning('Rollback after failed connect also failed: $rollbackError');
        }
      }
      // A failed device *switch* left the phone paused holding pre-switch
      // media, with the receiver's position only stashed — restore a consistent
      // local state so that stale position/media can't leak into later playback
      // or a later cast. A no-op after a failed fresh connect.
      await ref.read(videoPlayerProvider).abortCastSwitch();
      state = cancelled
          ? state.copyWith(status: CastConnectionStatus.idle, error: null)
          : state.copyWith(status: CastConnectionStatus.error, error: _connectErrorText(device, error));
    } finally {
      if (identical(_connectCancel, cancel)) _connectCancel = null;
      if (!state.isConnected || device.kind != RemoteDeviceKind.airplay) _airPlayer = null;
      await ref.read(videoPlayerProvider).holdForCastConnect(false);
    }
  }

  /// Stops waiting on the connect in flight. A Chromecast attempt is ended in
  /// the Cast SDK; any other device that still connects later is let go again.
  void cancelConnect() {
    final cancel = _connectCancel;
    if (cancel == null || cancel.isCompleted || state.status != CastConnectionStatus.connecting) return;
    cancel.complete();
  }

  /// Waits for [attempt] unless [cancel] completes first; a player that
  /// arrives after a cancel is disconnected again, leaving the TV as it was.
  Future<BasePlayer> _unlessCancelled(Future<BasePlayer> attempt, Future<void> cancel) {
    return Future.any([
      attempt,
      cancel.then<BasePlayer>((_) {
        unawaited(attempt.then((late) async {
          _log.info('A cancelled connect finished anyway; letting it go');
          // Not to be picked back up on the next start either.
          if (late is DesktopJellyfinCastPlayer) _forgetDesktopSession();
          // A receiver this attempt started goes again; one it joined, which
          // may be playing for someone, is only left.
          final joined = late is JellyfinReceiverPlayer && !late.launchedReceiver;
          await (joined ? late.leave() : late.dispose());
        }, onError: (_) {}));
        throw const CastConnectException(CastConnectFailure.cancelled);
      }),
    ]);
  }

  /// A sentence for the picker; the technical detail stays in the cast log.
  /// The app's language; English before there is a screen to take it from.
  AppLocalizations get _l10n =>
      ref.read(localizationContextProvider)?.localized ?? lookupAppLocalizations(const Locale('en'));

  String _connectErrorText(RemoteDevice device, Object error) {
    final name = device.name;
    final noAnswer = error is TimeoutException ||
        error is SocketException ||
        (error is CastConnectException && error.failure == CastConnectFailure.noAnswer);
    if (noAnswer) {
      return _l10n.castErrorNoAnswer(name);
    }
    if (error is CastConnectException && error.failure == CastConnectFailure.refused) {
      return _l10n.castErrorRefused(name);
    }
    return _l10n.castErrorConnect(name);
  }

  Timer? _streamCheck;

  /// Once the receiver has had time to start what it was sent, writes to the
  /// cast log how the server serves it: from which address the TV fetches it,
  /// and whether - and why - it is transcoded. The TV says nothing of its own
  /// buffering to the phone; this is where a stalling cast can be read. One
  /// request per item sent, nothing while it plays.
  void _checkReceiverStreamSoon(String deviceName) {
    _streamCheck?.cancel();
    _streamCheck = Timer(const Duration(seconds: 20), () => unawaited(_logReceiverStream(deviceName)));
  }

  Future<void> _logReceiverStream(String deviceName) async {
    if (!state.isConnected) return;
    try {
      final session = await _receiverSession(deviceName);
      if (session == null) {
        _log.info('Receiver stream: the server lists nothing playing on "$deviceName"');
        return;
      }
      final transcode = session.transcodingInfo;
      final how = transcode == null
          ? 'not transcoded'
          : 'transcoded to ${transcode.videoCodec}/${transcode.audioCodec} ${transcode.width}x${transcode.height} '
              'at ${(transcode.bitrate ?? 0) ~/ 1000} kb/s, '
              'video ${transcode.isVideoDirect == true ? 'copied' : 'encoded'}'
              '${transcode.framerate != null ? ' at ${transcode.framerate} fps' : ''}'
              ', because: ${transcode.transcodeReasons?.map((reason) => reason.value).join(', ') ?? 'not said'}';
      _log.info('Receiver stream on "$deviceName": fetched from ${session.remoteEndPoint}, '
          '${session.playState?.playMethod?.value ?? 'unknown method'}, $how');
    } catch (error) {
      _log.info('Receiver stream: could not ask the server: $error');
    }
  }

  /// Whether the server still shows the receiver named [deviceName] playing:
  /// its stop reaches the server only after it told the app.
  Future<bool> _serverStillPlaying(String deviceName) async => await _receiverSession(deviceName) != null;

  Future<bool> _serverAnswers() async {
    try {
      final answer = await ref.read(jellyApiProvider).systemInfoPublicGet().timeout(const Duration(seconds: 4));
      return answer.isSuccessful;
    } catch (_) {
      return false;
    }
  }

  /// The server's session for the receiver named [deviceName] while it plays
  /// something - not this device's own.
  Future<SessionInfoDto?> _receiverSession(String deviceName) async {
    final sessions = (await ref.read(jellyApiProvider).sessions()).body ?? const <SessionInfoDto>[];
    final user = ref.read(userProvider);
    return sessions.firstWhereOrNull(
      (session) =>
          session.$Client == 'Chromecast' &&
          session.deviceName == deviceName &&
          session.userId == user?.id &&
          session.deviceId != user?.credentials.serverDeviceId &&
          session.nowPlayingItem != null,
    );
  }

  /// Hands playback to [player] and marks the cast connected.
  @visibleForTesting
  Future<void> takeOver(BasePlayer player, {required RemoteDeviceKind kind, required String id, required String name}) async {
    // Before the handoff: a receiver that carries on to its next queued item
    // straight away must find the app listening.
    if (player case final ServerItemPlayer device) {
      device.onReceiverChangedItem = _followReceiver;
      device.onQueueOutdated = _playOwnNext;
      device.reportedTracks.onReported = showReportedTracks;
    }
    if (player is BringsPictureBack) {
      (player as BringsPictureBack).onBringingBack = () {
        if (mounted && !_unseen) tellBringingBack(name);
      };
    }
    if (player is JellyfinReceiverPlayer) {
      player.serverStillPlaying = _serverStillPlaying;
      player.serverAnswers = _serverAnswers;
      player.knownDuration = () => ref.read(playBackModel)?.item.overview.runTime;
      player.subtitleTracks = () => ref.read(playBackModel)?.mediaStreams?.subStreams;
      // By the session alone: the new stream has another one.
      player.onStreamReplaced = (session) => unawaited(
        ref.read(jellyApiProvider).stopConversion(
          deviceId: ref.read(userProvider)?.credentials.serverDeviceId ?? '',
          session: session,
        ),
      );
      player.onItemSent = () => _checkReceiverStreamSoon(name);
      final device = _pickedDevice;
      if (SettingFields.castOriginalFiles.appliesHere && device != null && device.id == id) {
        player.onCannotPlay = (_) => unawaited(playAnotherWay(device));
      }
      // A cast picked up while it plays sends nothing new: ask about it too.
      _checkReceiverStreamSoon(name);
    }
    await ref.read(videoPlayerProvider).startCasting(player);
    _activeKind = kind;
    _activeReceiverPlayer = player is JellyfinReceiverPlayer ? player : null;
    _log.info('Now casting to "$name"');
    state = state.copyWith(
      status: CastConnectionStatus.connected,
      connectedDeviceName: name,
      connectedDeviceId: id,
      canLeavePlaying: player is RemotePlayer && (player as RemotePlayer).canLeavePlaying,
    );
    if (player is JellyfinReceiverPlayer) state = state.copyWith(feed: RemoteFeed.direct);
    if (player is FedPlayer) watchFeed(player as FedPlayer, id: id, name: name);
  }

  /// The app is in the background, or was until a moment ago.
  bool _away = false;
  Timer? _backSoon;

  /// The app is in the background now, and what is still to be said once it is
  /// back: a message shown meanwhile is gone by then.
  bool _unseen = false;
  void Function()? _owedWord;

  /// The device needs its receiver started anew, half a minute without a
  /// picture that would look like a fault.
  @visibleForTesting
  void tellBringingBack(String device) => FladderSnack.show(
    _l10n.castBringingBack(device),
    duration: const Duration(seconds: 12),
    tag: 'castBringingBack',
  );

  /// The device ended the cast by itself, as a Chromecast does with a film
  /// paused for some twenty minutes, and the film is back on this one.
  @visibleForTesting
  void tellEnded(String device) => FladderSnack.show(
    _l10n.castEndedByDevice(device),
    duration: const Duration(seconds: 10),
    tag: 'castEnded',
  );

  Future<void> _tellWhyEnded(String device, {required bool interrupted}) async {
    if (interrupted && tellsFeed && await batterySaved() == true) return _tellInterrupted();
    tellEnded(device);
  }

  /// A cast that went through this app ended while nobody looked at it. Where
  /// Android saves battery on the app, that is the likely reason, and one the
  /// viewer can do something about.
  void _tellInterrupted() {
    FladderSnack.show(
      _l10n.castInterruptedBattery,
      duration: const Duration(seconds: 12),
      actionLabel: _l10n.castInterruptedBatteryAction,
      onActionPressed: BatteryOptimization.openBatteryOptimizationSettings,
      tag: 'castInterrupted',
    );
  }

  @visibleForTesting
  Future<bool> batterySaved() async =>
      !kIsWeb && Platform.isAndroid && !await BatteryOptimization.isIgnoringBatteryOptimizations();

  void Function()? _stopWatchingFeed;

  /// Follows how the device gets what it plays, which can change while it
  /// plays: one that turns out not to reach the server gets it from here.
  @visibleForTesting
  void watchFeed(FedPlayer player, {required String id, required String name}) {
    _stopWatchingFeed?.call();
    final feed = player.feed;
    void changed() {
      final now = feed.value;
      if (now == null || !mounted || !state.isConnected || state.connectedDeviceId != id) return;
      state = state.copyWith(feed: now, canLeavePlaying: (player as RemotePlayer).canLeavePlaying);
      if (now != RemoteFeed.throughApp || !tellsFeed) return;
      final told = ref.read(clientSettingsProvider).castFeedTold;
      if (told.contains(id)) return;
      ref.read(clientSettingsProvider.notifier).update((settings) => settings.copyWith(castFeedTold: {...told, id}));
      tellFeed(name);
    }

    feed.addListener(changed);
    _stopWatchingFeed = () => feed.removeListener(changed);
    changed();
  }

  /// Only a phone or a tablet goes to sleep in someone's pocket.
  @visibleForTesting
  bool get tellsFeed => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Says once that [device] stops when this phone does.
  @visibleForTesting
  void tellFeed(String device) => FladderSnack.show(
    _l10n.castFeedThroughNotice(device),
    duration: const Duration(seconds: 10),
    tag: 'castFeed',
  );

  /// Another track picked on the device is the one shown here. Not when the
  /// app has just been asked for one itself, nor where the numbers would mean
  /// something else: another version of the film.
  @visibleForTesting
  bool showReportedTracks(DeviceTracks tracks) {
    final model = ref.read(playBackModel);
    final streams = model?.mediaStreams;
    if (model == null || streams == null || model.item.id != tracks.itemId) return false;
    if (tracks.mediaSourceId case final source? when source != model.mediaSourceId) return false;
    if (ref.read(trackSwitchProvider).itemId != null) return false;
    final audio = streams.audioStreams.any((stream) => stream.index == tracks.audio && stream.index >= 0)
        ? tracks.audio
        : streams.defaultAudioStreamIndex;
    // Not said is not off: only -1 is.
    final subtitle = tracks.subtitle == -1 || streams.subStreams.any((stream) => stream.index == tracks.subtitle)
        ? tracks.subtitle
        : streams.defaultSubStreamIndex;
    // A file of this device shows as off there, and is back on here after it.
    final sameSubtitle = (subtitle ?? -1) == serverSubtitleIndex(streams.defaultSubStreamIndex);
    if (audio == streams.defaultAudioStreamIndex && sameSubtitle) return true;
    _log.info('The device plays audio ${tracks.audio} / subtitle ${tracks.subtitle}: shown here too');
    ref.read(playBackModel.notifier).update(
      (now) => now == null ? now : withTracks(now, audio, sameSubtitle ? streams.defaultSubStreamIndex : subtitle) ?? now,
    );
    return true;
  }

  /// The receiver started another item by itself — the next one of its queue
  /// when one ended (also with this app closed, in which case this runs when
  /// the app is back), or a skip with the TV's remote. Shows that item as the
  /// one playing, with the queue moved along to it.
  Future<void> _followReceiver(String itemId) async {
    final current = ref.read(playBackModel);
    if (current == null || current.item.id == itemId || !state.isConnected) return;

    final queue = current.playbackQueue;
    final known = [...queue.queue, ...queue.nextUpQueue].firstWhereOrNull((entry) => entry.id == itemId);
    final item = known ?? (await ref.read(jellyApiProvider).usersUserIdItemsItemIdGet(itemId: itemId)).body;
    if (item == null) throw StateError('Item $itemId not found on the server');
    // An item outside the queue the app knows (started from another app)
    // brings its own.
    final model = await ref.read(playbackModelHelper).createPlaybackModel(
          null,
          item,
          oldModel: known != null ? current : null,
        );
    if (model == null) throw StateError('No playback model for $itemId');

    // The user may have switched or disconnected while this was loading.
    if (!state.isConnected || ref.read(playBackModel)?.item.id != current.item.id) return;
    final advanced = known != null ? queue.advanceFromCurrentTo(current.item.id, itemId) : null;
    await ref.read(videoPlayerProvider).followCastItem(advanced != null ? model.updatePlaybackQueue(advanced) : model);
    _log.info('Following the receiver: now showing "${item.name}"');
  }

  /// The receiver went on with the queue it was given, which was changed here
  /// since: what follows by now plays there instead.
  Future<void> _playOwnNext() async {
    final current = ref.read(playBackModel);
    if (current == null || !state.isConnected) return;
    final next = current.nextVideo;
    _log.info('The receiver went on by an older queue: ${next == null ? 'nothing follows, stopping it' : 'playing "${next.name}"'}');
    if (next == null) return ref.read(videoPlayerProvider).stop();
    await ref.read(playbackModelHelper).loadNewVideo(next, finishedCurrent: true);
  }

  /// The TV and item the user last chose to leave playing (see [leave]).
  ({String device, String? item})? _leftCast;

  /// When [autoJoinRunningCast] last asked the server, so coming and going
  /// from the app does not ask on every return.
  DateTime? _lastAutoJoinCheck;

  /// Joins a cast of this user's that is already playing on a Chromecast in
  /// the house - started from this phone, the PC, the web app, anywhere - so
  /// opening the app shows its controls, as connecting by hand would.
  ///
  /// Cheap by design: one request to the server, on launch and on a return to
  /// the app, at most every two minutes, and only while nothing plays or is
  /// cast here and the phone is on a home network. Only when the server names
  /// a Chromecast playing something of ours does it look for that one device,
  /// for a few seconds and without the DLNA scan; it never asks for a
  /// permission it was not already given.
  Future<void> autoJoinRunningCast() async {
    if (kIsWeb || !_useJellyfinReceiver) return;
    final android = _chromecastSupported && Platform.isAndroid;
    if (!android && !_desktopCastSupported) return;
    if (state.status != CastConnectionStatus.idle) return;
    if (ref.read(videoPlayerProvider).isCasting || ref.read(playBackModel) != null) return;
    if (ref.read(isSyncPlayActiveProvider)) return;
    if (!ref.read(connectivityStatusProvider).homeInternet) return;
    final now = DateTime.now();
    final last = _lastAutoJoinCheck;
    if (last != null && now.difference(last) < const Duration(minutes: 2)) return;
    _lastAutoJoinCheck = now;
    if (android && !await Permission.nearbyWifiDevices.isGranted) return;

    final user = ref.read(userProvider);
    if (user == null) return;
    final String name;
    try {
      final sessions = (await ref.read(jellyApiProvider).sessions()).body ?? const <SessionInfoDto>[];
      final running = runningCastOf(sessions, userId: user.id, ownDeviceId: user.credentials.serverDeviceId);
      if (running == null) return;
      // Left to play on there by the user: not taken back on the next return
      // to the app. Something else playing there since is joined again.
      final left = _leftCast;
      if (left != null && left.device == running.device && left.item == running.item) return;
      name = running.device;
    } catch (error) {
      _log.fine('Could not ask the server for running casts: $error');
      return;
    }

    _log.info('The server says "$name" is playing something of ours - joining it');
    await _whileDiscovering(() async {
      final device = await _findChromecastNamed(name, const Duration(seconds: 6));
      if (device == null) {
        _log.info('"$name" is not on this network - leaving it');
        return;
      }
      // Something was started or cast here while it looked.
      if (state.status != CastConnectionStatus.idle || ref.read(playBackModel) != null) return;
      // Or the app was left while it looked: nobody is there to see it join.
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
      await connect(device);
    });
  }

  /// Whether a picker scan has set the Cast SDK discovering; it is left on.
  bool _pickerStartedSdkDiscovery = false;

  /// Runs [body] with the Cast SDK looking for devices. Android forgets the
  /// devices it found as soon as nobody looks any more, and refuses a session
  /// with one of them, so a connect belongs inside [body] with the search.
  ///
  /// Stopped again only if this started it: the picker's scan leaves the SDK
  /// looking, so an open picker keeps filling in.
  Future<void> _whileDiscovering(Future<void> Function() body) async {
    if (!_chromecastSupported) return body();
    await _ensureCastInitialized();
    final ownScan = !_pickerStartedSdkDiscovery;
    await GoogleCastDiscoveryManager.instance.startDiscovery();
    try {
      await body();
    } finally {
      if (ownScan && !_pickerStartedSdkDiscovery) {
        unawaited(GoogleCastDiscoveryManager.instance.stopDiscovery());
      }
    }
  }

  /// Looks for the Chromecast called [name] alone, for up to [timeout]; to be
  /// called [_whileDiscovering].
  Future<RemoteDevice?> _findChromecastNamed(String name, Duration timeout) async {
    RemoteDevice? known() => state.devices.firstWhereOrNull(
          (device) => device.kind == RemoteDeviceKind.chromecast && device.name == name,
        );
    final already = known();
    if (already != null) return already;

    if (_chromecastSupported) {
      final deadline = DateTime.now().add(timeout);
      while (DateTime.now().isBefore(deadline)) {
        final found = known();
        if (found != null) return found;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      return null;
    }

    final match = Completer<CastDeviceInfo?>();
    unawaited(CastMdnsDiscovery.discover(
      timeout: timeout,
      onDevice: (device) {
        if (device.name == name && !match.isCompleted) match.complete(device);
      },
    ).then((_) {
      if (!match.isCompleted) match.complete(null);
    }));
    final info = await match.future;
    return info == null ? null : RemoteDevice.desktopChromecast(info);
  }

  /// Picks a running cast back up after this app was closed and opened again:
  /// the session the Cast SDK resumed on its own (Android), the one this
  /// desktop app remembers, or the one a reloaded browser tab auto-joined.
  /// Quietly does nothing when there is none, or when the TV is no longer
  /// playing anything of ours.
  ///
  /// Google's sender checklist asks for exactly this: leaving the app leaves
  /// the TV playing, and coming back shows its controls again.
  Future<void> restoreSession() async {
    if (state.status != CastConnectionStatus.idle) return;
    // A television does not cast: no Cast SDK started, nothing looked for.
    if (!DeviceCan.cast) return;
    if (ref.read(videoPlayerProvider).isCasting || ref.read(playBackModel) != null) return;
    if (!_useJellyfinReceiver) return;
    final context = _buildJellyfinContext();
    if (context == null) return;

    JellyfinReceiverPlayer? player;
    String? id;
    String? name;
    try {
      if (kIsWeb) {
        final resumed = await resumeWebCast(context, onSessionEnded: handleExternalCastEnd);
        if (resumed is JellyfinReceiverPlayer) {
          player = resumed;
          id = RemoteDevice.webCast().id;
          name = resumed.deviceName;
        }
      } else if (_chromecastSupported && Platform.isAndroid) {
        await _ensureCastInitialized();
        final session = await _awaitResumedSdkSession();
        if (session == null) return;
        player = await JellyfinCastPlayer.attach(session.deviceName, context, onSessionEnded: handleExternalCastEnd);
        id = 'cast:${session.deviceId}';
        name = session.deviceName;
      } else if (_desktopCastSupported) {
        final saved = _rememberedDesktopSession();
        if (saved == null) return;
        try {
          player = await DesktopJellyfinCastPlayer.connect(
            saved.device,
            saved.appId,
            context,
            joinSessionId: saved.sessionId,
            onSessionEnded: handleExternalCastEnd,
            onSessionId: (sessionId) => _rememberDesktopSession(saved.device, saved.appId, sessionId),
            timeout: const Duration(seconds: 6),
          );
        } on CastSessionGoneException {
          _forgetDesktopSession();
          return;
        }
        id = RemoteDevice.desktopChromecast(saved.device).id;
        name = saved.device.name;
      }
    } catch (error) {
      _log.info('No cast to pick back up: $error');
      return;
    }
    if (player == null || id == null || name == null) return;
    // Something else took over while we were joining.
    if (state.status != CastConnectionStatus.idle || ref.read(playBackModel) != null) {
      await player.leave();
      return;
    }

    _log.info('Picking the cast on "$name" back up');
    state = state.copyWith(status: CastConnectionStatus.connecting, connectedDeviceName: name, error: null);
    try {
      await takeOver(player, kind: RemoteDeviceKind.chromecast, id: id, name: name);
    } catch (error, stack) {
      _log.warning('Could not pick the cast back up', error, stack);
      state = CastState(devices: state.devices, discovering: state.discovering);
      return;
    }
    // An idle receiver — stopped on the TV since — is nothing to come back
    // to: leave it be rather than hold a session on it.
    if (!await adoptRemotePlayback(player)) {
      _log.info('"$name" is not playing anything — letting it go');
      await leave();
      // A leave keeps the Android Cast session open so a TV plays on (see
      // NativeCastTransport.close); with nothing playing it goes as well.
      if (_chromecastSupported && Platform.isAndroid) {
        try {
          await GoogleCastSessionManager.instance.endSession().timeout(const Duration(seconds: 5));
        } catch (error) {
          _log.info('Ending the idle Cast session did not complete cleanly: $error');
        }
      }
    }
  }

  /// The Cast SDK resumes a saved session by itself shortly after it starts;
  /// waits a few seconds for that. Null when there is nothing to resume.
  Future<({String deviceId, String deviceName, bool connected})?> _awaitResumedSdkSession() async {
    final started = DateTime.now();
    while (true) {
      final waited = DateTime.now().difference(started);
      final session = await JellyfinCastChannel.instance.currentSession();
      if (session != null && session.connected) return session;
      // No session at all after a few seconds: there was nothing to resume.
      // One still resuming gets a little longer to finish.
      if (session == null && waited > const Duration(seconds: 4)) return null;
      if (waited > const Duration(seconds: 10)) return null;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  /// Remembers the desktop session so the next start of the app can rejoin it.
  void _rememberDesktopSession(CastDeviceInfo device, String appId, String sessionId) {
    unawaited(ref.read(sharedPreferencesProvider).setString(
          _desktopSessionKey,
          jsonEncode({
            'id': device.id,
            'name': device.name,
            'host': device.host,
            'port': device.port,
            'appId': appId,
            'sessionId': sessionId,
          }),
        ));
  }

  void _forgetDesktopSession() {
    if (!_desktopCastSupported) return;
    unawaited(ref.read(sharedPreferencesProvider).remove(_desktopSessionKey));
  }

  ({CastDeviceInfo device, String appId, String sessionId})? _rememberedDesktopSession() {
    final raw = ref.read(sharedPreferencesProvider).getString(_desktopSessionKey);
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return (
        device: CastDeviceInfo(
          id: json['id'] as String,
          name: json['name'] as String,
          host: json['host'] as String,
          port: json['port'] as int,
        ),
        appId: json['appId'] as String,
        sessionId: json['sessionId'] as String,
      );
    } catch (_) {
      _forgetDesktopSession();
      return null;
    }
  }

  /// Opens the system AirPlay picker so the user can choose a television.
  /// Best-effort: on iOS one can also be chosen in Control Center.
  Future<void> _presentAirPlayPicker(AirPlayVideoPlayer player) async {
    try {
      await player.chooseTelevision();
    } catch (error) {
      _log.warning('Could not open the system AirPlay picker: $error');
    }
  }

  /// Makes sure the television is let go on disconnect. Nothing is left to do
  /// where the player was disposed of, which does it itself.
  Future<void> _endAirPlay() async {
    try {
      await _airplayChannel.invokeMethod<void>('stop');
    } catch (error) {
      _log.warning('Could not release the AirPlay route: $error');
    }
  }

  /// Gathers the credentials + current item (if any — connecting without
  /// active playback puts the app in remote-control mode) for the receiver.
  JellyfinCastContext? _buildJellyfinContext() {
    final current = ref.read(playBackModel);
    final credentials = ref.read(userProvider)?.credentials;
    final userId = ref.read(userProvider)?.id;
    if (credentials == null || userId == null) return null;

    final item = current?.item;
    return JellyfinCastContext(
      serverAddress: credentials.url,
      accessToken: credentials.token,
      userId: userId,
      deviceId: credentials.serverDeviceId,
      serverId: credentials.serverId,
      serverVersion: '',
      itemStub: item == null
          ? const {}
          : jellyfinItemStub(item, serverId: credentials.serverId, audio: current!.isAudioPlayback),
      upcoming: castUpcomingFor(ref, current),
      startPosition: ref.read(videoPlayerProvider).lastState?.position ?? Duration.zero,
      // A quality the user capped carries over (the receiver otherwise runs a
      // bandwidth test before the first play and picks its own).
      maxBitrate: switch (castBitrateOf(current?.bitRateOptions)) {
        final cap? when cap < castOriginalBitrate => cap,
        _ => null,
      },
      // Without mediaSourceId the server ignores the track indexes entirely.
      mediaSourceId: current?.mediaSourceId,
      audioStreamIndex: _audioIndex,
      subtitleStreamIndex: serverSubtitleIndex(current?.mediaStreams?.defaultSubStreamIndex),
      subtitleAppearance: receiverSubtitleAppearance(ref.read(subtitleSettingsProvider)),
      image: _currentItemImage(),
    );
  }

  /// The audio track selected; none when the sound is off here (-1), which is
  /// no track to ask a device for.
  int? get _audioIndex => switch (ref.read(playBackModel)?.mediaStreams?.defaultAudioStreamIndex) {
        final index? when index >= 0 => index,
        _ => null,
      };

  /// The audio track to ask for: the one selected, unless the device would
  /// start with that one anyway - then the file can go out as it is.
  int? get _audioOverride {
    final current = ref.read(playBackModel);
    final selected = _audioIndex;
    return selected != null && selected != _nativeDefaultAudioIndex(current) ? selected : null;
  }

  /// What [device] did not play before, and where more of it is kept.
  RemoteStreamLadder _ladderFor(RemoteDevice device) => RemoteStreamLadder(
        learned: ref.read(clientSettingsProvider).castLearnedFor(device.id),
        onLearned: (format, step) => ref.read(clientSettingsProvider.notifier).learnFormat(device.id, format, step),
        conversions: HandedOutConversions(_spentConversions, device: device.id),
      );

  late final _spentConversions = SpentConversions(
    (conversion) => ref
        .read(jellyApiProvider)
        .stopConversion(deviceId: conversion.deviceId, session: conversion.session),
  );

  @visibleForTesting
  RemoteStreamBuilder streamsFor(RemoteDevice device) =>
      ({audioStreamIndex, subtitleStreamIndex, maxBitrate, startPosition, step = CastStreamStep.original, subtitlePicked = false}) =>
          _remoteStream(
            // Read for each stream: a choice changed while casting holds from the next one.
            castProfileFor(ref.read(clientSettingsProvider), device),
            audioStreamIndex: audioStreamIndex,
            subtitleStreamIndex: subtitleStreamIndex,
            maxBitrate: maxBitrate,
            startPosition: startPosition,
            step: step,
            subtitlePicked: subtitlePicked,
          );

  /// Where the picture of the conversion at [address] really begins.
  ///
  /// One kept as it is can only begin at a keyframe, up to ten seconds before
  /// the place asked for, while sound that is converted begins right there. A
  /// Chromecast hardly gets going over such a gap, or not at all, and the
  /// position and the subtitles would be out by as much. So the server is
  /// asked again for a stream from the keyframe, where the two do begin
  /// together.
  Future<Duration?> _keyframeBefore(String address) async {
    final session = const Uuid().v4().replaceAll('-', '');
    final measured = conversionToMeasure(address, session: session);
    final begins = await readConversionStart(measured);
    // Only its first bytes were wanted; the server would make the rest.
    unawaited(_spentConversions.giveUp([?conversionAt(measured)]));
    return begins;
  }

  /// Google's receiver started on a Chromecast.
  Future<CastMediaLink> _mediaLinkTo(RemoteDevice device, {Future<void>? cancel}) async {
    if (device.desktopCast case final info?) {
      final channel = await CastV2Channel.connect(info.host, info.port, googleReceiverAppId);
      final transport = DesktopCastTransport(channel, googleReceiverAppId, namespace: castMediaNamespace);
      return MessageCastMediaLink(transport, volumeLevel: () => transport.volumeLevel);
    }
    await _ensureCastInitialized(googleReceiverAppId);
    return SdkCastMediaLink.connect(device.cast!, cancel: cancel);
  }

  /// [device] opened to play [streams] and nothing of the app's own, for
  /// testing what it plays (see FormatTester).
  Future<BasePlayer> openForTest(
    RemoteDevice device,
    RemoteStreamBuilder streams, {
    required void Function() onEnded,
  }) async {
    RemoteMedia media() => RemoteMedia(title: device.name);
    if (device.dlna case final renderer?) {
      return DlnaPlayer.connect(renderer, streamBuilder: streams, onSessionEnded: onEnded, media: media);
    }
    return CastMediaPlayer(
      await _mediaLinkTo(device),
      device.name,
      deviceHost: device.desktopCast?.host,
      streamBuilder: streams,
      media: media,
      onSessionEnded: onEnded,
    );
  }

  /// Which televisions get films from the server themselves.
  final Map<String, DirectRoute> _routes = {};

  /// What each television did not play as a playlist, by kind of file.
  final Map<String, Set<String?>> _refusedPlaylists = {};

  /// What was found out before about [device] is kept, by television and server.
  DirectRoute _routeTo(String device) => DirectRoute(
    refused: {
      for (final MapEntry(:key, :value) in ref.read(clientSettingsProvider).castNoWay.entries)
        if (key.startsWith('$device ')) key.substring(device.length + 1): value,
    },
    onRefused: (refused) => ref.read(clientSettingsProvider.notifier).update(
      (settings) => settings.copyWith(
        castNoWay: {
          for (final MapEntry(:key, :value) in settings.castNoWay.entries)
            if (!key.startsWith('$device ')) key: value,
          for (final MapEntry(:key, :value) in refused.entries) '$device $key': value,
        },
      ),
    ),
  );

  /// A Chromecast on Google's receiver, with the streams this app picks.
  CastMediaPlayer _originalFilePlayer(CastMediaLink link, RemoteDevice device) {
    final current = ref.read(playBackModel);
    return CastMediaPlayer(
      link,
      device.name,
      deviceHost: device.desktopCast?.host,
      image: _currentItemImage(),
      streamBuilder: streamsFor(device),
      ladder: _ladderFor(device),
      route: _routes.putIfAbsent(device.id, () => _routeTo(device.id)),
      refusedPlaylists: _refusedPlaylists.putIfAbsent(device.id, () => {}),
      // It stands in the pieces' addresses, not in what the television tells others.
      // Without it a converted film shows the wrong place on its bar.
      sharesSignIn: true,
      subtitleBuilder: _remoteSubtitle,
      media: _remoteMedia,
      knownDuration: () => ref.read(playBackModel)?.item.overview.runTime,
      onSessionEnded: handleExternalCastEnd,
      initialAudioStreamIndex: _audioOverride,
      initialSubtitleStreamIndex: serverSubtitleIndex(current?.mediaStreams?.defaultSubStreamIndex),
      initialMaxBitrate: castBitrateOf(current?.bitRateOptions),
      subtitleStyle: ref.read(subtitleSettingsProvider),
    );
  }

  /// Whether a text subtitle goes into the picture over AirPlay too: where a
  /// device might not show one of the playlist's.
  bool get _airPlayDrawsText => _airPlayProfile.keepsIn == null;

  CastDeviceProfile get _airPlayProfile =>
      castProfileFor(ref.read(clientSettingsProvider), RemoteDevice.airplay(airplay: _airPlayReceivers));

  bool _drawnInAirPlay(int index) => index >= 0 && _airPlayDrawsText;

  /// The streams for AirPlay: playlists of the whole film, wherever it starts.
  @visibleForTesting
  Future<RemoteStreamBuilder> airplayStreams(RemoteDevice device) async {
    // Picked before the search was done: what is there decides the stream.
    if (_airPlayReceivers.isEmpty) await _findAirPlayReceivers();
    return ({audioStreamIndex, subtitleStreamIndex, maxBitrate, startPosition, step = CastStreamStep.original, subtitlePicked = false}) =>
        _remoteStream(
          _airPlayProfile,
          audioStreamIndex: audioStreamIndex,
          subtitleStreamIndex: subtitleStreamIndex,
          maxBitrate: maxBitrate,
          step: step,
          subtitlePicked: subtitlePicked,
          // The last resort leaves nothing to the television.
          drawsText: _airPlayDrawsText || step == CastStreamStep.safe,
        );
  }

  /// The current item's still for the casting placeholder, shared by every
  /// remote player so the casting UI looks the same - see [castStill].
  ImageProvider? _currentItemImage() => castStill(ref.read(playBackModel)?.item)?.imageProvider;

  /// The audio track the renderer would pick on its own (the container's default
  /// or first), so we only force a transcode when the user actually chose a
  /// *different* one — picking the default still allows direct play.
  int? _nativeDefaultAudioIndex(PlaybackModel? model) {
    final audio = model?.mediaStreams?.audioStreams;
    return (audio?.firstWhereOrNull((stream) => stream.isDefault) ?? audio?.firstOrNull)?.index;
  }

  static SubStreamModel? _subtitleOf(PlaybackModel model, int index) =>
      index < 0 ? null : model.mediaStreams?.subStreams.firstWhereOrNull((sub) => sub.index == index);

  /// Whether a device this app feeds gets the subtitle as part of the picture.
  /// One the server does not list is left to the server.
  ///
  /// Styled text only from the start of the film: into a conversion begun at
  /// [from] the server draws it over a picture from twice as far in. There it
  /// goes beside the film as plain text.
  bool _drawnIn(PlaybackModel model, int index, {Duration from = Duration.zero}) =>
      index >= 0 &&
      (_subtitleOf(model, index)?.isDrawnIn(
            styled: from == Duration.zero && ref.read(clientSettingsProvider).castStyledSubtitles,
          ) ??
          true);

  /// What the viewer said in this cast of subtitles that cost the picture:
  /// it holds for the episodes after this one too.
  bool? _drawSubtitles;
  CastSubtitleQuestion? _subtitleAsked;

  /// The item last found to be converted whatever its subtitle: drawing one
  /// in costs it nothing more.
  String? _convertedAnyway;

  /// Whether picking [sub] has the server convert a picture it now leaves
  /// alone, for the pickers to say so.
  bool subtitleConvertsPicture(SubStreamModel sub) {
    final current = ref.read(playBackModel);
    if (current == null || sub.index < 0 || current.item.id == _convertedAnyway) return false;
    final at = ref.read(videoPlayerProvider).lastState?.position ?? Duration.zero;
    return switch (_activeKind) {
      null => false,
      RemoteDeviceKind.airplay => _drawnInAirPlay(sub.index) || _drawnIn(current, sub.index),
      RemoteDeviceKind.dlna => _drawnIn(current, sub.index, from: at),
      RemoteDeviceKind.chromecast =>
        _activeReceiverPlayer == null ? _drawnIn(current, sub.index, from: at) : sub.isDrawnIn(styled: false),
      _ => false,
    };
  }

  /// Whether what plays has more to lose than its sharpness by it.
  bool get losesHdr => _isHdr(ref.read(playBackModel));

  static bool _isHdr(PlaybackModel? model) => model?.mediaStreams?.videoStreams.firstOrNull?.isHdr ?? false;

  /// Shows [index] as picked for what plays, without the player being told.
  void _markSubtitle(String itemId, int index) => ref.read(playBackModel.notifier).update((now) =>
      now == null || now.item.id != itemId ? now : withTracks(now, now.mediaStreams?.defaultAudioStreamIndex, index) ?? now);

  Future<void> _askAboutSubtitle(CastSubtitleQuestion question) async {
    if (_subtitleAsked == question) return;
    _subtitleAsked = question;
    final answer = await ref.read(castSubtitleAskProvider)(question);
    if (!identical(_subtitleAsked, question)) return;
    _subtitleAsked = null;
    if (!mounted || state.status == CastConnectionStatus.idle || state.status == CastConnectionStatus.disconnecting) return;
    final current = ref.read(playBackModel);
    if (current == null || current.item.id != question.itemId) return;
    _log.info('A subtitle that costs the picture: ${answer?.name ?? 'no answer'}');
    switch (answer) {
      case CastSubtitleAnswer.draw:
        _drawSubtitles = true;
        // The track is the one picked already, so the player is asked itself.
        await ref.read(videoPlayerProvider).setSubtitleTrack(question.subtitle, current);
      case CastSubtitleAnswer.text:
        await selectSubtitleTrack(ref.read, question.text!);
      case CastSubtitleAnswer.without || null:
        _drawSubtitles = false;
        await selectSubtitleTrack(ref.read, SubStreamModel.no());
    }
  }

  /// Builds the Jellyfin SRT URL for a text subtitle stream, for the DLNA
  /// sidecar (CaptionInfoEx) path. Only asked for a stream that does not have
  /// the subtitle in its picture (see [RemoteStream.drawsSubtitle]).
  ///
  /// A file corrected while playing goes as its corrected text instead
  /// ([correctedSubtitleText]): the television cannot retime it.
  Future<RemoteSubtitle?> _remoteSubtitle(int subtitleStreamIndex) async {
    final current = ref.read(playBackModel);
    if (current == null) return null;
    final mediaSourceId = current.mediaSourceId;
    final url = subtitleStreamUrl(
      ref,
      itemId: current.item.id,
      mediaSourceId: mediaSourceId,
      index: subtitleStreamIndex,
      extension: 'srt',
    );
    final sub = current.subStreams?.firstWhereOrNull((s) => s.index == subtitleStreamIndex);
    String? corrected;
    if (sub != null && sub.isExternal && subtitleTextFormatOf(sub.codec) == SubtitleTextFormat.srt) {
      try {
        corrected = await correctedSubtitleText(ref, subtitleFileRefOf(current, sub));
      } catch (error) {
        _log.warning('The corrected subtitle could not be made for the television: $error');
      }
    }
    return RemoteSubtitle(url, text: corrected);
  }

  /// What the renderer shows of the current item.
  RemoteMedia? _remoteMedia() {
    final item = ref.read(playBackModel)?.item;
    if (item == null) return null;
    final art = castStill(item)?.path;
    return RemoteMedia(
      title: switch (item) {
        EpisodeModel(:final seriesName?) when seriesName.isNotEmpty => '$seriesName - ${item.name}',
        _ => item.name,
      },
      artist: item is AudioModel ? item.artists.map((artist) => artist.name).join(', ') : null,
      album: item is AudioModel ? item.album : null,
      artUrl: art != null && art.startsWith('http') ? art : null,
      audio: item is AudioModel,
    );
  }

  /// Asks the server for a stream of the current item; null when it has none
  /// for the device.
  Future<CastStream?> _castStream(CastStreamRequest request) async {
    final current = ref.read(playBackModel);
    if (current == null) return null;
    final stream = await resolveCastStream(
      request,
      (body) async {
        final response = await ref.read(jellyApiProvider).itemsItemIdPlaybackInfoPost(
              itemId: current.item.id,
              body: body,
            );
        return response.body?.mediaSources.sourceFor(current.mediaSourceId);
      },
      userId: ref.read(userProvider)?.id,
      mediaSourceId: current.mediaSourceId,
    );
    if (stream == null) _log.warning('The server has no stream for ${request.device.name}');
    return stream;
  }

  Future<RemoteStream?> _remoteStream(
    CastDeviceProfile device, {
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int? maxBitrate,
    Duration? startPosition,
    CastStreamStep step = CastStreamStep.original,
    bool subtitlePicked = false,
    bool drawsText = false,
  }) async {
    final current = ref.read(playBackModel);
    if (current == null) return null;
    // A text subtitle rides along beside the video, which can go out as it
    // is; an image one (PGS/VOBSUB) is drawn in.
    final drawn = subtitleStreamIndex != null &&
        ((drawsText && subtitleStreamIndex >= 0) ||
            _drawnIn(current, subtitleStreamIndex, from: startPosition ?? Duration.zero));
    CastStreamRequest requestWith({int? burnIn, int? beside}) => CastStreamRequest(
      device: device,
      step: step,
      audioStreamIndex: current.isAudioPlayback ? null : audioStreamIndex,
      fileAudioIndex: current.isAudioPlayback || current is TvPlaybackModel
          ? null
          : current.mediaStreams?.fileAudioStream?.index,
      burnInSubtitle: burnIn,
      playlistSubtitle: device.hls && burnIn == null && (beside ?? -1) >= 0 ? beside : null,
      // At or above the "original" sentinel nothing was picked.
      maxBitrate: maxBitrate != null && maxBitrate < castOriginalBitrate ? maxBitrate : null,
      startPosition: startPosition ?? Duration.zero,
      sourceVideoCodec: current.mediaStreams?.videoStreams.firstOrNull?.codec,
      sourceVideoBitrate: current.mediaStreams?.videoStreams.firstOrNull?.bitRate,
    );
    try {
      var request = drawn ? requestWith(burnIn: subtitleStreamIndex) : requestWith(beside: subtitleStreamIndex);
      CastStream? stream;
      int? insteadSubtitle;
      final picked = drawn ? _subtitleOf(current, subtitleStreamIndex) : null;
      final plan = picked == null || picked.isText || drawsText || current is TvPlaybackModel
          // Styled text is only drawn in where the viewer chose that.
          ? CastSubtitleStep.asPicked
          : planDrawnSubtitle(
              choice: ref.read(clientSettingsProvider).castSubtitles,
              byHand: subtitlePicked,
              hasText: _textInstead(current, picked) != null,
              drawAnswer: _drawSubtitles,
            );
      if (plan != CastSubtitleStep.asPicked) {
        final without = requestWith();
        stream = await _castStream(without);
        if (stream == null) return null;
        if (without.encodesVideo(stream.decision)) {
          // Converted anyway: then the subtitle costs nothing.
          stream = null;
          _convertedAnyway = current.item.id;
        } else {
          request = without;
          insteadSubtitle = _subtitleInstead(plan, current, picked!);
          if (device.hls && insteadSubtitle >= 0) {
            // Part of the playlist, so of the question for it.
            request = requestWith(beside: insteadSubtitle);
            stream = null;
          }
        }
      }
      stream ??= await _castStream(request);
      if (stream == null) return null;
      if (!drawn) _convertedAnyway = request.encodesVideo(stream.decision) ? current.item.id : null;
      _log.info('Stream for ${device.name}: ${stream.decision} (step ${stream.step.name})');
      if (stream.conversionUrl case final conversion?) {
        final address = buildServerUrl(ref, relativeUrl: conversion);
        final begins = request.startPosition;
        final keepsPicture = !request.encodesVideo(stream.decision);
        final picture = stream.source.mediaStreams?.firstWhereOrNull((stream) => stream.type == MediaStreamType.video);
        late final RemoteStream made;
        return made = RemoteStream(
          address,
          transcoding: true,
          startOffset: begins,
          playlist: current is! TvPlaybackModel && !current.isAudioPlayback
              ? conversionPlaylist(address, keptPicture: keepsPicture ? picture?.codec ?? '' : null)
              : null,
          onItsPicture: keepsPicture && begins > Duration.zero && Uri.parse(address).path.toLowerCase().endsWith('.mkv')
              ? () async {
                  final keyframe = await _keyframeBefore(address);
                  _log.info(
                    'The stream from ${begins.inMilliseconds}ms begins at ${keyframe?.inMilliseconds ?? 'an unknown place'}',
                  );
                  final (onKeyframe, from) = conversionOnKeyframe(address, begins, keyframe);
                  return made.begunAt(onKeyframe, from);
                }
              : null,
          format: _fileFormat(stream.source),
          step: stream.step,
          subtitleStreamIndex: insteadSubtitle,
          drawsSubtitle: request.burnInSubtitle != null,
          playlistSubtitle: switch (request.playlistSubtitle) {
            null => null,
            // The server lists every text subtitle, in the order of the file.
            final index => _textSubtitles(current).indexWhere((sub) => sub.index == index),
          },
        );
      }
      return RemoteStream(
        _originalFileUrl(stream.source, audio: current.isAudioPlayback),
        transcoding: false,
        format: _fileFormat(stream.source),
        step: stream.step,
        subtitleStreamIndex: insteadSubtitle,
      );
    } catch (error, stack) {
      _log.warning('Failed to resolve a stream for the device', error, stack);
      return null;
    }
  }

  SubStreamModel? _textInstead(PlaybackModel model, SubStreamModel picked) =>
      textSubtitleLike(picked, model.mediaStreams?.subStreams.where((sub) => !sub.isLocalFile) ?? const []);

  static List<SubStreamModel> _textSubtitles(PlaybackModel model) => [
        for (final sub in model.mediaStreams?.subStreams ?? const <SubStreamModel>[])
          if (sub.index >= 0 && !sub.isLocalFile && sub.isText) sub,
      ];

  /// Carries out [plan] for [picked]: the subtitle that goes with the stream
  /// in its place, -1 for none.
  int _subtitleInstead(CastSubtitleStep plan, PlaybackModel model, SubStreamModel picked) {
    final text = _textInstead(model, picked);
    switch (plan) {
      case CastSubtitleStep.text when text != null:
        _markSubtitle(model.item.id, text.index);
        FladderSnack.show(_l10n.castSubtitleTextInstead);
        _log.info('The text subtitle ${text.index} goes in place of ${picked.index}, which the picture would be converted for');
        return text.index;
      case CastSubtitleStep.without:
        _markSubtitle(model.item.id, -1);
      default:
        unawaited(_askAboutSubtitle(
          CastSubtitleQuestion(itemId: model.item.id, subtitle: picked, text: text, losesHdr: _isHdr(model)),
        ));
    }
    return -1;
  }

  /// The whole file of [source] with Range support, as the app's own player
  /// fetches it.
  String _originalFileUrl(MediaSourceInfo source, {required bool audio}) => buildServerUrl(
        ref,
        pathSegments: [audio ? 'Audio' : 'Videos', source.id!, 'stream'],
        queryParameters: {
          'Static': 'true',
          'mediaSourceId': source.id,
          ...authQueryParameters(ref.read(userProvider)?.credentials.token),
          if (source.eTag != null) 'Tag': source.eTag,
          if (source.liveStreamId != null) 'LiveStreamId': source.liveStreamId,
        },
      );

  /// The container and codecs of [source], as [RemoteStream.format].
  static String _fileFormat(MediaSourceInfo source) {
    final streams = source.mediaStreams ?? const <MediaStream>[];
    final video = streams.firstWhereOrNull((stream) => stream.type == MediaStreamType.video);
    final audio = streams.firstWhereOrNull((stream) => stream.index == source.defaultAudioStreamIndex) ??
        streams.firstWhereOrNull((stream) => stream.type == MediaStreamType.audio);
    return [
      source.container,
      if (video != null) '${video.codec} ${video.profile} ${video.bitDepth}bit ${video.width}x${video.height}',
      audio?.codec,
    ].nonNulls.join('/');
  }

  /// Adopts a stream already running on the receiver: fetches the reported
  /// item, builds a playback model for it (without restarting the stream) and
  /// surfaces the bottom player bar so the app controls the existing cast.
  /// Returns whether the receiver was playing something.
  ///
  /// Something started from the app meanwhile - "Play on…", or any play
  /// while the device was still being asked - wins: the adoption stops
  /// rather than put the old item back over it.
  @visibleForTesting
  Future<bool> adoptRemotePlayback(ServerItemPlayer player) async {
    bool overtaken() {
      if (ref.read(playBackModel) == null) return false;
      _log.info('Something else started meanwhile - not adopting what the device played');
      return true;
    }

    try {
      final itemId = await player.waitForNowPlayingItem(const Duration(seconds: 4));
      if (itemId == null) return false;
      if (overtaken()) return true;
      _log.info('Adopting in-progress cast of item $itemId');

      final item = await ref.read(jellyApiProvider).itemOrNull(itemId);
      if (item == null || overtaken()) return true;

      final model = await ref.read(playbackModelHelper).createPlaybackModel(null, item);
      if (model == null || overtaken()) return true;

      ref.read(playBackModel.notifier).update((_) => model);
      // Future restarts (track/quality changes) must target the adopted item,
      // and the receiver's own queue behind it is the one the app plays too.
      ref.read(videoPlayerProvider).pointReceiverAt(player, model);
      ref.read(mediaPlaybackProvider.notifier).update(
            (s) => s.copyWith(state: VideoPlayerState.minimized, buffering: false),
          );
    } catch (error, stack) {
      _log.warning('Failed to adopt remote playback', error, stack);
    }
    return true;
  }

  /// Stops casting and goes on locally, playing or paused as the cast was. Surfaces a `disconnecting`
  /// state because closing the remote session (e.g. UPnP Stop to a DLNA
  /// renderer) can take a moment — the picker shows progress instead of
  /// looking frozen.
  ///
  /// Must always land on `idle`: `connect` refuses to run while the status is
  /// `connecting`/`disconnecting`, so a disconnect that never resolves would
  /// wedge casting for the rest of the app session.
  ///
  /// [external] is a session that ended without anyone here asking (see
  /// [handleExternalCastEnd]): the video comes back paused.
  Future<void> disconnect({bool external = false}) async {
    if (state.status == CastConnectionStatus.disconnecting) return;
    final wasAirPlay = _activeKind == RemoteDeviceKind.airplay;
    state = state.copyWith(status: CastConnectionStatus.disconnecting);
    _activeKind = null;
    _activeReceiverPlayer = null;
    _forgetDesktopSession();
    try {
      await ref.read(videoPlayerProvider).stopCasting(startPlaying: !external, keepPaused: true);
      // Tearing down our AVPlayer doesn't deselect the system AirPlay route, so
      // local playback would keep routing its audio to the Apple TV. Ask the
      // native side to release the route so playback returns to the device.
      if (wasAirPlay) await _endAirPlay();
    } catch (error, stack) {
      _log.warning('Disconnect did not complete cleanly', error, stack);
    } finally {
      _resetToIdle();
    }
  }

  /// Disconnects and leaves the device playing (when it can play on without
  /// this app); the app keeps nothing loaded. For closing the app, and for
  /// "keep watching on the TV" in the picker. A desktop session stays
  /// remembered, so the next start of the app picks it back up.
  Future<void> leave() async {
    if (state.status == CastConnectionStatus.disconnecting || state.status == CastConnectionStatus.idle) return;
    final device = state.connectedDeviceName;
    if (device != null) _leftCast = (device: device, item: ref.read(playBackModel)?.item.id);
    state = state.copyWith(status: CastConnectionStatus.disconnecting);
    final wasAirPlay = _activeKind == RemoteDeviceKind.airplay;
    _activeKind = null;
    _activeReceiverPlayer = null;
    try {
      await ref.read(videoPlayerProvider).leaveCasting();
      if (wasAirPlay) await _endAirPlay();
    } catch (error, stack) {
      _log.warning('Leaving the cast did not complete cleanly', error, stack);
    } finally {
      _resetToIdle();
    }
  }

  /// Fresh state rather than copyWith: copyWith's `?? this.x` semantics can't
  /// clear connectedDeviceName/Id, and a stale device id makes the picker
  /// treat a later failed reconnect as a success (its pop check compares
  /// against connectedDeviceId).
  void _resetToIdle() {
    _streamCheck?.cancel();
    _airPlayer = null;
    _stopWatchingFeed?.call();
    _stopWatchingFeed = null;
    _drawSubtitles = null;
    _subtitleAsked = null;
    _convertedAnyway = null;
    state = CastState(
      devices: state.devices,
      discovering: state.discovering,
      status: CastConnectionStatus.idle,
    );
  }

  /// Called when a cast session ends outside the app (e.g. the user stops it
  /// from Chrome's own cast UI). Tears down our casting state so the app stops
  /// believing it's still casting. Guarded so our own [disconnect] (which also
  /// ends the session) doesn't re-enter.
  @visibleForTesting
  void handleExternalCastEnd() {
    if (state.status == CastConnectionStatus.idle || state.status == CastConnectionStatus.disconnecting) return;
    if (state.connectedDeviceName case final device?) {
      final interrupted = _away && state.feed == RemoteFeed.throughApp;
      void tell() => unawaited(_tellWhyEnded(device, interrupted: interrupted));
      _unseen ? _owedWord = tell : tell();
    }
    _log.info('Cast session ended externally — putting the video back here, paused');
    unawaited(disconnect(external: true));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _castSessionSub?.cancel();
    _castDevicesSub?.cancel();
    _streamCheck?.cancel();
    _backSoon?.cancel();
    _stopWatchingFeed?.call();
    super.dispose();
  }
}
