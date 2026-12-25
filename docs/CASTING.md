# Casting

How casting works in Chudder: which player drives which device, who decides
what the server sends, and the limits of each path. The findings about
Jellyfin's receiver (sections 2, 5 and 6) date from the first version in June
2026 and still hold.

---

## 1. Architecture overview

Casting hands the current playback to a remote device by swapping the active
`BasePlayer` inside `MediaControlsWrapper`. The controls, the progress
reporting and the playback model keep working against the same interface.

| Path | Player | Who picks the stream |
|---|---|---|
| Chromecast, Jellyfin's receiver (`F007D354`) | `jellyfin_receiver_player.dart` | The receiver, with its own profile |
| Chromecast, Google's receiver (`CC1AD845`), with "Cast with Google's player" on | `cast_media_player.dart` | Chudder |
| DLNA / UPnP | `dlna_player.dart` | Chudder |
| AirPlay (iOS, macOS) | `airplay_video_player.dart` | Chudder, always a conversion |
| Another Jellyfin app | `jellyfin_session_player.dart` | That app |

A Chromecast is reached through Google's SDK on Android and iOS, through
Chudder's own Cast v2 connection on Windows, macOS and Linux
(`cast/desktop`), and through the browser on the web (`cast/web`, Jellyfin's
receiver only).

### What a device is sent

Shared by Google's receiver and DLNA:

- `lib/profiles/cast_devices.dart` says what a model can play, as a start.
- The settings page "What each device plays" adds to that: the outcome of the
  format test (`format_tester.dart`) and the choices made by hand
  (`format_choices.dart`).
- `lib/profiles/cast_stream_plan.dart` turns it into steps: the original file,
  the original picture with only the sound converted, and last a conversion
  every device plays. A device that does not play one step gets the next, and
  the next episode of the same format starts where that ended.
- `lib/profiles/cast_subtitle_plan.dart` weighs a subtitle that can only be
  drawn into the picture: that costs a conversion, and HDR. The setting is to
  keep the quality, to always show it, or to be asked.
- `lib/wrappers/players/local_media_proxy.dart` serves the file to a device
  that cannot fetch it from the server itself. While it does, Chudder has to
  stay open.

### Discovery

Two scans run in parallel from `CastNotifier.discover()`:

- **Chromecast**: native Cast SDK (mDNS) via `flutter_chrome_cast`. Requires a
  Wi-Fi **multicast lock** on Android (acquired over a small MethodChannel) or
  discovery silently finds nothing.
- **DLNA**: hand-rolled SSDP M-SEARCH. Must search **both**
  `urn:schemas-upnp-org:device:MediaRenderer:1` *and* `ssdp:all` — LG webOS TVs
  only answer `ssdp:all`. Devices without an AVTransport service are filtered
  out (a Chromecast also answers SSDP via its DIAL endpoint but is not a DLNA
  renderer).

---

## 2. How the Jellyfin-receiver path works (the active one)

This mirrors what the official Jellyfin web/Android apps do.

1. The Cast SDK is initialized with app id `F007D354`. Connecting to a device
   launches the Jellyfin Cast receiver (a web app) on the Chromecast.
2. All communication happens on the custom namespace
   **`urn:x-cast:com.connectsdk`** as JSON, sent through a MethodChannel
   (`uk.jentejan.chudder/cast`) to native code, which uses
   `CastSession.sendMessage()` / `setMessageReceivedCallbacks()`. The
   `flutter_chrome_cast` plugin has **no custom-message API**, hence the bridge;
   both sides use the same `CastContext.getSharedInstance()` singleton so the
   session is shared.
3. Every message is a full envelope — the receiver is stateless about
   credentials and needs them **on every command**:

   ```json
   {
     "command": "PlayNow",
     "options": { "items": [<item stub>], "startPositionTicks": 0, "startIndex": 0 },
     "userId": "...", "deviceId": "...", "accessToken": "...",
     "serverAddress": "https://...", "serverId": "...",
     "serverVersion": "", "receiverName": "<device name>"
   }
   ```

   The item stub needs `{Id, ServerId, Name, Type, MediaType, IsFolder}` with
   **PascalCase `Type`** (`"Episode"`, not `"episode"` — use the swagger enum's
   `.value`, not `.name`). Wrong casing doesn't break playback (the receiver
   falls back to playing the stub by Id) but disables its next-episode logic.
4. The receiver does its own `PlaybackInfo` + transcode negotiation against the
   server and plays the result. **We never see or choose the stream URL.**
5. **PlayNow must be retried.** The receiver's web app registers its message
   listener a beat after the Cast session reports connected; a PlayNow sent
   immediately (we measured 33 ms after connect) is silently dropped —
   `sendMessage` still returns success because delivery-to-device succeeded.
   We retry every 2 s (max 8) until the receiver sends *anything* back.
