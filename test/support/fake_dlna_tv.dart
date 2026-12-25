import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// What a [FakeDlnaTv] makes of a stream it is given.
enum TvVerdict {
  /// Fetches it and plays.
  plays,

  /// Refuses it at SetAVTransportURI (UPnP 714, illegal MIME type).
  refuses,

  /// Takes the address and refuses at Play (UPnP 704, format not supported).
  refusesPlay,

  /// Takes it, looks at it, and drops back to STOPPED: a codec it lacks.
  dropsIt,

  /// Takes it and never gets past TRANSITIONING.
  hangs,
}

/// A stream as a television sees it, judged by [FakeDlnaTv.judge].
typedef TvStream = ({Uri uri, String metadata, String? contentType, int status, int bytes});

/// A DLNA television that behaves like one: it serves its description,
/// really fetches what it is handed, moves through the transport states in
/// its own time, runs a clock, and answers a command that does not fit its
/// state with the UPnP error a real one gives.
class FakeDlnaTv {
  FakeDlnaTv({this.judge, this.stoppedBeforePlaying = false, this.volumeMax = 100, this.volumeAttributes = false});

  /// Decides on each stream; plays everything when null.
  final TvVerdict Function(TvStream stream)? judge;

  /// Reports STOPPED for a moment after TRANSITIONING and before PLAYING.
  final bool stoppedBeforePlaying;

  /// The top of the volume range, as its service description gives it.
  final int volumeMax;

  /// How many seeks are still answered with OK and not carried out.
  int ignoredSeeks = 0;
  int seeks = 0;

  /// How long it takes over an address before it answers. A command that comes
  /// in meanwhile is refused and counted in [talkedOver], as webOS does.
  Duration takesItsTime = Duration.zero;
  bool _taking = false;
  final List<String> talkedOver = [];

  /// How many times Play is not answered, nor carried out: stuck until it is
  /// stopped.
  int stuckPlays = 0;

  /// How many times Stop is refused, still hanging on the last stream.
  int lostStops = 0;

  /// The states it was in when it was told to stop.
  final List<String> stoppedIn = [];

  /// Calls its transition by a name of its own, as webOS does.
  bool ownNames = false;

  /// How many addresses are still refused with 701, letting go of the last.
  int busyFor = 0;

  /// Commands sent in a way some renderers lose: over a connection meant for
  /// reuse, or without their length.
  final List<String> unsafeRequests = [];

  /// Writes values as `<CurrentVolume dt:dt="ui2">`.
  final bool volumeAttributes;

  late HttpServer _server;
  final HttpClient _client = HttpClient();

  String state = 'NO_MEDIA_PRESENT';
  int volume = 0;
  final List<String> actions = [];
  final List<TvStream> streams = [];
  Uri? _uri;
  String _metadata = '';
  Duration _base = Duration.zero;
  final Stopwatch _clock = Stopwatch();

  Uri _at(String path) => Uri.parse('http://127.0.0.1:${_server.port}$path');
  /// Its service crashed and came back on another port.
  Future<void> moves() async {
    await _server.close(force: true);
    await _listen();
  }

  Uri get avTransport => _at('/avt');
  Uri get renderingControl => _at('/rc');
  Uri get renderingControlDescription => _at('/rc.xml');

  Future<void> start() => _listen();

