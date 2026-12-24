import 'package:flutter/foundation.dart';

import 'package:chudder/wrappers/players/remote_device.dart';

/// A change in the link between this sender and the receiver, reported by the
/// transport that owns the link (the Cast SDK's session listener, the desktop
/// socket, the Cast Web Sender's session state).
enum CastLinkEvent {
  /// The link dropped for a moment (network blip, app frozen in the
  /// background) and the transport is trying to get it back. Nothing is torn
  /// down: the receiver keeps playing meanwhile.
  suspended,

  /// The link is back after [suspended]. The receiver may have moved on in the
  /// meantime, so its state has to be asked for again.
  resumed,

  /// The session is over: the receiver app closed, another app took the
  /// device.
  ended,

  /// The link could not be restored, so the session is over for this app. What
  /// the device has it may play on.
  lost;

  bool get isOver => this == ended || this == lost;
}

/// A transport that can ask the device what the media it plays is doing. The
/// answer comes among the messages, as a `MEDIA_STATUS`.
abstract interface class AsksMediaStatus {
  Future<void> askMediaStatus();
}

/// A transport that can start the receiver app on the device anew without the
/// cast being over for it.
abstract interface class RestartsReceiver {
  /// Whether it can now: not while the link is down.
  bool get canRestart;

  /// Stops the app and starts it again. The device is asked first whether that
  /// is still ours: one that someone else took meanwhile, unheard, is left
  /// alone. False when it did not come back or is not ours any more, and then a
  /// [CastLinkEvent.ended] says that the session is over.
  Future<bool> restartReceiver();
}

/// The transport for talking to the Jellyfin Cast receiver over its custom
/// namespace — the *only* thing that differs between the native (mobile),
/// desktop and web Cast senders. All the receiver-control logic (PlayNow
/// retry, position ticker, message → state, track-switch restart) is shared in
/// `JellyfinReceiverPlayer`.
abstract class CastMessageTransport {
  /// Raw JSON messages received from the receiver on the Jellyfin namespace.
  Stream<String> get messages;

  /// Suspensions, resumptions and the end of the session.
  Stream<CastLinkEvent> get linkEvents;

  /// Sends a JSON envelope to the receiver on the Jellyfin namespace.
  Future<void> sendMessage(String json);

  /// Sets the Cast device volume (0.0–1.0). The receiver protocol's own volume
  /// commands are stubs, so volume goes through the SDK / session.
  Future<void> setVolume(double level);

  /// Whether the device's volume can be set at all, from its receiver status
  /// where the transport sees it.
  ValueListenable<RemoteVolumeControl> get volumeControl;

  /// Asks the device again where the answer is not pushed (the native SDK).
  Future<void> refreshVolumeControl();

  /// Ends this sender's part in the session and releases the transport.
  ///
  /// With [stopReceiver] the receiver app is closed as well — the user chose to
  /// stop casting. Without it only this sender goes: the TV keeps playing,
  /// which is what leaving the app must do (Google's sender checklist), and
  /// what another sender that took the device over needs.
  Future<void> close({required bool stopReceiver});
}