6. Receiver → sender status messages look like:

   ```json
   { "type": "playbackstart" | "playstatechange" | "playbackprogress",
     "data": {
       "PlayState": { "IsPaused": false, "PositionTicks": 149310000,
                      "CanSeek": true, "AudioStreamIndex": 1,
                      "SubtitleStreamIndex": -1, "VolumeLevel": 100,
                      "PlayMethod": "Transcode", "PlaySessionId": "..." },
       "NowPlayingItem": { "Id": "...", "RunTimeTicks": 13466790000,
                           "Chapters": [...], "MediaStreams": [...] }
     } }
   ```

   Everything is nested under `data.PlayState` / `data.NowPlayingItem` (ticks =
   100 ns units). Progress arrives only **every few seconds**, so the phone runs
   a 1 s local ticker between reports to keep the scrubber smooth, re-anchoring
   on each report.
7. **Replies are unicast, not broadcast.** The receiver replies to
   `window.senderId`, which it only learns *from a received message*. A
   receiver that never got a message is totally silent — silence does not
   distinguish "message never arrived" from "receiver chose not to reply"
   (e.g. `Identify` while idle is handled silently by design).

### Receiver protocol command set

`PlayNow / PlayNext / PlayLast / Pause / Unpause / PlayPause / Stop /
Seek {position: seconds} / SetAudioStreamIndex / SetSubtitleStreamIndex /
SetRepeatMode / NextTrack / PreviousTrack / Identify / DisplayContent /
Shuffle / InstantMix / Mute / Unmute / VolumeUp / VolumeDown / SetVolume`

