import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:clock/clock.dart' as time;
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:logging/logging.dart';

import 'package:chudder/models/subtitles/subtitle_text_tools.dart';

final _log = Logger('Cast.proxy');

/// DLNA content feature flags advertised to the renderer. `DLNA.ORG_OP=01`
/// signals byte-range seek support (so the TV shows a working seek bar); the
/// FLAGS mark the content as seekable streaming. Sent both in the DIDL
/// protocolInfo and as the `contentFeatures.dlna.org` HTTP header.
const dlnaOrgContentFeatures = 'DLNA.ORG_OP=01;DLNA.ORG_FLAGS=01700000000000000000000000000000';

/// A tiny on-device HTTP server that re-serves a (typically HTTPS) Jellyfin
/// stream to a DLNA renderer over plain HTTP on the phone's LAN address.
///
/// DLNA renderers such as webOS/Tizen TVs frequently can't fetch an HTTPS URL
/// (no TLS in the renderer, won't follow redirects). Proxying through the phone
/// means casting works with zero server configuration: the TV always gets a
/// plain-http, directly-reachable, range-capable URL.
class LocalMediaProxy {
  HttpServer? _server;
  String? _upstreamUrl;

  /// Upstream for the `/sub.srt` route — a subtitle sidecar served next to the
  /// media so renderers that honor CaptionInfoEx (LG/Samsung) can fetch it
  /// over the same plain-http host. Null when the current item has none.
  String? subtitleUpstreamUrl;

  /// The sidecar's text itself, served instead of [subtitleUpstreamUrl]'s: a
  /// subtitle corrected while playing, which exists only here.
  String? subtitleText;

  /// Where in the film the stream begins that the sidecar goes with.
  Duration subtitleStart = Duration.zero;

  /// The server's playlist of the whole film. Its pieces the server gives only
  /// to who is signed in, so they come through here ([_piecesHere]), or the
  /// renderer is told their full address with the sign-in in it. What a
  /// Chromecast was told to play anyone on the network can read; what is in
  /// this playlist only the renderer.
  String? playlistUpstreamUrl;
  bool _piecesHere = true;

  /// The one the playlist is for: known from the start, or else the first to
  /// ask for it.
  String? _playlistFor;

