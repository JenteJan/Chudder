import 'package:flutter/foundation.dart';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart' show ImageProvider;

import 'package:flutter_chrome_cast/entities/cast_device.dart';

import 'package:chudder/wrappers/players/cast/airplay_receiver.dart';
import 'package:chudder/wrappers/players/cast/desktop/cast_mdns_discovery.dart';
import 'package:chudder/wrappers/players/dlna_discovery.dart';
import 'package:chudder/wrappers/players/jellyfin_session_target.dart';

enum RemoteDeviceKind { chromecast, dlna, airplay, jellyfinSession }

/// A unified "play to" target shown in the device picker, backing a Chromecast
/// receiver (native SDK on mobile, Cast Web Sender on web), a DLNA/UPnP
/// renderer, AirPlay, or another Jellyfin app signed in to the account.
class RemoteDevice {
  final RemoteDeviceKind kind;
  final String id;
  final String name;
  final GoogleCastDevice? cast;
  final DlnaRenderer? dlna;

  /// Set for another Jellyfin app's session (a PC, phone, browser, TV or
  /// another Chudder) that takes remote control.
  final JellyfinSessionTarget? session;

  /// Set for Chromecasts found by mDNS on desktop, where there's no Cast SDK to
  /// hand us a [GoogleCastDevice].
  final CastDeviceInfo? desktopCast;

  /// What was found on the network that takes AirPlay; empty for the rest.
  final List<AirPlayReceiver> airplay;

  RemoteDevice.chromecast(GoogleCastDevice device)
      : airplay = const [],
        kind = RemoteDeviceKind.chromecast,
        id = 'cast:${device.deviceID}',
        name = device.friendlyName,
        cast = device,
        desktopCast = null,
        dlna = null,
        session = null;

  /// Desktop: a Chromecast discovered over mDNS and driven by our own CASTV2
  /// client. Same [RemoteDeviceKind] as the SDK-backed entry, so the picker and
  /// connect flow don't need to care which platform found it.
  RemoteDevice.desktopChromecast(CastDeviceInfo device)
      : airplay = const [],
        kind = RemoteDeviceKind.chromecast,
        id = 'cast:${device.id}',
        name = device.name,
        cast = null,
        desktopCast = device,
        dlna = null,
        session = null;

  /// Web: a single Chromecast entry. The Cast Web Sender owns device discovery
  /// (Chrome's own picker pops on connect), so there's nothing to enumerate.
  RemoteDevice.webCast()
      : airplay = const [],
        kind = RemoteDeviceKind.chromecast,
        id = 'cast-web',
        name = 'Chromecast',
        cast = null,
        desktopCast = null,
        dlna = null,
        session = null;

  RemoteDevice.dlna(DlnaRenderer renderer)
      : airplay = const [],
        kind = RemoteDeviceKind.dlna,
        id = 'dlna:${renderer.id}',
        name = renderer.name,
        cast = null,
        desktopCast = null,
        dlna = renderer,
        session = null;

  /// A synthetic "play to AirPlay" target (iOS/macOS). There's no per-device
  /// discovery here — selecting it swaps in an `AVPlayer`-backed player; the
  /// user then picks the actual Apple TV via the system AirPlay picker.
  /// [airplay] are the devices that list is about.
  RemoteDevice.airplay({this.airplay = const []})
      : kind = RemoteDeviceKind.airplay,
        id = 'airplay',
        name = 'AirPlay',
        cast = null,
        desktopCast = null,
        dlna = null,
        session = null;

  /// Another Jellyfin app of the account's, controlled through the server.
  RemoteDevice.jellyfinSession(JellyfinSessionTarget target)
      : airplay = const [],
        kind = RemoteDeviceKind.jellyfinSession,
        id = 'session:${target.deviceId}',
        name = target.deviceName,
        cast = null,
        desktopCast = null,
        dlna = null,
        session = target;
}

/// Whether a cast device's volume can be set from here.
enum RemoteVolumeControl {
  /// Not known (yet): the app behaves as it always has and offers volume.
  unknown,

  /// The device takes volume commands.
  adjustable,

  /// The device only takes "up" and "down": no level can be set, and none is
  /// known. Its player is a [StepsVolume].
  steps,

  /// The device's volume is fixed - a Google TV whose sound the television
  /// or an amplifier over CEC owns, a DLNA renderer without RenderingControl.
  /// No volume control is offered and the volume keys don't pretend.
  fixed;

  /// From a Cast `RECEIVER_STATUS` volume's `controlType`: `attenuation` and
  /// `master` can be set, `fixed` cannot.
  static RemoteVolumeControl fromCastControlType(Object? controlType) => switch (controlType) {
    'fixed' => RemoteVolumeControl.fixed,
    'attenuation' || 'master' => RemoteVolumeControl.adjustable,
    _ => RemoteVolumeControl.unknown,
  };
}

/// How a device gets what it plays: [direct]ly from the server, whatever
/// becomes of this app, or passed on by this app, without which it stops.
enum RemoteFeed { direct, throughApp }

/// A remote player whose stream this app picks, and may have to pass on.
abstract interface class FedPlayer {
  /// How the device gets what it plays now; null while that is not known.
  ValueListenable<RemoteFeed?> get feed;
}

