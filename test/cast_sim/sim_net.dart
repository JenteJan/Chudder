// The phone and the network of a cast on a virtual clock: a zone whose timers
// stand still while the phone sleeps, and dart:io's HTTP client and server
// over function calls. Only what the cast code touches is there.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// The app's process. [run] what the app does in it: while [frozen] its
/// timers and whatever reaches it from outside wait, as in Android's freezer.
class SimPhone {
  bool frozen = false;
  final _waiting = Queue<void Function()>();

  late final Zone zone = Zone.current.fork(
    specification: ZoneSpecification(
      createTimer: (self, parent, zone, duration, f) {
        final timer = _SimTimer();
        timer.inner = parent.createTimer(
          zone,
          duration,
          () => _wake(() {
            if (timer.cancelled) return;
            timer.fired = true;
            f();
          }),
        );
        return timer;
      },
      createPeriodicTimer: (self, parent, zone, period, f) {
        final timer = _SimTimer();
        var queued = false;
        timer.inner = parent.createPeriodicTimer(zone, period, (_) {
          // A frozen process gets one tick when it wakes, not all it missed.
          if (queued) return;
          queued = true;
          _wake(() {
            queued = false;
            if (!timer.cancelled) f(timer);
          });
        });
        return timer;
      },
    ),
  );

  void _wake(void Function() f) => frozen ? _waiting.add(f) : f();

  /// Something from outside reaches the app.
  void deliver(void Function() f) => _wake(() => zone.run(f));

  T run<T>(T Function() f) => zone.run(f);

  void thaw() {
    frozen = false;
    while (_waiting.isNotEmpty && !frozen) {
      _waiting.removeFirst()();
    }
  }
}

class _SimTimer implements Timer {
  late final Timer inner;
  bool cancelled = false;
  bool fired = false;

  @override
  void cancel() {
    cancelled = true;
    inner.cancel();
  }

  @override
  bool get isActive => !cancelled && !fired;

  @override
  int get tick => inner.tick;
}

/// What a host answers.
class SimAnswer {
  SimAnswer(this.status, {this.headers = const {}, this.body, this.text = ''});
  final int status;
  final Map<String, String> headers;
  final Stream<List<int>>? body;
  final String text;
}

typedef SimHost = FutureOr<SimAnswer> Function(String method, Uri uri, Map<String, String> headers, String body);

/// Every host the app can reach, by name. A host throws when it is not there.
class SimNet extends HttpOverrides {
  SimNet(this.phone);
  final SimPhone phone;
  final hosts = <String, SimHost>{};

  /// The phone has no network at all.
  bool cut = false;
  Duration latency = const Duration(milliseconds: 20);

  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);
}

class _Headers implements HttpHeaders {
  final map = <String, String>{};