  /// The renderer got a playlist to read, so what it makes of it is its own.
  bool playlistGiven = false;
  /// Upstream for the `/art.jpg` route: the picture a renderer shows beside
  /// what it plays. Null when there is none.
  String? artUpstreamUrl;
  final HttpClient _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);

  /// Content type discovered from the upstream (used for DIDL metadata).
  String contentType = 'video/mp4';
  int _token = 0;

  /// Random first path segment of every URL handed to a renderer. The server
  /// listens on all interfaces (a renderer can sit on any of them) and the
  /// stream it relays is fetched with the user's credentials, so without it
  /// anyone on the same Wi-Fi, VPN or Tailscale net could watch along by
  /// guessing the port. Renewed for every item.
  String _secret = '';

  static final _random = Random.secure();

  static String _newSecret() => List.generate(16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

  bool get isRunning => _server != null;

  /// [srt] as WebVTT, the only text subtitles a Chromecast reads: the header,
  /// and the decimal comma of its times written as a point.
  static String srtToVtt(String srt) {
    final time = RegExp(r'(\d{1,2}:\d{2}:\d{2}),(\d{3})');
    final body = srt.replaceAll('\r\n', '\n').replaceAll('\uFEFF', '').split('\n').map(
          (line) => line.contains('-->') ? line.replaceAllMapped(time, (m) => '${m[1]}.${m[2]}') : line,
        );
    return 'WEBVTT\n\n${body.join('\n').trimLeft()}';
  }

  /// The same sidecar as WebVTT, for a Chromecast.
  String vttUrlFor(Uri mediaUrl) => mediaUrl.replace(path: '/$_secret/sub.vtt', query: 't=$_token').toString();

  /// The address of the playlist at [playlistUpstreamUrl], for [renderer] alone.
  /// Its pieces come through here too, unless they are to come [fromServer].
  String playlistUrlFor(Uri mediaUrl, {String? renderer, bool fromServer = false}) {
    _piecesHere = !fromServer;
    _playlistFor = renderer;
    return mediaUrl.replace(path: '/$_secret/master.m3u8', query: 't=$_token').toString();
  }

  /// [playlist] from [address] as it can be read from elsewhere: the playlists
  /// it names through [inner], and every other piece by its full address, or
  /// with [here] by one of this proxy's, without the sign-in.
  static String playlistFrom(String playlist, Uri address, {required String inner, bool here = false}) {
    String full(String uri) => here
        ? 'piece?of=${Uri.encodeQueryComponent(uri.replaceAll(_signIn, ''))}'
        : address.resolve(uri).toString();
    final named = RegExp('URI="([^"]*)"');
    return playlist
        .split('\n')
        .map((line) => line.trimRight())
        .map(
          (line) => switch (line) {
            '' => line,
            _ when line.startsWith('#') =>
              line
                  .replaceAllMapped(named, (m) => 'URI="${full(m[1]!)}"')
                  .replaceAllMapped(_avcLevel, (m) => int.parse(m[2]!, radix: 16) > 0x29 ? '${m[1]}29' : m[0]!),
            _ when Uri.parse(line).path.toLowerCase().endsWith('.m3u8') => inner,
            _ => full(line),
          },
        )
        .join('\n');
  }

  static final _signIn = RegExp('[?&]api_?key=[^&]*', caseSensitive: false);

  /// The address at the server of the piece [request] is for, when it is one of
  /// the playlist's.
  String? _pieceOf(HttpRequest request) {
    final playlist = Uri.tryParse(playlistUpstreamUrl ?? '');
    final name = request.uri.queryParameters['of'];
    if (playlist == null || name == null || !_piecesHere) return null;
    final piece = playlist.resolve(name);
    final folder = playlist.resolve('hls1/').path;
    if (piece.origin != playlist.origin || !piece.path.startsWith(folder)) return null;
    final signIn = _signIn.firstMatch(playlist.query.isEmpty ? '' : '?${playlist.query}')?[0]?.substring(1);
    if (signIn == null) return piece.toString();
    return piece.replace(query: piece.hasQuery ? '${piece.query}&$signIn' : signIn).toString();
  }

  /// The level in the name of an H.264 picture. Many files are marked far above
  /// what they need, and a Chromecast turns those down by the name alone, while
  /// it plays the picture: up to 4.1 it takes the name.
  static final _avcLevel = RegExp(r'(avc[13]\.[0-9a-f]{4})([0-9a-f]{2})', caseSensitive: false);

  /// How long the server may be away before the renderer hears of it: it gives
  /// up the whole film over one piece it did not get, with a minute of it still
  /// to play.
  @visibleForTesting
  Duration pieceLimit = const Duration(seconds: 25);

  /// What [fetch] brings, asked for again while the server is away.
  Future<HttpClientResponse> _patiently(Future<HttpClientResponse> Function() fetch) async {
    final until = time.clock.now().add(pieceLimit);
    final secret = _secret;
    bool over() => time.clock.now().isAfter(until) || secret != _secret;
    while (true) {
      try {
        final response = await fetch();
        if (response.statusCode < 500 || over()) return response;
        await response.drain<void>();
      } on IOException {
        if (over()) rethrow;
      }
      _dryAt = null;
      _askingAgain++;
      try {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
      } finally {
        _askingAgain--;
      }
    }
  }

  /// A piece is being asked for again: the renderer waits for the server, and
  /// has nothing to be helped with.
  bool get asksAgain => _askingAgain > 0;
  int _askingAgain = 0;

  Future<void> _servePlaylist(HttpRequest request, {required bool master}) async {
    final response = request.response;
    final asks = request.connectionInfo?.remoteAddress.address;
    final upstream = playlistUpstreamUrl;
    if (upstream == null || asks == null || asks != (_playlistFor ??= asks)) {
      if (upstream != null) _log.warning('Only the renderer gets the playlist, not $asks');
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    try {
      final address = Uri.parse(upstream);
      Future<(Uri, String)> read(Uri from) async {
        final answer = await (await _client.getUrl(from)).close();
        final text = await answer.transform(const Utf8Decoder(allowMalformed: true)).join();
        if (answer.statusCode != HttpStatus.ok) throw HttpException('the server says ${answer.statusCode}');
        return (from, text);
      }

      var (from, text) = await read(address);
      if (!master) {
        final inner = text.split('\n').map((line) => line.trim()).firstWhere((line) => line.isNotEmpty && line[0] != '#');
        (from, text) = await read(address.resolve(inner));
      }
      final data = utf8.encode(playlistFrom(text, from, inner: 'main.m3u8?t=$_token', here: _piecesHere));
      response.headers.set(HttpHeaders.contentTypeHeader, 'application/vnd.apple.mpegurl');
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      response.headers.contentLength = data.length;
      playlistGiven = true;
      if (request.method != 'HEAD') response.add(data);
      await response.close();
      _log.info('${master ? 'Playlist' : 'Playlist of the film'} served to $asks');
    } catch (error) {
      _log.warning('Playlist request failed: ${error is HttpException ? error.message : error.runtimeType}');
      try {
        response.statusCode = HttpStatus.badGateway;
        await response.close();
      } catch (_) {}
    }
  }

  /// The subtitle sidecar's URL next to [mediaUrl], a URL from [start].
  String subtitleUrlFor(Uri mediaUrl) => mediaUrl.replace(path: '/$_secret/sub.srt').toString();

  /// The picture's URL next to [mediaUrl], a URL from [start].
  String artUrlFor(Uri mediaUrl) => mediaUrl.replace(path: '/$_secret/art.jpg', query: '').toString().replaceAll('?', '');

  /// How the server's side of the last request for the media ended: it broke
  /// off or could not be reached, or it brought all there was. Neither while it
  /// still runs, or when the renderer hung up. A television says only that it
  /// stopped.
  bool upstreamBroke = false;
  bool upstreamRanOut = false;

  /// The renderer has had something of the media, so it got here and the
  /// server gave it.
  bool delivered = false;

  /// When the renderer's connection for the media went before it had all.
  DateTime? rendererHungUpAt;

  /// The renderer would take more of the media and the server has sent nothing
  /// for some seconds: nothing the renderer can help.
  bool get waitsForServer {
    final since = _dryAt;
    return since != null && time.clock.now().difference(since) >= const Duration(seconds: 3);
  }

  /// When the server last sent something of what the renderer still waits for;
  /// null while it has enough, or asks for nothing.
  DateTime? _dryAt;

  Stream<List<int>> _watched(Stream<List<int>> upstream, int request) {
    late final StreamController<List<int>> through;
    // ignore: cancel_subscriptions
    late final StreamSubscription<List<int>> from;
    void dry(DateTime? since) {
      if (request == _mediaRequests) _dryAt = since;
    }

    through = StreamController(
      sync: true,
      onListen: () => from = upstream.listen(
        (data) {
          dry(time.clock.now());
          if (request == _mediaRequests) delivered = true;
          through.add(data);
        },
        onError: (Object error, StackTrace stack) {
          if (request == _mediaRequests) upstreamBroke = true;
          through.addError(error, stack);
        },
        onDone: () {
          if (request == _mediaRequests) upstreamRanOut = true;
          dry(null);
          through.close();
        },
      ),
      onPause: () {
        dry(null);
        from.pause();
      },
      onResume: () {
        dry(time.clock.now());
        from.resume();
      },
      onCancel: () {
        unawaited(from.cancel());
      },
    );
    return through.stream;
  }

  int _mediaRequests = 0;

  /// The media [request] is over: a renderer that hung up shows as neither.
  void _mediaOver(int request) {
    if (request == _mediaRequests) _dryAt = null;
    if (request != _mediaRequests || upstreamBroke || upstreamRanOut) return;
    rendererHungUpAt = time.clock.now();
  }

  /// Points the proxy at [upstreamUrl] (starting the server if needed) and
  /// returns a plain-http URL on the phone's LAN address for the renderer to
  /// fetch. Returns null if no server/LAN address is available.
  ///
  /// [rendererHost] is the renderer's address; on a multi-homed machine
  /// (Ethernet + Wi-Fi + VPN) the proxy URL must use the local IP on the *same*
  /// subnet, or the renderer can't reach it ("device no longer connected").
  /// With its [rendererPort] too, one outside that subnet is found by trying.
  Future<String?> start(String upstreamUrl, {String? rendererHost, int? rendererPort}) async {
    _upstreamUrl = upstreamUrl;
    playlistUpstreamUrl = null;
    playlistGiven = false;
    _mediaRequests++;
    _dryAt = null;
    upstreamBroke = false;
    upstreamRanOut = false;
    delivered = false;
    rendererHungUpAt = null;
    // Not the previous item's, should this one's not be learned.
    contentType = 'video/mp4';
    // Three independent things: the upstream probe is a network round trip,
    // the other two are local, and none of them needs another first.
    final results = await Future.wait<Object?>([
      _probe(upstreamUrl),
      _server != null ? Future.value(_server) : _bind(),
      _localIp(rendererHost: rendererHost, rendererPort: rendererPort),
    ]);
    _server ??= results[1] as HttpServer?;
    final server = _server;
    if (server == null) return null;
    final ip = results[2] as String?;
    if (ip == null) {
      _log.warning('No LAN address found — cannot build a proxy URL for the renderer');
      return null;
    }
    _token++;
    _secret = _newSecret();
    final url = 'http://$ip:${server.port}/$_secret/media${_extensionForType(contentType)}?t=$_token';
    _log.info('Proxy URL for renderer: http://$ip:${server.port}/…/media${_extensionForType(contentType)} '
        '(upstream type $contentType)');
    return url;
  }

  /// Strips subtitle styling the TV would print literally: ASS override
  /// blocks (`{\an8}`, `{\fad(...)}`) that survive Jellyfin's ASS→SRT
  /// conversion, and HTML-ish tags other than the `<i>/<b>/<u>` that SRT
  /// renderers actually understand (most notably `<font face="...">`).
  static String _sanitizeSubtitleMarkup(String srt) {
    return srt
        .replaceAll(RegExp(r'\{\\[^}]*\}'), '')
        .replaceAll(RegExp(r'</?(?![ibu]>)[a-zA-Z][^>]*>', caseSensitive: false), '');
  }

  /// Learns the upstream content type (and warms the connection) via a HEAD.
  Future<void> _probe(String url) async {
    try {
      final request = await _client.openUrl('HEAD', Uri.parse(url));
      final response = await request.close();
      final type = response.headers.contentType?.value;
      if (type != null && type.isNotEmpty) contentType = type;
      await response.drain();
    } catch (error) {
      _log.fine('Upstream HEAD probe failed (continuing): $error');
    }
  }

  /// Stand in for this device's network in tests on a virtual clock.
  @visibleForTesting
  static Future<HttpServer> Function()? debugBind;
  @visibleForTesting
  static String? debugAddress;

  Future<HttpServer?> _bind() async {
    try {
      final server = await (debugBind?.call() ?? HttpServer.bind(InternetAddress.anyIPv4, 0));
      server.listen(_handle, onError: (error) => _log.warning('Proxy server error: $error'));
      _log.info('Local media proxy listening on port ${server.port}');
      return server;
    } catch (error) {
      _log.severe('Failed to start local media proxy: $error');
      return null;
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final segments = request.uri.pathSegments;
    final response = request.response;
    // Only URLs this proxy handed out, and only reads: the request is
    // replayed upstream with the user's credentials.
    if (_secret.isEmpty || segments.isEmpty || segments.first != _secret) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    // A Chromecast is a browser: it fetches a video with subtitles beside it
    // only from an address that says it may. The address is the secret.
    response.headers.set('Access-Control-Allow-Origin', '*');
    if (request.method == 'OPTIONS') {
      response.headers.set('Access-Control-Allow-Methods', 'GET, HEAD');
      response.headers.set('Access-Control-Allow-Headers', '*, Range');
      response.statusCode = HttpStatus.noContent;
      await response.close();
      return;
    }
    if (request.method != 'GET' && request.method != 'HEAD') {
      response.statusCode = HttpStatus.methodNotAllowed;
      await response.close();
      return;
    }
    if (segments.length == 2 && segments[1].endsWith('.m3u8')) {
      return _servePlaylist(request, master: segments[1] == 'master.m3u8');
    }
    final isSubtitle = segments.length == 2 && (segments[1] == 'sub.srt' || segments[1] == 'sub.vtt');
    final asVtt = isSubtitle && segments[1] == 'sub.vtt';
    final own = isSubtitle ? subtitleText : null;
    final isArt = segments.length == 2 && segments[1] == 'art.jpg';
    final isPiece = segments.length == 2 && segments[1] == 'piece';
    final upstream = isPiece
        ? _pieceOf(request)
        : isSubtitle ? (own != null ? '' : subtitleUpstreamUrl) : (isArt ? artUpstreamUrl : _upstreamUrl);
    if (upstream == null) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }

    // Subtitles are served whole and sanitized: Jellyfin's ASS→SRT conversion
    // keeps the styling markup (<font face=...>, {\an8} override blocks), and
    // TV subtitle renderers print it literally around the actual lines.
    if (isSubtitle) {
      try {
        final String raw;
        if (own != null) {
          raw = own;
        } else {
          final upstreamReq = await _client.getUrl(Uri.parse(upstream));
          final upstreamResp = await upstreamReq.close();
          raw = await upstreamResp.transform(const Utf8Decoder(allowMalformed: true)).join();
        }
        // Here and not by the server: asked for SubRip from a place on, it
        // sends a SubRip file from its beginning, times and all.
        final srt = subtitleFrom(_sanitizeSubtitleMarkup(raw), subtitleStart);
        final data = utf8.encode(asVtt ? srtToVtt(srt) : srt);
        response.statusCode = HttpStatus.ok;
        response.headers.set(HttpHeaders.contentTypeHeader, asVtt ? 'text/vtt; charset=utf-8' : 'text/srt');
        response.headers.contentLength = data.length;
        response.headers.set('transferMode.dlna.org', 'Streaming');
        response.add(data);
        await response.close();
        _log.info('Subtitle sidecar served to ${request.connectionInfo?.remoteAddress.address} (${data.length} bytes)');
      } catch (error) {
        _log.warning('Subtitle proxy request failed: $error');
        try {
          response.statusCode = HttpStatus.badGateway;
          await response.close();
        } catch (_) {}
      }
      return;
    }

    final range = request.headers.value(HttpHeaders.rangeHeader);
    _log.fine('${request.method} from ${request.connectionInfo?.remoteAddress.address} range=${range ?? '-'}');

    final mediaRequest = isArt || request.method == 'HEAD' ? -1 : ++_mediaRequests;
    if (mediaRequest > 0) {
      _dryAt = time.clock.now();
      upstreamBroke = false;
      upstreamRanOut = false;
      rendererHungUpAt = null;
    }
    var answered = false;
    try {
      Future<HttpClientResponse> fetch() async {
        final upstreamReq = await _client.openUrl(request.method, Uri.parse(upstream));
        if (range != null) upstreamReq.headers.set(HttpHeaders.rangeHeader, range);
        return upstreamReq.close();
      }

      final upstreamResp = isPiece ? await _patiently(fetch) : await fetch();
      answered = upstreamResp.statusCode < 400;
      if (!answered && mediaRequest == _mediaRequests) upstreamBroke = true;

      response.statusCode = upstreamResp.statusCode;
      for (final header in const [
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentLengthHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader,
      ]) {
        final values = upstreamResp.headers[header];
        if (values != null) response.headers.set(header, values.join(','));
      }
      if (isArt) {
        await upstreamResp.pipe(response);
        return;
      }
      // Renderers rely on Accept-Ranges to enable seeking.
      if (upstreamResp.headers[HttpHeaders.acceptRangesHeader] == null) {
        response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      }
      // DLNA seek/streaming capability headers — without these many TVs treat
      // the stream as non-seekable.
      response.headers.set('contentFeatures.dlna.org', dlnaOrgContentFeatures);
      response.headers.set('transferMode.dlna.org', 'Streaming');
      // Samsung TVs look for subtitles in a response header of the media URL
      // (they ask with `getCaptionInfo.sec: 1`) rather than in the DIDL, and
      // Jellyfin never sends it. Answered for everyone: others ignore it.
      if (subtitleUpstreamUrl != null || subtitleText != null) {
        final requested = request.requestedUri;
        final subtitle = Uri(scheme: 'http', host: requested.host, port: requested.port, path: '/$_secret/sub.srt');
        response.headers.set('CaptionInfo.sec', subtitle.toString());
      }

      if (request.method == 'HEAD') {
        // Some judge by the headers alone.
        if (answered && !isArt) delivered = true;
        await upstreamResp.drain();
        await response.close();
        return;
      }

      await _watched(upstreamResp, mediaRequest).pipe(response);
      _mediaOver(mediaRequest);
    } catch (error) {
      if (!answered && mediaRequest == _mediaRequests) upstreamBroke = true;
      _mediaOver(mediaRequest);
      // The renderer disconnecting mid-stream is normal (seek/stop) — log quietly.
      _log.fine('Proxy request ended: $error');
      try {
        response.statusCode = HttpStatus.badGateway;
        await response.close();
      } catch (_) {}
    }
  }

  Future<void> stop() async {
    _upstreamUrl = null;
    _secret = '';
    final server = _server;
    _server = null;
    try {
      await server?.close(force: true);
    } catch (_) {}
    try {
      _client.close(force: true);
    } catch (_) {}
    _log.info('Local media proxy stopped');
  }

  /// Picks the local IPv4 the renderer can actually reach. On a multi-homed
  /// machine this matters: prefer an address on the **same /24 subnet** as
  /// [rendererHost] (the right NIC), then any private LAN address, then any.
  static Future<String?> _localIp({String? rendererHost, int? rendererPort}) async {
    if (debugAddress != null) return debugAddress;
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final candidates = [
        for (final iface in interfaces)
          for (final addr in iface.addresses) addr.address,
      ];

      // Same-subnet match (the interface on the renderer's network).
      final rendererPrefix = _slash24(rendererHost);
      if (rendererPrefix != null) {
        for (final ip in candidates) {
          if (_slash24(ip) == rendererPrefix) {
            _log.info('Proxy using $ip (same subnet as renderer $rendererHost)');
            return ip;
          }
        }
        // A network wider than a /24, a VPN or a virtual switch: the address a
        // connection to the renderer can leave from is the one it can reach.
        if (rendererPort != null) {
          final found = await Stream<String?>.fromFutures([
            for (final ip in candidates)
              _reaches(rendererHost!, rendererPort, from: ip).then((reached) => reached ? ip : null),
          ]).firstWhere((ip) => ip != null, orElse: () => null);
          if (found != null) {
            _log.info('Proxy using $found (reaches renderer $rendererHost)');
            return found;
          }
        }
        _log.warning('No local interface on the renderer\'s subnet ($rendererHost) — '
            'falling back to a private LAN address');
      }

      for (final ip in candidates) {
        if (_isPrivate(ip)) return ip;
      }
      return candidates.isNotEmpty ? candidates.first : null;
    } catch (error) {
      _log.warning('Could not determine local IP: $error');
    }
    return null;
  }

  static Future<bool> _reaches(String host, int port, {required String from}) async {
    try {
      final socket = await Socket.connect(host, port, sourceAddress: from, timeout: const Duration(seconds: 2));
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  static bool _isPrivate(String ip) =>
      ip.startsWith('192.168.') || ip.startsWith('10.') || RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip);

  /// The first three octets of an IPv4 address (its /24 prefix), or null if
  /// [host] isn't a dotted-quad IPv4 (e.g. a hostname).
  static String? _slash24(String? host) {
    if (host == null) return null;
    final match = RegExp(r'^(\d{1,3}\.\d{1,3}\.\d{1,3})\.\d{1,3}$').firstMatch(host);
    return match?.group(1);
  }

  static String _extensionForType(String type) {
    final t = type.toLowerCase();
    if (t.contains('matroska')) return '.mkv';
    if (t.contains('audio/mp4') || t.contains('m4a') || t.contains('audio/aac')) return '.m4a';
    if (t.contains('mp4')) return '.mp4';
    if (t.contains('webm')) return '.webm';
    if (t.contains('mpegurl')) return '.m3u8';
    if (t.contains('mp2t')) return '.ts';
    if (t.contains('avi')) return '.avi';
    if (t.contains('flac')) return '.flac';
    if (t.contains('audio/mpeg') || t.contains('mp3')) return '.mp3';
    if (t.contains('ogg')) return '.ogg';
    if (t.contains('wav')) return '.wav';
    return '.mp4';
  }
}