⚠️ The volume/mute handlers are **stubs in the receiver** ("implemented on the
sender") — volume must go through the Cast SDK's device volume, not the
protocol.

---

## 3. Hard limits

### Changing receivers on a phone

Google's SDK works with one receiver at a time. Chudder sets it when
"Cast with Google's player" is turned on or off; a session of the old receiver has to
end first (`cast_session_start.dart`).

### Receiver hardware floor

The Jellyfin receiver is a modern JS bundle (Vite/ES2020 + Shaka); upstream
documents it as unsupported on **1st-gen Chromecasts (2013)** — the splash can
render while the JS never initializes, so messages are silently dropped. The
default receiver (`CC1AD845`) is a tiny native player and runs on everything;
that's the reason the fallback path exists.

⚠️ **Correction from testing:** don't identify the generation via
`device-desc.xml` / `eureka_info` `modelName` — a confirmed-working **3rd-gen**
device also reports `"Eureka Dongle"`, so that string is not a generation
indicator. During development this misled us into blaming hardware when the
actual cause was network-level blocking (next section). If the receiver loads
but never responds, **rule out server reachability from the TV before blaming
the device** — the two failures look identical.

### The receiver fetches the server directly — network reachability is on the TV

With the custom receiver, the **Chromecast itself** must be able to resolve and
reach `serverAddress`. Failures here look identical to a dead receiver: logo
shows, nothing plays, no error anywhere. Found in practice (and these broke the
*official* Jellyfin app too):

- **Chromecasts hardcode Google DNS (8.8.8.8)** and ignore DHCP/router DNS.
  A split-horizon DNS setup (a local resolver like AdGuard/Pi-hole mapping the
  domain to a LAN IP) does not apply to the Chromecast — it resolves the
  public IP.
- Routed through a **VPN client on the router**, the Chromecast exits from the
  VPN's IP; combined with a **reverse-proxy IP allowlist**, the receiver's
  requests were rejected.
- A useful probe: the receiver calls `POST /Sessions/Capabilities/Full` on the
  first valid message — **if no new device appears in the Jellyfin dashboard,
  the receiver never reached the server** (or never got the message).
- Typical consumer routers cannot DNAT port 53, so the DNS bypass can't be
  fixed on that hardware; it needs a real firewall or accepting the public
  path (allowlist the LAN/VPN egress).

The default-receiver + proxy path sidesteps all of this: the TV only talks to
the phone over the LAN; the phone (which demonstrably reaches the server) does
the HTTPS fetch. Old devices also have stale CA stores / TLS stacks — plain
HTTP from the phone avoids that class of failure too.

### Transcode-start latency

Casting spins up a fresh server-side transcode; first frames can take 15–30 s.
Watchdogs/timeouts must allow for this (we use 45 s before declaring failure).

### Misc

- `setResumeSavedSession(true)` + reconnection service are baked into the
  plugin's CastOptions; a previous session can be silently rejoined.
- An active Bluetooth audio route (headphones) can make the *first* connect
  attempt flaky (`Skip setBluetoothA2dpOn`); retrying connects fine.
- **iOS prerequisites** wired in this branch: bumped `IPHONEOS_DEPLOYMENT_TARGET`
  to 15 (Cast SDK requirement), added `NSLocalNetworkUsageDescription` + the
  `_googlecast._tcp` (and receiver-specific `_F007D354._googlecast._tcp`,
  `_CC1AD845._googlecast._tcp`) Bonjour services to `Info.plist`, and added the
  `com.apple.developer.networking.multicast` entitlement (also required for
  DLNA SSDP). Apple gates the multicast entitlement: works immediately for
  dev/TestFlight, requires their request form for App Store.

### AirPlay

Only `AVPlayer` sends video over AirPlay, so the film moves from mpv to an
`AVPlayer` on this device, which plays a conversion made by the server (HLS,
H.264 and stereo AAC, at most 20 Mbps). Subtitles are drawn into the picture;
another track means a new conversion. The film waits until a television has
been chosen in the system's own picker.

---

## 4. How much control do we have over the player?

With the **Jellyfin receiver**, the receiver is the player; we are a remote
control. Mapping of `BasePlayer` operations:

| Operation | Mechanism | Fidelity |
|---|---|---|
| load | `PlayNow` (+ retry) | Good; receiver picks stream/quality itself |
| play/pause | `Unpause`/`Pause`, optimistic local state, confirmed by `playstatechange` | Good |
| seek | `Seek {seconds}` | Good (server-side transcode seek) |
| position | `playbackprogress` every few seconds + 1 s local interpolation | ~±2 s accuracy |
| duration | `NowPlayingItem.RunTimeTicks` | Exact |
| audio/sub tracks | `SetAudioStreamIndex` / `SetSubtitleStreamIndex` | Receiver re-negotiates stream |
| volume | **Not via protocol** (receiver stubs): the device's own volume, over the Cast connection | Good |
| playback rate | **No protocol command** — not possible on this path | None |
| screenshots/subtitle overlay | n/a remotely | None |

What we *cannot* control on the custom-receiver path: the stream selection
(bitrate/codec decisions happen receiver-side via its own device profile),
playback rate, and frame-accurate position.

With **Google's receiver** control inverts: Chudder picks the stream and hears
from the receiver what it plays. A text subtitle goes along as a track of its
own, in the app's subtitle style. Another audio track may need a new stream.

### Session identity (matters for everything server-side)

- **Custom receiver**: the Chromecast registers **its own session** with the
  server (own capabilities, own progress reporting, own `PlaySessionId`). The
  server sees playback happening on "Chromecast", not on the phone. The phone's
  own progress reports should be suppressed while casting or the server sees
  two contradictory sessions for the same item.
- **Default receiver/DLNA**: the server only sees a transcode being pulled; the
  *phone* must keep reporting progress for watched-state to update.

---

## 5. SyncPlay implications

SyncPlay group membership is **per server session**, and precise sync needs
tight control of position/rate. Consequences:

- **Custom receiver path**: the Chromecast is its own session, so *the phone's*
  SyncPlay membership doesn't make the TV synced. The Jellyfin receiver app has
  **no SyncPlay support** — it ignores group play-state. Conceptually the group
  would have to enroll the *receiver's* session and the receiver would need to
  implement SyncPlay's clock/seek discipline; that's an upstream
  jellyfin-chromecast feature, not something a sender can bolt on.
- **Sender-driven approximation**: the phone could stay in the SyncPlay group
  and translate group commands into `Pause`/`Unpause`/`Seek` toward the
  receiver. Workable for casual "watch together", but the control loop is
  coarse: position reports every few seconds, seek granularity of 1 s,
  transcode restart latency on every corrective seek. Sub-second sync is not
  achievable; expect ±2–5 s drift.
- **Mutual exclusion is the sane v1**: entering a SyncPlay group while casting
  (or casting while in a group) should prompt to leave one. The
  `MediaControlsWrapper` player-swap is the natural enforcement point.
- DLNA is strictly worse (some renderers ignore seek entirely, position polling
  is SOAP `GetPositionInfo`) — never try to sync a DLNA renderer.

---

## 6. Other notable findings

- **`sendMessage success=true` ≠ delivered to the app.** Cast SDK success means
  the frame reached the *device*. If no listener is registered for the
  namespace (receiver still loading, receiver JS dead, wrong receiver), it
  vanishes without error. Design every send-side flow around acknowledgement,
  not send success.
- **Debugging a published receiver is blind.** No console access to Jellyfin's
  hosted receiver. The observable side-channels, in order of usefulness:
  device appearing in the Jellyfin dashboard (`postFullCapabilities`), receiver
  status messages, server access logs, and `eureka_info` for hardware identity.
- **Isolation test pattern that paid off**: cast a known-good public HLS URL
  (Apple's bipbop) through the default receiver. It separates
  device/SDK/network problems from server/stream problems in one move.
- **DLNA specifics**: many renderers can't fetch HTTPS, so the file goes
  through the proxy. Seeking needs `DLNA.ORG_OP=01` and flags in both the DIDL
  `protocolInfo` and the `contentFeatures.dlna.org` header, plus Range support.
  webOS needs `REL_TIME` seek with zero-padded `hh:mm:ss`, and an answered
  command is not always a followed one: the player asks again.
- **The proxy** binds an ephemeral port on `anyIPv4`, picks the phone's private
  LAN IP, forwards Range/HEAD, and adds DLNA + CORS headers. It serves exactly
  one upstream at a time (`?t=` token busts renderer caches). HLS is *not*
  proxyable as-is (playlists carry absolute server URLs — would need rewriting);
  that's why the default-receiver path requests a **progressive MP4** transcode.