  Future<void> _listen() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_handle);
  }

  Duration get position => _base + _clock.elapsed;

  Future<void> stop() async {
    _client.close(force: true);
    await _server.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    final body = await utf8.decodeStream(request);
    if (request.uri.path == '/rc.xml') {
      return _reply(request, 200, '''
<scpd><serviceStateTable>
<stateVariable sendEvents="no"><name>Mute</name><dataType>boolean</dataType></stateVariable>
<stateVariable sendEvents="no"><name>Brightness</name><allowedValueRange><minimum>0</minimum><maximum>7</maximum></allowedValueRange></stateVariable>
<stateVariable sendEvents="no"><name>Volume</name><dataType>ui2</dataType>
<allowedValueRange><minimum>0</minimum><maximum>$volumeMax</maximum><step>1</step></allowedValueRange></stateVariable>
</serviceStateTable></scpd>''');
    }
    final action = RegExp(r'<u:(\w+) ').firstMatch(body)?.group(1) ?? '?';
    if (!action.startsWith('Get')) actions.add(action);
    if (request.persistentConnection || request.contentLength < 0) unsafeRequests.add(action);
    String tag(String name) => _unescape(RegExp('<$name>(.*?)</$name>', dotAll: true).firstMatch(body)?.group(1) ?? '');
    if (_taking && !action.startsWith('Get')) {
      talkedOver.add(action);
      return _error(request, 701);
    }
    switch (action) {
      case 'GetTransportInfo':
        return _reply(request, 200, '<CurrentTransportState>${ownNames && state == 'TRANSITIONING' ? 'LG_$state' : state}</CurrentTransportState>');
      case 'GetPositionInfo':
        final at = _base + _clock.elapsed;
        String two(int n) => n.toString().padLeft(2, '0');
        return _reply(
          request,
          200,
          '<TrackDuration>NOT_IMPLEMENTED</TrackDuration>'
          '<RelTime>${at.inHours}:${two(at.inMinutes % 60)}:${two(at.inSeconds % 60)}.250</RelTime>',
        );
      case 'GetVolume':
        final type = volumeAttributes ? ' xmlns:dt="urn:schemas-microsoft-com:datatypes" dt:dt="ui2"' : '';
        return _reply(request, 200, '<CurrentVolume$type>$volume</CurrentVolume>');
      case 'SetVolume':
        final wanted = int.parse(tag('DesiredVolume'));
        if (wanted > volumeMax) return _error(request, 601);
        volume = wanted;
      case 'Stop':
        stoppedIn.add(state);
        if (lostStops > 0) {
          lostStops--;
          return _error(request, 501);
        }
        _halt('STOPPED');
      case 'SetAVTransportURI':
        if (state == 'PLAYING' || state == 'TRANSITIONING') return _error(request, 701);
        if (busyFor > 0) {
          busyFor--;
          return _error(request, 701);
        }
        _taking = true;
        await Future<void>.delayed(takesItsTime);
        _taking = false;
        final uri = Uri.parse(tag('CurrentURI'));
        final metadata = tag('CurrentURIMetaData');
        final stream = await _fetch(uri, metadata);
        streams.add(stream);
        if (stream.status >= 400) return _error(request, 716);
        if (judge?.call(stream) == TvVerdict.refuses) return _error(request, 714);
        _uri = uri;
        _metadata = metadata;
        _base = Duration.zero;
        _halt('STOPPED');
      case 'Play':
        if (_uri == null) return _error(request, 701);
        if (stuckPlays > 0) {
          stuckPlays--;
          state = 'TRANSITIONING';
          return;
        }
        if (judge?.call(streams.last) == TvVerdict.refusesPlay) return _error(request, 704);
        if (state == 'PAUSED_PLAYBACK') {
          state = 'PLAYING';
          _clock.start();
        } else {
          unawaited(_begin(_uri!));
        }
      case 'Pause':
        if (state != 'PLAYING') return _error(request, 701);
        state = 'PAUSED_PLAYBACK';
        _clock.stop();
      case 'Seek':
        seeks++;
        if (state != 'PLAYING') return _error(request, 501);
        if (ignoredSeeks > 0) {
          ignoredSeeks--;
          return _reply(request, 200, '');
        }
        final parts = tag('Target').split(':').map(int.parse).toList();
        _base = Duration(hours: parts[0], minutes: parts[1], seconds: parts[2]);
        _clock.reset();
    }
    return _reply(request, 200, '');
  }

  void _halt(String to) {
    state = to;
    _clock
      ..stop()
      ..reset();
  }

  Future<void> _begin(Uri uri) async {
    state = 'TRANSITIONING';
    final verdict = judge?.call(streams.last) ?? TvVerdict.plays;
    await Future<void>.delayed(const Duration(milliseconds: 1300));
    if (_uri != uri || state != 'TRANSITIONING' || verdict == TvVerdict.hangs) return;
    if (verdict == TvVerdict.dropsIt) return _halt('STOPPED');
    if (stoppedBeforePlaying) {
      state = 'STOPPED';
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      if (_uri != uri) return;
    }
    state = 'PLAYING';
    _clock.start();
  }

  Future<TvStream> _fetch(Uri uri, String metadata) async {
    final request = await _client.getUrl(uri);
    request.headers.set('Range', 'bytes=0-');
    final response = await request.close();
    var bytes = 0;
    await for (final chunk in response) {
      bytes += chunk.length;
    }
    return (
      uri: uri,
      metadata: metadata,
      contentType: response.headers.contentType?.value,
      status: response.statusCode,
      bytes: bytes,
    );
  }

  String get metadata => _metadata;

  Future<void> _reply(HttpRequest request, int status, String body) async {
    request.response
      ..statusCode = status
      ..write('<s:Envelope><s:Body>$body</s:Body></s:Envelope>');
    await request.response.close();
  }

  Future<void> _error(HttpRequest request, int code) => _reply(
    request,
    500,
    '<UPnPError><errorCode>$code</errorCode><errorDescription>no</errorDescription></UPnPError>',
  );

  static String _unescape(String text) => text
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
}

/// The media server behind the app: any path answers with a few bytes, its
/// type by its extension.
class FakeMediaServer {
  late final HttpServer _server;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) async {
      final type = switch (request.uri.path.split('.').last) {
        'mkv' => 'video/x-matroska',
        'flac' => 'audio/flac',
        'jpg' => 'image/jpeg',
        _ => 'video/mp4',
      };
      request.response.headers.set('content-type', type);
      final list = request.uri.path.endsWith('.m3u8');
      final data = list ? '#EXTM3U\nfilm.mp4\n'.codeUnits : List.filled(4096, 7);
      request.response.headers.contentLength = data.length;
      if (request.method != 'HEAD') request.response.add(data);
      await request.response.close();
    });
  }

  String url(String path) => 'http://127.0.0.1:${_server.port}/$path';
  Future<void> stop() => _server.close(force: true);
}