  @override
  List<String>? operator [](String name) => map[name.toLowerCase()] == null ? null : [map[name.toLowerCase()]!];
  @override
  String? value(String name) => map[name.toLowerCase()];
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) => map[name.toLowerCase()] = '$value';
  @override
  ContentType? get contentType => map['content-type'] == null ? null : ContentType.parse(map['content-type']!);
  @override
  int contentLength = -1;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Client implements HttpClient {
  _Client(this.net);
  final SimNet net;
  bool closed = false;

  @override
  Duration? connectionTimeout;
  @override
  Duration idleTimeout = const Duration(seconds: 15);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    if (closed) throw StateError('Client is closed');
    return _Request(this, method, url);
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);
  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);
  @override
  void close({bool force = false}) => closed = true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request implements HttpClientRequest {
  _Request(this.client, this.method, this.uri);
  final _Client client;
  @override
  final String method;
  @override
  final Uri uri;
  @override
  final HttpHeaders headers = _Headers();
  @override
  bool persistentConnection = true;
  @override
  int contentLength = -1;
  final _body = <int>[];

  @override
  void add(List<int> data) => _body.addAll(data);

  @override
  Future<HttpClientResponse> close() {
    final net = client.net;
    final answered = Completer<HttpClientResponse>();
    final host = net.hosts[uri.host];
    // The other end works on whether the phone sleeps or not.
    net.phone.zone.parent!.run(() {
      Timer(net.latency, () async {
        Object? failure;
        SimAnswer? answer;
        try {
          if (net.cut || host == null) throw const SocketException('No route to host');
          answer = await host(method, uri, (headers as _Headers).map, utf8.decode(_body));
        } catch (error) {
          failure = error is IOException ? error : SocketException('$error');
        }
        net.phone.deliver(() {
          if (answered.isCompleted) return;
          failure != null ? answered.completeError(failure) : answered.complete(_Response(answer!));
        });
      });
    });
    return answered.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.answer) {
    answer.headers.forEach(headers.set);
  }
  final SimAnswer answer;
  @override
  final HttpHeaders headers = _Headers();
  @override
  int get statusCode => answer.status;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => (answer.body ?? Stream.value(utf8.encode(answer.text))).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The app's own HTTP server, which only the television talks to.
class SimHttpServer extends Stream<HttpRequest> implements HttpServer {
  SimHttpServer(this.phone, this.port);
  final SimPhone phone;
  @override
  final int port;
  final _requests = StreamController<HttpRequest>();
  final _open = <SimDownload>{};
  bool closed = false;

  @override
  StreamSubscription<HttpRequest> listen(
    void Function(HttpRequest event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _requests.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  void breakAll() {
    for (final download in _open.toList()) {
      download.breakOff();
    }
  }

  @override
  Future<dynamic> close({bool force = false}) async {
    closed = true;
    for (final download in _open.toList()) {
      download.breakOff();
    }
  }

  /// The television asks for [uri].
  SimDownload fetch(
    Uri uri, {
    String? range,
    required void Function(int status) onStatus,
    required void Function(List<int> data) onData,
    required void Function({required bool clean}) onEnd,
  }) {
    final download = SimDownload._(this, uri, range, onStatus, onData, onEnd);
    _open.add(download);
    phone.deliver(() => closed ? download.breakOff() : _requests.add(download.request));
    return download;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// What a television fetches, wherever from.
abstract interface class TvFetch {
  /// It has enough for now, or wants more again.
  void hold(bool held);

  /// It hangs up.
  void cancel();
}

/// One request of the television's to [SimHttpServer], from both sides.
class SimDownload implements TvFetch {
  SimDownload._(this._server, Uri uri, String? range, this._onStatus, this._onData, this._onEnd) {
    _response = _Outgoing(this);
    request = _Incoming(uri, _response);
    if (range != null) request.headers.set('range', range);
  }

  final SimHttpServer _server;
  final void Function(int status) _onStatus;
  final void Function(List<int> data) _onData;
  final void Function({required bool clean}) _onEnd;
  late final _Outgoing _response;
  late final HttpRequest request;
  bool _ended = false;
  bool _told = false;
  bool _paused = false;
  // ignore: cancel_subscriptions
  StreamSubscription<List<int>>? _pipe;

  void _tv(void Function() f) => _server.phone.zone.parent!.run(f);

  void _status() {
    if (_told) return;
    _told = true;
    _tv(() => _onStatus(_response.statusCode));
  }

  void _data(List<int> data) {
    if (_ended) return;
    _status();
    _tv(() => _onData(data));
  }

  void _end({required bool clean}) {
    if (_ended) return;
    if (clean) _status();
    _ended = true;
    _server._open.remove(this);
    _tv(() => _onEnd(clean: clean));
  }

  /// The connection drops under it.
  void breakOff() => _end(clean: false);

  @override
  void hold(bool held) {
    if (held == _paused || _ended) return;
    _paused = held;
    _server.phone.deliver(() {
      final pipe = _pipe;
      if (pipe == null || _ended) return;
      if (_paused && !pipe.isPaused) pipe.pause();
      if (!_paused && pipe.isPaused) pipe.resume();
    });
  }

  @override
  void cancel() {
    if (_ended) return;
    _ended = true;
    _server._open.remove(this);
    _server.phone.deliver(() => _response.hungUp());
  }
}

class _FromTv implements HttpConnectionInfo {
  const _FromTv();
  @override
  InternetAddress get remoteAddress => InternetAddress('10.0.0.5');
  @override
  int get remotePort => 1;
  @override
  int get localPort => 1;
}

class _Incoming extends Stream<Uint8List> implements HttpRequest {
  _Incoming(this.uri, this.response);
  @override
  final Uri uri;
  @override
  Uri get requestedUri => uri;
  @override
  String get method => 'GET';
  @override
  final HttpHeaders headers = _Headers();
  @override
  final HttpResponse response;
  @override
  HttpConnectionInfo get connectionInfo => const _FromTv();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Outgoing implements HttpResponse {
  _Outgoing(this.download);
  final SimDownload download;
  Completer<void>? _piping;

  @override
  int statusCode = 200;
  @override
  final HttpHeaders headers = _Headers();

  void hungUp() {
    download._pipe?.cancel();
    if (_piping?.isCompleted == false) _piping!.completeError(const SocketException('Connection closed'));
  }

  @override
  void add(List<int> data) => download._data(data);

  @override
  Future<void> addStream(Stream<List<int>> stream) {
    final piping = _piping = Completer<void>();
    if (download._ended) return Future.error(const SocketException('Connection closed'));
    download._status();
    download._pipe = stream.listen(
      download._data,
      onError: (Object error) {
        // dart:io drops the television's connection, seen with real sockets.
        download._pipe?.cancel();
        download.breakOff();
        if (!piping.isCompleted) piping.completeError(error);
      },
      onDone: () {
        if (!piping.isCompleted) piping.complete();
      },
    );
    if (download._paused) download._pipe!.pause();
    return piping.future;
  }

  @override
  Future<void> close() async => download._end(clean: true);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