/// A remote player that starts the device's receiver anew when its picture is
/// gone, which takes a while with nothing to see.
abstract interface class BringsPictureBack {
  /// Called as it begins.
  abstract void Function()? onBringingBack;
}

/// A player that says whether its volume can be set: every [RemotePlayer], and
/// the local one, whose passed-through sound has none (see PassthroughVolume).
abstract interface class SaysVolumeControl {
  ValueListenable<RemoteVolumeControl> get volumeControl;
}

/// A player whose device takes its volume a step at a time.
abstract interface class StepsVolume {
  Future<void> stepVolume({required bool up});
}

/// Never changes: for players that cannot tell.
final ValueListenable<RemoteVolumeControl> unknownVolumeControl = ValueNotifier(RemoteVolumeControl.unknown);

/// Implemented by the remote [BasePlayer]s (Chromecast / DLNA / AirPlay) so the
/// playback wrapper can surface the connected device name regardless of
/// protocol.
abstract class RemotePlayer implements SaysVolumeControl {
  String get deviceName;

  /// Whether the remote device maintains its own playback session with the
  /// Jellyfin server (registering capabilities and reporting start/progress/
  /// stop itself). When true, the phone must suppress its own session
  /// reporting or the server sees two conflicting sessions for the same item.
  ///
  /// True for the Jellyfin Cast receiver; false for the default Cast receiver,
  /// AirPlay and DLNA renderers, which just pull a stream — there the phone
  /// remains the only reporter, so watched-state still updates.
  bool get reportsOwnProgress;

  /// The receiver's current device volume (0–100) when it reports one, so the
  /// phone's volume keys and media-session slider can track it. Null when the
  /// device doesn't report volume.
  int? get remoteVolumeLevel => null;

  /// Whether the device's volume can be set from here, as far as it has said.
  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => unknownVolumeControl;

  /// Whether [leave] really leaves the device playing. False where the stream
  /// depends on this app staying around (DLNA through the on-device proxy,
  /// AirPlay's in-process player).
  bool get canLeavePlaying => false;

  /// Whether the device is being sent a transcode rather than the file
  /// itself, where this app is the one that knows because it built the
  /// stream. Null where the device arranges its own with the server (the
  /// Jellyfin receiver), or nothing is loaded yet.
  bool? get transcoding => null;

  /// Disconnects from the device without stopping it, when [canLeavePlaying].
  /// Afterwards `dispose` only releases what is left. Players that cannot
  /// leave the device playing simply end the session.
  Future<void> leave();
}

/// A remote player that plays the server's item itself and reports it to the
/// server on its own: the Jellyfin Cast receiver, and another Jellyfin app
/// under remote control. The app hands it an item with its queue and tracks,
/// follows it when it moves on by itself, and picks up what it already plays.
abstract class ServerItemPlayer implements RemotePlayer {
  /// The tracks the device says it plays, for the app to show those.
  ReportedTracks get reportedTracks;

  /// Called when the device moves to another item by itself - the next in its
  /// queue after one ended, or a skip there - so the app can show what really
  /// plays. The app answers by pointing the player at it ([updateItem]).
  abstract Future<void> Function(String itemId)? onReceiverChangedItem;

  /// Called when the device went on to what followed in the queue it was given,
  /// and the queue was changed here since: the app plays its own next item
  /// there, or stops it when nothing follows any more.
  abstract Future<void> Function()? onQueueOutdated;

  /// What follows the item that plays was changed here. The device keeps the
  /// queue it has until it is sent another item.
  void updateUpcoming(List<Map<String, dynamic>> upcoming);

  /// Points the player at a new item: the user started different media
  /// mid-cast, or the device moved on and the app is catching up. [upcoming]
  /// is the queue to hand the device with the next item sent from here.
  /// [maxBitrate] is the quality of this item, for a device that takes one.
  void updateItem({
    required Map<String, dynamic> itemStub,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int? maxBitrate,
    ImageProvider? image,
    List<Map<String, dynamic>> upcoming = const [],
  });

  /// The device started the current item by itself; once it says which
  /// tracks it plays, a difference from the ones the app chose is put right.
  void checkReceiverTracks();

  /// The item the device reports it plays, or null when it plays nothing
  /// within [timeout] (used to pick up a running playback).
  Future<String?> waitForNowPlayingItem(Duration timeout);
}

/// What a device says it plays; a track null where it says nothing of it.
typedef DeviceTracks = ({String itemId, String? mediaSourceId, int? audio, int? subtitle});

/// Hands on the tracks a device reports when they are news: someone there
/// picked another. What it said before a pick made here is not, however long
/// it goes on saying it, and nor is anything just after one: a tick put back
/// for a moment looks like a pick that failed.
class ReportedTracks {
  /// Shows them. False when they are not of what the app shows, or not now:
  /// they are news still.
  bool Function(DeviceTracks tracks)? onReported;

  @visibleForTesting
  static const hold = Duration(seconds: 5);

  DeviceTracks? _known;
  DateTime? _heldUntil;

  /// This app sent the device a track, or an item with its tracks.
  void sent() => _heldUntil = clock.now().add(hold);

  void reported(DeviceTracks tracks) {
    if (tracks == _known) return;
    if (_heldUntil case final until? when clock.now().isBefore(until)) return;
    if (onReported?.call(tracks) ?? false) _known = tracks;
  }
}
